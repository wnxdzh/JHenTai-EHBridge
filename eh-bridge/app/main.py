from __future__ import annotations

import asyncio
import hmac
import json
import logging
from contextlib import asynccontextmanager
from pathlib import Path
from typing import Any
from urllib.parse import parse_qs, quote, unquote_plus

from fastapi import Body, Depends, FastAPI, Header, HTTPException, Query, Request
from fastapi.responses import FileResponse, HTMLResponse, Response

from .ai_matcher import AIMatcherError, list_ai_models, test_ai_connection
from .archiver import compute_image_dhash, generate_thumbnail_jpeg_bytes, list_local_manga_pages
from .cloud115 import Cloud115Error
from .config import Settings, load_settings
from .db import GalleryDatabase
from .ehentai import EhentaiError, download_cover_bytes
from .qbittorrent import QBittorrentError
from .service import (
    ai_discover_and_save_official_links,
    batch_cache_author_zh_uncensored,
    build_author_canonical_works,
    build_author_series_works,
    build_cached_reader_catalog,
    delete_cached_gallery_pages,
    delete_gallery_complete,
    favorite_and_sync_author,
    get_author_official_bundle,
    get_runtime_config,
    probe_and_save_author_links,
    process_gallery_push,
    push_gallery_to_115,
    run_ai_library_chat,
    run_author_ai_check,
    run_author_ai_dedup,
    save_author_custom_links,
    scan_cache_directory_manual,
    scan_existing_library_folders,
    sync_115_tasks_and_archive,
)
from .tg_bot import run_telegram_polling

STATIC_DIR = Path(__file__).resolve().parent / "static"
logger = logging.getLogger("eh-bridge.main")


async def _background_worker(settings: Settings, db: GalleryDatabase) -> None:
    while True:
        try:
            active = db.list_active_tasks()
            if active:
                await sync_115_tasks_and_archive(settings=settings, db=db)
        except asyncio.CancelledError:
            raise
        except Exception as exc:
            logger.warning("后台 115 同步轮询异常: %s", exc)
        await asyncio.sleep(10)


def create_app(custom_settings: Settings | None = None) -> FastAPI:
    settings = custom_settings or load_settings()
    settings.covers_dir.mkdir(parents=True, exist_ok=True)
    db = GalleryDatabase(settings.db_path)

    @asynccontextmanager
    async def lifespan(_app: FastAPI):
        bg_tasks: list[asyncio.Task[None]] = [
            asyncio.create_task(_background_worker(settings, db))
        ]
        if settings.tg_bot_token:
            bg_tasks.append(asyncio.create_task(run_telegram_polling(settings, db)))
        try:
            yield
        finally:
            for t in bg_tasks:
                t.cancel()
            for t in bg_tasks:
                try:
                    await t
                except asyncio.CancelledError:
                    pass

    app = FastAPI(title="EH-Author-Library", version="2.0.0", lifespan=lifespan)

    def verify_token(
        x_api_key: str | None = Header(default=None, alias="X-API-Key"),
        token: str | None = Query(default=None),
    ) -> None:
        if not settings.api_token:
            return
        candidate = (x_api_key or token or "").strip()
        if not candidate or not hmac.compare_digest(candidate, settings.api_token):
            raise HTTPException(status_code=401, detail="无效或缺少 API_TOKEN")

    @app.get("/", response_class=HTMLResponse)
    async def index() -> HTMLResponse:
        html_path = STATIC_DIR / "index.html"
        return HTMLResponse(html_path.read_text(encoding="utf-8"))

    @app.get("/api/health")
    async def health() -> dict[str, Any]:
        rt = get_runtime_config(settings, db)
        return {
            "ok": True,
            "qb_configured": bool(settings.qb_url),
            "cloud115_configured": bool(rt["cloud115_cookie"]),
            "ai_configured": bool(rt["ai_base_url"] and rt["ai_model"]),
            "tg_enabled": bool(settings.tg_bot_token),
            "auth_required": bool(settings.api_token),
        }

    # ---------- Runtime Settings ----------
    @app.get("/api/settings", dependencies=[Depends(verify_token)])
    async def get_settings_api(request: Request) -> dict[str, Any]:
        rt = get_runtime_config(settings, db)
        cookie = rt["cloud115_cookie"]
        ai_key = rt["ai_api_key"]
        client_ip = request.client.host if request.client else ""
        return {
            "ok": True,
            "client_ip": client_ip,
            "settings": {
                "library_dir": rt["library_dir"],
                "cache_115_dir": rt["cache_115_dir"],
                "auto_archive": rt["auto_archive"],
                "delete_after_archive": rt["delete_after_archive"],
                "cloud115_folder_name": rt["cloud115_folder_name"],
                "cloud115_target_cid": rt["cloud115_target_cid"],
                "cloud115_cookie_configured": bool(cookie),
                "cloud115_cookie_preview": f"{cookie[:18]}... ({len(cookie)} chars)" if cookie else "",
                "ai_base_url": rt["ai_base_url"],
                "ai_model": rt["ai_model"],
                "ai_api_key_configured": bool(ai_key),
                "ai_api_key_preview": f"{ai_key[:7]}...{ai_key[-4:]}" if len(ai_key) > 12 else ("已配置" if ai_key else ""),
                "eh_cookie_configured": bool(rt["eh_cookie"]),
                "eh_cookie_preview": f"{rt['eh_cookie'][:18]}... ({len(rt['eh_cookie'])} chars)" if rt["eh_cookie"] else "",
                "ai_chase_require_chinese": rt["ai_chase_require_chinese"],
                "ai_chase_require_uncensored": rt["ai_chase_require_uncensored"],
                "ai_chase_auto_push_115": rt["ai_chase_auto_push_115"],
                "ai_chase_sync_before_check": rt["ai_chase_sync_before_check"],
            },
        }

    @app.post("/api/settings", dependencies=[Depends(verify_token)])
    async def update_settings_api(request: Request, payload: dict[str, Any] = Body(...)) -> dict[str, Any]:
        allowed_keys = {
            "library_dir",
            "cache_115_dir",
            "auto_archive",
            "delete_after_archive",
            "cloud115_cookie",
            "cloud115_target_cid",
            "cloud115_folder_name",
            "ai_base_url",
            "ai_api_key",
            "ai_model",
            "eh_cookie",
            "ai_chase_require_chinese",
            "ai_chase_require_uncensored",
            "ai_chase_auto_push_115",
            "ai_chase_sync_before_check",
        }
        updates: dict[str, str] = {}
        for k, v in payload.items():
            if k not in allowed_keys or v is None:
                continue
            if k in ("cloud115_cookie", "ai_api_key", "eh_cookie") and str(v).strip() == "":
                # Empty string leaves existing secret intact unless clear_* flag is explicitly sent
                if not payload.get(f"clear_{k}"):
                    continue
            if isinstance(v, bool):
                updates[k] = "true" if v else "false"
            else:
                updates[k] = str(v).strip()
        if updates:
            db.set_settings(updates)
        return await get_settings_api(request)

    @app.post("/api/ai/models", dependencies=[Depends(verify_token)])
    async def list_ai_models_api(payload: dict[str, Any] = Body(default={})) -> dict[str, Any]:
        rt = get_runtime_config(settings, db)
        base_url = str(payload.get("ai_base_url") or rt["ai_base_url"]).strip()
        api_key = str(payload.get("ai_api_key") or rt["ai_api_key"]).strip()
        try:
            models = await list_ai_models(base_url=base_url, api_key=api_key)
            return {"ok": True, "models": models}
        except AIMatcherError as exc:
            raise HTTPException(status_code=400, detail=str(exc)) from exc

    @app.post("/api/ai/test", dependencies=[Depends(verify_token)])
    async def test_ai_api(payload: dict[str, Any] = Body(default={})) -> dict[str, Any]:
        rt = get_runtime_config(settings, db)
        base_url = str(payload.get("ai_base_url") or rt["ai_base_url"]).strip()
        api_key = str(payload.get("ai_api_key") or rt["ai_api_key"]).strip()
        model = str(payload.get("ai_model") or rt["ai_model"]).strip()
        try:
            return await test_ai_connection(base_url=base_url, api_key=api_key, model=model)
        except AIMatcherError as exc:
            raise HTTPException(status_code=400, detail=str(exc)) from exc

    @app.post("/api/ai/chat", dependencies=[Depends(verify_token)])
    async def ai_chat_api(payload: dict[str, Any] = Body(...)) -> dict[str, Any]:
        raw_msgs = payload.get("messages") or []
        if not isinstance(raw_msgs, list) or not raw_msgs:
            raise HTTPException(status_code=400, detail="messages 必须是非空对话数组")
        author_id = str(payload.get("author_id") or "").strip()
        auto_execute = bool(payload.get("auto_execute", True))
        try:
            return await run_ai_library_chat(
                messages=raw_msgs,
                author_id=author_id,
                auto_execute=auto_execute,
                settings=settings,
                db=db,
            )
        except AIMatcherError as exc:
            raise HTTPException(status_code=400, detail=str(exc)) from exc
        except Exception as exc:
            raise HTTPException(status_code=500, detail=f"AI 对话处理异常: {exc}") from exc

    # ---------- Gallery Parse / Push ----------
    @app.api_route("/api/push", methods=["GET", "POST"], dependencies=[Depends(verify_token)])
    async def push_gallery(
        request: Request,
        force: bool = Query(default=False),
        text: str | None = Query(default=None),
        url: str | None = Query(default=None),
    ) -> dict[str, Any]:
        raw_bytes = await request.body()
        raw_text = raw_bytes.decode("utf-8", errors="replace").strip()
        content_type = (request.headers.get("content-type") or "").lower()

        text_payload = text or url or raw_text
        force_flag = force

        if raw_text.startswith("{"):
            try:
                parsed = json.loads(raw_text)
                if isinstance(parsed, dict):
                    text_payload = str(parsed.get("text") or parsed.get("url") or "")
                    if "force" in parsed:
                        force_flag = bool(parsed["force"])
            except json.JSONDecodeError:
                pass
        elif "application/x-www-form-urlencoded" in content_type:
            form_data = parse_qs(raw_text, keep_blank_values=True)
            joined = " ".join(v for values in form_data.values() for v in values)
            if joined.strip():
                text_payload = joined
        elif not (text or url) and "%" in raw_text:
            text_payload = f"{raw_text}\n{unquote_plus(raw_text)}"

        try:
            return await process_gallery_push(
                text=text_payload,
                settings=settings,
                db=db,
                force=force_flag,
            )
        except EhentaiError as exc:
            raise HTTPException(status_code=400, detail=str(exc)) from exc
        except QBittorrentError as exc:
            raise HTTPException(status_code=502, detail=str(exc)) from exc
        except Exception as exc:
            raise HTTPException(status_code=500, detail=f"服务器内部错误: {exc}") from exc

    # ---------- Authors ----------
    @app.get("/api/authors", dependencies=[Depends(verify_token)])
    async def list_authors_api() -> dict[str, Any]:
        return {"ok": True, "items": db.list_authors_with_stats()}

    @app.post("/api/authors", dependencies=[Depends(verify_token)])
    async def create_or_sync_author_api(payload: dict[str, Any] = Body(...)) -> dict[str, Any]:
        ns = str(payload.get("ns") or "artist").strip().lower()
        name = str(payload.get("name") or "").strip().lower()
        alias = str(payload.get("alias") or "").strip()
        cover_gid = int(payload.get("cover_gid") or 0)
        max_pages = min(25, max(1, int(payload.get("max_pages") or 5)))
        if not name:
            raise HTTPException(status_code=400, detail="缺少作者标签名")
        try:
            return await favorite_and_sync_author(
                ns=ns,
                name=name,
                alias=alias,
                cover_gid=cover_gid,
                max_pages=max_pages,
                settings=settings,
                db=db,
            )
        except EhentaiError as exc:
            raise HTTPException(status_code=400, detail=str(exc)) from exc

    @app.get("/api/authors/{author_id:path}/works", dependencies=[Depends(verify_token)])
    async def get_author_works_api(author_id: str) -> dict[str, Any]:
        author = db.get_author(author_id)
        if not author:
            raise HTTPException(status_code=404, detail="未找到该作者")
        works = db.list_by_author(author_id)
        canonical_works = build_author_canonical_works(author, works)
        series_works = build_author_series_works(author, canonical_works)
        official_info = get_author_official_bundle(author, works, db)
        return {
            "ok": True,
            "author": author,
            "official_info": official_info,
            "items": works,
            "canonical_works": canonical_works,
            "series_works": series_works,
        }

    @app.post("/api/authors/{author_id:path}/links", dependencies=[Depends(verify_token)])
    async def save_author_links_api(author_id: str, payload: dict[str, Any] = Body(...)) -> dict[str, Any]:
        raw_links = payload.get("links")
        if not isinstance(raw_links, list):
            raise HTTPException(status_code=400, detail="links 必须是数组")
        return save_author_custom_links(author_id=author_id, raw_links=raw_links, db=db)

    @app.post("/api/authors/{author_id:path}/probe-links", dependencies=[Depends(verify_token)])
    async def probe_author_links_api(author_id: str) -> dict[str, Any]:
        return await probe_and_save_author_links(author_id=author_id, settings=settings, db=db)

    @app.post("/api/authors/{author_id:path}/ai-official-search", dependencies=[Depends(verify_token)])
    async def ai_official_search_api(author_id: str) -> dict[str, Any]:
        try:
            return await ai_discover_and_save_official_links(author_id=author_id, settings=settings, db=db)
        except AIMatcherError as exc:
            raise HTTPException(status_code=400, detail=str(exc)) from exc
        except RuntimeError as exc:
            raise HTTPException(status_code=404, detail=str(exc)) from exc
        except Exception as exc:
            raise HTTPException(status_code=500, detail=f"AI 检索正版主页异常: {exc}") from exc

    @app.post("/api/authors/{author_id:path}/ai-dedup", dependencies=[Depends(verify_token)])
    async def ai_dedup_author_api(author_id: str) -> dict[str, Any]:
        try:
            return await run_author_ai_dedup(author_id=author_id, settings=settings, db=db)
        except AIMatcherError as exc:
            raise HTTPException(status_code=400, detail=str(exc)) from exc
        except Exception as exc:
            raise HTTPException(status_code=500, detail=f"AI 深度去重异常: {exc}") from exc

    @app.post("/api/authors/{author_id:path}/cache-zh-uncensored", dependencies=[Depends(verify_token)])
    async def cache_author_zh_uncensored_api(
        author_id: str,
        payload: dict[str, Any] = Body(default={}),
    ) -> dict[str, Any]:
        sync_first = bool(payload.get("sync_first", False))
        max_pages = min(25, max(1, int(payload.get("max_pages") or 8)))
        try:
            return await batch_cache_author_zh_uncensored(
                author_id=author_id,
                settings=settings,
                db=db,
                sync_first=sync_first,
                max_pages=max_pages,
            )
        except Cloud115Error as exc:
            raise HTTPException(status_code=400, detail=str(exc)) from exc
        except RuntimeError as exc:
            raise HTTPException(status_code=404, detail=str(exc)) from exc
        except Exception as exc:
            raise HTTPException(status_code=500, detail=str(exc)) from exc

    @app.post("/api/authors/{author_id:path}/sync", dependencies=[Depends(verify_token)])
    async def sync_author_api(
        author_id: str,
        max_pages: int = Query(default=5, ge=1, le=25),
        incremental: bool = Query(default=False),
    ) -> dict[str, Any]:
        author = db.get_author(author_id)
        if not author:
            raise HTTPException(status_code=404, detail="未找到该作者")
        return await favorite_and_sync_author(
            ns=author["ns"],
            name=author["name"],
            alias=author.get("alias", ""),
            cover_gid=author.get("cover_gid", 0),
            max_pages=max_pages,
            incremental=incremental,
            settings=settings,
            db=db,
        )

    @app.post("/api/authors/{author_id:path}/cover", dependencies=[Depends(verify_token)])
    async def set_author_cover_api(author_id: str, payload: dict[str, Any] = Body(...)) -> dict[str, Any]:
        gid = int(payload.get("gid") or 0)
        row = db.get_by_gid(gid) if gid else None
        db.update_author_sync(
            author_id,
            cover_gid=gid,
            cover_url=(row or {}).get("thumb_url") or "",
        )
        return {"ok": True, "author": db.get_author(author_id)}

    @app.post("/api/authors/{author_id:path}/rating", dependencies=[Depends(verify_token)])
    async def set_author_rating_api(author_id: str, payload: dict[str, Any] = Body(...)) -> dict[str, Any]:
        try:
            rating = int(payload.get("rating", 0))
        except (TypeError, ValueError) as exc:
            raise HTTPException(status_code=400, detail="rating 必须是 0~5 的整数") from exc
        updated = db.update_author_rating(author_id, rating)
        if not updated:
            raise HTTPException(status_code=404, detail="未找到该作者")
        return {"ok": True, "author": updated, "rating": updated["rating"]}

    @app.post("/api/authors/{author_id:path}/ai-check", dependencies=[Depends(verify_token)])
    async def ai_check_author_api(
        author_id: str,
        payload: dict[str, Any] = Body(default={}),
    ) -> dict[str, Any]:
        try:
            return await run_author_ai_check(
                author_id=author_id,
                settings=settings,
                db=db,
                require_chinese=payload.get("require_chinese") if "require_chinese" in payload else None,
                require_uncensored=payload.get("require_uncensored") if "require_uncensored" in payload else None,
                auto_push=payload.get("auto_push") if "auto_push" in payload else None,
                sync_first=payload.get("sync_first") if "sync_first" in payload else None,
            )
        except Cloud115Error as exc:
            raise HTTPException(status_code=400, detail=str(exc)) from exc
        except AIMatcherError as exc:
            raise HTTPException(status_code=400, detail=str(exc)) from exc
        except Exception as exc:
            raise HTTPException(status_code=500, detail=f"AI 分析异常: {exc}") from exc

    @app.delete("/api/authors/{author_id:path}", dependencies=[Depends(verify_token)])
    async def delete_author_api(author_id: str) -> dict[str, Any]:
        db.delete_author(author_id)
        return {"ok": True}

    # ---------- Galleries, 115 Cloud Download, Archive & Reader ----------
    @app.get("/api/galleries", dependencies=[Depends(verify_token)])
    async def list_galleries(q: str = Query(default=""), limit: int = Query(default=100, ge=1, le=500)) -> dict[str, Any]:
        return {"ok": True, "items": db.list_recent(query=q, limit=limit)}

    @app.post("/api/galleries/{gid}/cache115", dependencies=[Depends(verify_token)])
    async def cache_gallery_115_api(gid: int) -> dict[str, Any]:
        try:
            return await push_gallery_to_115(gid=gid, settings=settings, db=db)
        except Cloud115Error as exc:
            raise HTTPException(status_code=400, detail=str(exc)) from exc
        except Exception as exc:
            raise HTTPException(status_code=500, detail=str(exc)) from exc

    @app.post("/api/galleries/{gid}/archive", dependencies=[Depends(verify_token)])
    async def archive_single_gallery_api(gid: int) -> dict[str, Any]:
        res = await sync_115_tasks_and_archive(settings=settings, db=db, force_gid=gid)
        return {**res, "data": db.get_by_gid(gid)}

    @app.post("/api/tasks/sync", dependencies=[Depends(verify_token)])
    async def sync_tasks_api() -> dict[str, Any]:
        return await sync_115_tasks_and_archive(settings=settings, db=db)

    @app.post("/api/cache-dir/scan", dependencies=[Depends(verify_token)])
    async def scan_cache_dir_api(refresh_mount: bool = Query(default=True)) -> dict[str, Any]:
        return await scan_cache_directory_manual(refresh_mount=refresh_mount, settings=settings, db=db)

    @app.post("/api/library/scan", dependencies=[Depends(verify_token)])
    async def scan_library_dir_api() -> dict[str, Any]:
        return scan_existing_library_folders(settings=settings, db=db)

    @app.post("/api/galleries/{gid}/custom-tags", dependencies=[Depends(verify_token)])
    async def update_gallery_custom_tags_api(gid: int, payload: dict[str, Any] = Body(...)) -> dict[str, Any]:
        custom_unc = payload.get("custom_uncensored")
        if custom_unc is not None:
            custom_unc = str(custom_unc).strip()
            if custom_unc not in ("", "ai_decensored", "manual_uncensored", "force_censored"):
                raise HTTPException(status_code=400, detail="无效的无修正标记状态")
        raw_ctags = payload.get("custom_tags")
        ctags: list[str] | None = None
        if isinstance(raw_ctags, list):
            ctags = [str(x).strip() for x in raw_ctags if str(x).strip()]

        updated = db.update_gallery_custom_tags(
            gid,
            custom_uncensored=custom_unc,
            custom_tags=ctags,
        )
        if not updated:
            raise HTTPException(status_code=404, detail="未找到该画廊")

        # Persist user_custom.json into archived local folder and metadata_dir so file modifications carry custom tags
        sidecar_payload = json.dumps(
            {
                "gid": gid,
                "custom_uncensored": updated.get("custom_uncensored", ""),
                "custom_tags": updated.get("custom_tags", []),
            },
            ensure_ascii=False,
            indent=2,
        )
        for dir_str in (updated.get("local_path"), updated.get("metadata_dir")):
            if dir_str and Path(dir_str).is_dir():
                try:
                    (Path(dir_str) / "user_custom.json").write_text(sidecar_payload, encoding="utf-8")
                except Exception:
                    pass

        return {"ok": True, "data": updated}

    @app.delete("/api/galleries/{gid}", dependencies=[Depends(verify_token)])
    async def delete_gallery_api(
        gid: int,
        delete_files: bool = Query(default=True),
        cache_only: bool = Query(default=False),
    ) -> dict[str, Any]:
        try:
            return delete_gallery_complete(
                gid=gid,
                delete_files=delete_files,
                cache_only=cache_only,
                settings=settings,
                db=db,
            )
        except RuntimeError as exc:
            raise HTTPException(status_code=404, detail=str(exc)) from exc

    @app.post("/api/galleries/batch-delete", dependencies=[Depends(verify_token)])
    async def batch_delete_galleries_api(payload: dict[str, Any] = Body(...)) -> dict[str, Any]:
        raw_gids = payload.get("gids") or []
        if not isinstance(raw_gids, list) or not raw_gids:
            raise HTTPException(status_code=400, detail="gids 必须是非空数组")
        delete_files = bool(payload.get("delete_files", True))
        cache_only = bool(payload.get("cache_only", False))
        deleted_gids: list[int] = []
        errors: list[str] = []
        for g in raw_gids:
            try:
                gid_int = int(g)
                delete_gallery_complete(
                    gid=gid_int,
                    delete_files=delete_files,
                    cache_only=cache_only,
                    settings=settings,
                    db=db,
                )
                deleted_gids.append(gid_int)
            except Exception as exc:
                errors.append(f"{g}: {exc}")
        return {
            "ok": True,
            "deleted_count": len(deleted_gids),
            "deleted_gids": deleted_gids,
            "errors": errors,
            "message": f"已删除 {len(deleted_gids)} 部作品" if deleted_gids else "未删除任何作品",
        }

    @app.get("/api/reader/catalog", dependencies=[Depends(verify_token)])
    async def get_reader_catalog_api() -> dict[str, Any]:
        return build_cached_reader_catalog(db)

    @app.get("/api/galleries/{gid}/pages", dependencies=[Depends(verify_token)])
    async def get_gallery_pages_api(gid: int) -> dict[str, Any]:
        row = db.get_by_gid(gid)
        if not row or not row.get("local_path"):
            raise HTTPException(status_code=404, detail="该作品尚未归档到本地目录")
        root = Path(row["local_path"]).resolve()
        pages = list_local_manga_pages(root)
        items = []
        for idx, p in enumerate(pages):
            rel = str(p.relative_to(root)).replace("\\", "/")
            st = p.stat()
            items.append(
                {
                    "index": idx,
                    "name": p.name,
                    "rel_path": rel,
                    "size": st.st_size,
                    "url": f"/api/galleries/{gid}/page/{idx}?n={quote(rel)}&v={st.st_mtime_ns}_{st.st_size}",
                }
            )
        return {
            "ok": True,
            "gid": gid,
            "title": row.get("title_jpn") or row.get("title"),
            "local_path": row["local_path"],
            "page_count": len(pages),
            "pages": items,
        }

    @app.post("/api/galleries/{gid}/pages/delete", dependencies=[Depends(verify_token)])
    async def delete_gallery_pages_api(gid: int, payload: dict[str, Any] = Body(...)) -> dict[str, Any]:
        raw_names = payload.get("names") or payload.get("rel_paths") or []
        if not isinstance(raw_names, list):
            raise HTTPException(status_code=400, detail="names 必须是数组")
        try:
            return delete_cached_gallery_pages(
                gid=gid,
                targets=[str(x) for x in raw_names],
                db=db,
            )
        except RuntimeError as exc:
            raise HTTPException(status_code=400, detail=str(exc)) from exc

    @app.get("/api/galleries/{gid}/page/{page_idx}")
    async def get_gallery_page_image(
        gid: int,
        page_idx: int,
        w: int | None = Query(default=None, ge=80, le=800),
    ) -> Response:
        row = db.get_by_gid(gid)
        if not row or not row.get("local_path"):
            raise HTTPException(status_code=404, detail="作品本地目录不存在")
        pages = list_local_manga_pages(row["local_path"])
        if page_idx < 0 or page_idx >= len(pages):
            raise HTTPException(status_code=404, detail="页码超出范围")
        page_path = pages[page_idx]
        if w is not None:
            st = page_path.stat()
            thumb_dir = settings.data_dir / "thumbs" / str(gid)
            thumb_file = thumb_dir / f"{page_idx}_w{w}_{st.st_mtime_ns}.jpg"
            if thumb_file.is_file():
                return FileResponse(thumb_file, media_type="image/jpeg", headers={"Cache-Control": "public, max-age=86400"})
            thumb_bytes = await asyncio.to_thread(generate_thumbnail_jpeg_bytes, page_path, w)
            if thumb_bytes:
                try:
                    thumb_dir.mkdir(parents=True, exist_ok=True)
                    thumb_file.write_bytes(thumb_bytes)
                except Exception:
                    pass
                return Response(content=thumb_bytes, media_type="image/jpeg", headers={"Cache-Control": "public, max-age=86400"})
        return FileResponse(page_path, headers={"Cache-Control": "no-cache"})

    @app.get("/api/cover/{gid}")
    async def get_cover(gid: int) -> Response:
        row = db.get_by_gid(gid)
        if not row:
            raise HTTPException(status_code=404, detail="封面不存在")

        def _maybe_save_dhash(img_bytes: bytes | None) -> None:
            if img_bytes and not row.get("cover_dhash"):
                dh = compute_image_dhash(img_bytes)
                if dh:
                    db.update_gallery_cover_dhash(gid, dh)

        if row.get("metadata_dir"):
            cover_path = Path(row["metadata_dir"]) / "cover.jpg"
            if cover_path.is_file():
                if not row.get("cover_dhash"):
                    _maybe_save_dhash(cover_path.read_bytes())
                return FileResponse(cover_path, media_type="image/jpeg")
        if row.get("local_path"):
            local_cover = Path(row["local_path"]) / "cover.jpg"
            if local_cover.is_file():
                if not row.get("cover_dhash"):
                    _maybe_save_dhash(local_cover.read_bytes())
                return FileResponse(local_cover, media_type="image/jpeg")
            pages = list_local_manga_pages(row["local_path"])
            if pages:
                return FileResponse(pages[0])

        cached_cover = settings.covers_dir / f"{gid}.jpg"
        if cached_cover.is_file():
            if not row.get("cover_dhash"):
                _maybe_save_dhash(cached_cover.read_bytes())
            return FileResponse(cached_cover, media_type="image/jpeg")

        if row.get("thumb_url"):
            rt = get_runtime_config(settings, db)
            data = await download_cover_bytes(
                row["thumb_url"],
                proxy_url=settings.proxy_url,
                domain_fronting=settings.eh_domain_fronting,
                eh_cookie=rt["eh_cookie"],
            )
            if data:
                cached_cover.write_bytes(data)
                _maybe_save_dhash(data)
                return Response(content=data, media_type="image/jpeg")

        raise HTTPException(status_code=404, detail="封面获取失败")

    return app


app = create_app()
