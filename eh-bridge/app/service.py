from __future__ import annotations

import asyncio
import logging
import os
import shutil
from pathlib import Path
from typing import Any

from .ai_matcher import (
    analyze_author_catalog_with_ai,
    chat_with_library_ai,
    deduplicate_author_works_with_ai,
    discover_official_links_with_ai,
)
from .creator_links import (
    classify_link,
    enrich_author_official_info,
    get_offline_creator_profile,
    probe_dlsite_official_links,
)
from .work_organizer import (
    compute_visual_similarity_candidates,
    normalize_key,
    organize_author_series,
    organize_author_works,
    parse_size_to_bytes,
)
from .archiver import (
    ARCHIVE_EXTS,
    archive_entry_to_library,
    compute_image_dhash,
    count_images_in_dir,
    delete_local_manga_pages,
    dir_has_archives_or_images,
    find_matching_cache_entry,
    list_local_manga_pages,
    sample_gallery_page_hashes,
)
from .cloud115 import (
    add_offline_magnet,
    delete_115_file,
    ensure_target_folder,
    fetch_offline_tasks_by_hash,
    list_115_folder_files,
    refresh_feiniu_115_mount,
)
from .config import Settings
from .db import GalleryDatabase
from .ehentai import (
    build_category_subdir,
    detect_uncensored_type,
    download_cover_bytes,
    download_torrent_bytes,
    extract_candidate_authors,
    extract_gallery_id_token,
    extract_jp_creator_alias,
    fetch_galleries_batch,
    fetch_gallery_metadata,
    format_bytes,
    is_chinese_gallery,
    parse_tags,
    pick_primary_creator,
    sanitize_filename,
    search_author_gid_tokens,
    select_latest_torrent,
)
from .metadata_writer import save_gallery_metadata
from .qbittorrent import push_to_qbittorrent

logger = logging.getLogger("eh-bridge.service")

_ARCHIVE_LOCK = asyncio.Lock()


def get_runtime_config(settings: Settings, db: GalleryDatabase) -> dict[str, Any]:
    ov = db.get_all_settings()

    def pick_bool(key: str, default: bool) -> bool:
        if key not in ov:
            return default
        return ov[key].strip().lower() not in ("0", "false", "no", "off")

    return {
        "library_dir": ov.get("library_dir", "").strip() or settings.library_dir,
        "cache_115_dir": ov.get("cache_115_dir", "").strip() or settings.cache_115_dir,
        "auto_archive": pick_bool("auto_archive", settings.auto_archive),
        "delete_after_archive": pick_bool("delete_after_archive", settings.delete_after_archive),
        "cloud115_cookie": ov.get("cloud115_cookie", "").strip() or settings.cloud115_cookie,
        "cloud115_target_cid": ov.get("cloud115_target_cid", "").strip() or settings.cloud115_target_cid,
        "cloud115_folder_name": ov.get("cloud115_folder_name", "").strip() or settings.cloud115_folder_name,
        "ai_base_url": ov.get("ai_base_url", "").strip() or settings.ai_base_url,
        "ai_api_key": ov.get("ai_api_key", "").strip() or settings.ai_api_key,
        "ai_model": ov.get("ai_model", "").strip() or settings.ai_model,
        "eh_cookie": ov.get("eh_cookie", "").strip() or os.getenv("EH_COOKIE", "").strip(),
        "ai_chase_require_chinese": pick_bool("ai_chase_require_chinese", True),
        "ai_chase_require_uncensored": pick_bool("ai_chase_require_uncensored", True),
        "ai_chase_auto_push_115": pick_bool("ai_chase_auto_push_115", False),
        "ai_chase_sync_before_check": pick_bool("ai_chase_sync_before_check", True),
    }


def _resolve_author_folder_name(gallery: dict[str, Any], db: GalleryDatabase) -> str:
    aid = gallery.get("author_id") or ""
    if aid:
        author = db.get_author(aid)
        if author:
            return sanitize_filename(author.get("alias") or author["name"], fallback=author["name"], max_len=60)
    alias = extract_jp_creator_alias(gallery.get("title_jpn") or "")
    creator = gallery.get("creator") or "未分类作者"
    return sanitize_filename(alias or creator, fallback="未分类作者", max_len=60)


def _gdata_to_record(
    gdata: dict[str, Any],
    *,
    author_id: str = "",
    metadata_dir: str = "",
) -> dict[str, Any]:
    gid = int(gdata["gid"])
    token = str(gdata["token"]).lower()
    title = str(gdata.get("title") or "")
    title_jpn = str(gdata.get("title_jpn") or "")
    category = str(gdata.get("category") or "Misc")
    rating = str(gdata.get("rating") or "")
    filecount = int(gdata.get("filecount") or 0)
    posted_ts = int(gdata.get("posted") or 0)
    thumb = str(gdata.get("thumb") or "")

    tags_dict = parse_tags(gdata.get("tags"))
    creator = pick_primary_creator(tags_dict)
    selected_torrent = select_latest_torrent(gdata.get("torrents"))
    torrent_fsize = int(selected_torrent.get("fsize") or 0) if selected_torrent else 0
    torrent_size_str = format_bytes(torrent_fsize) if selected_torrent else "无可用种子"
    torrent_hash = str(selected_torrent["hash"]).lower() if selected_torrent else ""
    torrent_name = str(selected_torrent.get("name") or "") if selected_torrent else ""
    current_gid = int(gdata.get("current_gid") or 0)

    if not author_id:
        cands = extract_candidate_authors(tags_dict, title_jpn)
        if cands:
            author_id = cands[0]["id"]

    utype = detect_uncensored_type(tags_dict, title, title_jpn)
    return {
        "gid": gid,
        "token": token,
        "title": title,
        "title_jpn": title_jpn,
        "category": category,
        "creator": creator,
        "author_id": author_id,
        "rating": rating,
        "filecount": filecount,
        "posted": posted_ts,
        "thumb_url": thumb,
        "source_url": f"https://e-hentai.org/g/{gid}/{token}/",
        "tags": tags_dict,
        "is_chinese": is_chinese_gallery(tags_dict, title, title_jpn),
        "is_uncensored": bool(utype),
        "uncensored_type": utype,
        "torrent_hash": torrent_hash,
        "torrent_name": torrent_name,
        "torrent_size": torrent_size_str,
        "torrent_fsize": torrent_fsize,
        "current_gid": current_gid,
        "metadata_dir": metadata_dir,
        "_selected_torrent": selected_torrent,
    }


async def ensure_gallery_cover_and_metadata(
    gdata_or_row: dict[str, Any],
    settings: Settings,
    db: GalleryDatabase,
) -> Path:
    gid = int(gdata_or_row["gid"])
    existing = db.get_by_gid(gid)
    if existing and existing.get("metadata_dir"):
        mdir = Path(existing["metadata_dir"])
        if (mdir / "metadata.json").is_file() and (mdir / "cover.jpg").is_file():
            return mdir

    thumb_url = gdata_or_row.get("thumb") or gdata_or_row.get("thumb_url") or (existing or {}).get("thumb_url")
    rt = get_runtime_config(settings, db)
    cover_bytes = await download_cover_bytes(
        thumb_url,
        proxy_url=settings.proxy_url,
        domain_fronting=settings.eh_domain_fronting,
        eh_cookie=rt["eh_cookie"],
    )
    if cover_bytes:
        dhash = compute_image_dhash(cover_bytes)
        if dhash:
            db.update_gallery_cover_dhash(gid, dhash)
    tags_dict = gdata_or_row.get("tags") or parse_tags(gdata_or_row.get("tags"))
    selected_torrent = gdata_or_row.get("_selected_torrent")
    if selected_torrent is None and gdata_or_row.get("torrent_hash"):
        selected_torrent = {
            "hash": gdata_or_row["torrent_hash"],
            "name": gdata_or_row.get("torrent_name", ""),
        }

    mdir = save_gallery_metadata(
        metadata_root=settings.metadata_dir,
        gid=gid,
        title=str(gdata_or_row.get("title") or ""),
        title_jpn=str(gdata_or_row.get("title_jpn") or ""),
        category=str(gdata_or_row.get("category") or "Misc"),
        rating=str(gdata_or_row.get("rating") or ""),
        filecount=int(gdata_or_row.get("filecount") or 0),
        posted_ts=int(gdata_or_row.get("posted") or 0),
        source_url=f"https://e-hentai.org/g/{gid}/{gdata_or_row['token']}/",
        tags_dict=tags_dict,
        raw_gdata=gdata_or_row,
        selected_torrent=selected_torrent,
        cover_bytes=cover_bytes,
    )
    return mdir


async def process_gallery_push(
    *,
    text: str,
    settings: Settings,
    db: GalleryDatabase,
    force: bool = False,
) -> dict[str, Any]:
    gid, token = extract_gallery_id_token(text)
    existing = db.get_by_gid(gid)
    if existing and not force:
        cands = extract_candidate_authors(existing["tags"], existing.get("title_jpn", ""))
        return {
            "ok": True,
            "duplicate": True,
            "message": f"ℹ️ 已解析：[{existing['category']}/{existing['creator']}] {existing['title_jpn'] or existing['title']}",
            "data": existing,
            "candidate_authors": cands,
        }

    rt = get_runtime_config(settings, db)
    gdata = await fetch_gallery_metadata(
        gid,
        token,
        proxy_url=settings.proxy_url,
        domain_fronting=settings.eh_domain_fronting,
        eh_cookie=rt["eh_cookie"],
    )
    rec = _gdata_to_record(gdata)
    mdir = await ensure_gallery_cover_and_metadata({**gdata, **rec}, settings, db)
    rec["metadata_dir"] = str(mdir)

    if not rec["torrent_hash"]:
        rec["torrent_status"] = "无可用种子（仅保存元数据）"
        status_note = "无可用种子"
    elif settings.qb_url:
        category_subdir, _ = build_category_subdir(rec["category"], rec["tags"])
        t_bytes = await download_torrent_bytes(
            gid,
            rec["torrent_hash"],
            proxy_url=settings.proxy_url,
            domain_fronting=settings.eh_domain_fronting,
        )
        qb_res = await push_to_qbittorrent(
            qb_url=settings.qb_url,
            qb_user=settings.qb_user,
            qb_pass=settings.qb_pass,
            save_root=settings.qb_save_root,
            category_subdir=category_subdir,
            category=rec["category"],
            gid=gid,
            torrent_info=rec["_selected_torrent"],
            torrent_bytes=t_bytes,
            eh_tracker_url=settings.eh_tracker_url,
        )
        rec["save_path"] = qb_res["save_path"]
        rec["torrent_status"] = f"已推送 qB ({qb_res['method']})"
        status_note = rec["torrent_size"]
    else:
        if not existing:
            rec["torrent_status"] = "未缓存（可推送 115 云下载）"
        status_note = rec["torrent_size"]

    rec.pop("_selected_torrent", None)
    db.upsert(rec)
    saved = db.get_by_gid(gid) or rec
    cands = extract_candidate_authors(saved["tags"], saved.get("title_jpn", ""))

    display_title = saved.get("title_jpn") or saved.get("title")
    return {
        "ok": True,
        "duplicate": False,
        "message": f"✅ 已解析：[{saved['category']}/{saved['creator']}] {display_title} ({status_note})",
        "data": saved,
        "candidate_authors": cands,
    }


async def _backfill_author_cover_dhashes(
    *,
    galleries: list[dict[str, Any]],
    settings: Settings,
    db: GalleryDatabase,
    eh_cookie: str = "",
    limit: int = 35,
) -> None:
    """Compute missing cover dHash for an author's galleries (local disk first, then bounded remote cover fetch)."""
    missing: list[dict[str, Any]] = []
    for g in galleries:
        if g.get("cover_dhash"):
            continue
        gid = int(g["gid"])
        # 1. Check local cover.jpg / cached cover.jpg cleanly without network
        local_bytes: bytes | None = None
        for p in (
            Path(g["metadata_dir"]) / "cover.jpg" if g.get("metadata_dir") else None,
            settings.covers_dir / f"{gid}.jpg",
            Path(g["local_path"]) / "cover.jpg" if g.get("local_path") else None,
        ):
            if p and p.is_file():
                try:
                    local_bytes = p.read_bytes()
                    break
                except Exception:
                    pass
        if local_bytes:
            dh = compute_image_dhash(local_bytes)
            if dh:
                g["cover_dhash"] = dh
                db.update_gallery_cover_dhash(gid, dh)
                continue
        if g.get("thumb_url"):
            missing.append(g)

    if not missing:
        return

    sem = asyncio.Semaphore(6)

    async def _fetch_one(row: dict[str, Any]) -> None:
        gid = int(row["gid"])
        async with sem:
            data = await download_cover_bytes(
                row["thumb_url"],
                proxy_url=settings.proxy_url,
                domain_fronting=settings.eh_domain_fronting,
                eh_cookie=eh_cookie,
            )
        if not data:
            return
        try:
            (settings.covers_dir / f"{gid}.jpg").write_bytes(data)
        except Exception:
            pass
        dh = compute_image_dhash(data)
        if dh:
            row["cover_dhash"] = dh
            db.update_gallery_cover_dhash(gid, dh)

    await asyncio.gather(*(_fetch_one(row) for row in missing[:limit]), return_exceptions=True)


async def favorite_and_sync_author(
    *,
    ns: str,
    name: str,
    alias: str = "",
    cover_gid: int = 0,
    max_pages: int = 5,
    incremental: bool = False,
    settings: Settings,
    db: GalleryDatabase,
) -> dict[str, Any]:
    rt = get_runtime_config(settings, db)
    prof = get_offline_creator_profile(ns, name)
    seed_alias = alias.strip() or prof["jp_name"]
    author = db.upsert_author(ns=ns, name=name, alias=seed_alias, cover_gid=cover_gid)
    author_id = author["id"]

    existing_works = db.list_by_author(author_id)
    known_gids = {int(w["gid"]) for w in existing_works}

    gid_tokens = await search_author_gid_tokens(
        author["ns"],
        author["name"],
        max_pages=max_pages,
        known_gids=known_gids,
        incremental=incremental,
        eh_cookie=rt["eh_cookie"],
        proxy_url=settings.proxy_url,
        domain_fronting=settings.eh_domain_fronting,
    )

    to_fetch = [(g, t) for g, t in gid_tokens if (not incremental or g not in known_gids)]
    gdata_list = await fetch_galleries_batch(
        to_fetch,
        eh_cookie=rt["eh_cookie"],
        proxy_url=settings.proxy_url,
        domain_fronting=settings.eh_domain_fronting,
    ) if to_fetch else []

    detected_alias = author.get("alias") or prof["jp_name"] or ""
    top_gid = author.get("cover_gid") or 0
    top_thumb = author.get("cover_url") or ""

    for idx, gdata in enumerate(gdata_list):
        rec = _gdata_to_record(gdata, author_id=author_id)
        if not detected_alias and rec["title_jpn"]:
            detected_alias = extract_jp_creator_alias(rec["title_jpn"], ns=author["ns"])
        if idx == 0:
            if not top_gid:
                top_gid = rec["gid"]
            if not top_thumb:
                top_thumb = rec["thumb_url"]
        rec.pop("_selected_torrent", None)
        db.upsert(rec)

    # Ensure author's cover gallery has local cover.jpg downloaded
    if top_gid:
        cover_row = db.get_by_gid(top_gid)
        if cover_row:
            mdir = await ensure_gallery_cover_and_metadata(cover_row, settings, db)
            cover_row["metadata_dir"] = str(mdir)
            db.upsert(cover_row)

    # Compute cover perceptual hashes for recently synced / unhashed works to boost pHash+pages dedup
    try:
        refreshed_gals = db.list_by_author(author_id)
        await _backfill_author_cover_dhashes(
            galleries=refreshed_gals,
            settings=settings,
            db=db,
            eh_cookie=rt["eh_cookie"],
            limit=35,
        )
    except Exception as exc:
        logger.debug("dHash 回填跳过: %s", exc)

    db.update_author_sync(
        author_id,
        alias=detected_alias or None,
        cover_gid=top_gid or None,
        cover_url=top_thumb or None,
        mark_synced=True,
    )
    refreshed_authors = [a for a in db.list_authors_with_stats() if a["id"] == author_id]
    return {
        "ok": True,
        "synced_count": len(gdata_list),
        "author": refreshed_authors[0] if refreshed_authors else db.get_author(author_id),
    }


async def push_gallery_to_115(
    *,
    gid: int,
    settings: Settings,
    db: GalleryDatabase,
) -> dict[str, Any]:
    row = db.get_by_gid(gid)
    if not row:
        raise RuntimeError(f"画廊 {gid} 不存在")
    if not row.get("torrent_hash"):
        raise RuntimeError("该画廊没有可用种子，无法推送 115 云下载")

    rt = get_runtime_config(settings, db)
    cookie = rt["cloud115_cookie"]
    target_cid = await ensure_target_folder(
        cookie,
        folder_name=rt["cloud115_folder_name"],
        preferred_cid=rt["cloud115_target_cid"],
    )
    if target_cid != rt["cloud115_target_cid"]:
        db.set_settings({"cloud115_target_cid": target_cid})

    # Ensure metadata + cover are saved locally
    mdir = await ensure_gallery_cover_and_metadata(row, settings, db)
    if not row.get("metadata_dir"):
        row["metadata_dir"] = str(mdir)
        db.upsert(row)

    push_res = await add_offline_magnet(
        cookie,
        torrent_hash=row["torrent_hash"],
        target_cid=target_cid,
    )
    task = push_res.get("task") or {}
    is_done = task.get("status") == 2 or task.get("display_status") == "finished"
    pct = 100 if is_done else int(task.get("display_percent") or task.get("percentDone") or 0)
    file_id = str(task.get("file_id") or "")
    t_name = str(task.get("name") or row.get("torrent_name") or "")
    if t_name and t_name != row.get("torrent_name"):
        row["torrent_name"] = t_name
        db.upsert(row)

    if is_done:
        db.update_gallery_cache_state(
            gid,
            cache_state="ready_to_archive",
            progress_115=100,
            cloud115_file_id=file_id,
            torrent_status="115 云端秒离线完成，等待解压归档...",
        )
        if rt["auto_archive"]:
            asyncio.create_task(sync_115_tasks_and_archive(settings=settings, db=db, force_gid=gid))
    else:
        db.update_gallery_cache_state(
            gid,
            cache_state="downloading_115",
            progress_115=pct,
            cloud115_file_id=file_id,
            torrent_status=f"115 云下载中 ({pct}%)",
        )

    updated = db.get_by_gid(gid)
    return {
        "ok": True,
        "message": "⚡ 115 秒离线完成，正在自动解压归档！" if is_done and rt["auto_archive"] else f"☁️ 已提交至 115 云下载 ({pct}%)",
        "data": updated,
    }


def _zh_uncensored_largest_key(g: dict[str, Any]) -> tuple[int, int, int, int, float, int]:
    fsize = int(g.get("torrent_fsize") or 0) or parse_size_to_bytes(g.get("torrent_size"))
    unc_native = 1 if g.get("uncensored_type") != "decensored" else 0
    pages = int(g.get("filecount") or 0)
    try:
        rating = float(g.get("rating") or 0.0)
    except (TypeError, ValueError):
        rating = 0.0
    posted = int(g.get("posted") or 0)
    has_tor = 1 if g.get("torrent_hash") else 0
    return (has_tor, fsize, unc_native, pages, rating, posted)


async def batch_cache_author_zh_uncensored(
    *,
    author_id: str,
    settings: Settings,
    db: GalleryDatabase,
    sync_first: bool = False,
    max_pages: int = 8,
) -> dict[str, Any]:
    author = db.get_author(author_id)
    if not author:
        raise RuntimeError("未找到该作者")

    if sync_first:
        await favorite_and_sync_author(
            ns=author["ns"],
            name=author["name"],
            alias=author.get("alias", ""),
            cover_gid=author.get("cover_gid", 0),
            max_pages=max_pages,
            incremental=True,
            settings=settings,
            db=db,
        )
        author = db.get_author(author_id) or author

    galleries = db.list_by_author(author_id)
    canonical_works = build_author_canonical_works(author, galleries)

    matched_works_count = 0
    skipped_cached_count = 0
    no_torrent_count = 0
    pushed_items: list[dict[str, Any]] = []
    errors: list[str] = []

    for work in canonical_works:
        variants = work.get("variants") or []
        zh_unc_variants = [
            v for v in variants
            if v.get("is_chinese") and v.get("effective_uncensored")
        ]
        if not zh_unc_variants:
            continue

        matched_works_count += 1
        already_cached_or_active = any(
            v.get("cache_state") in ("cached", "downloading_115", "ready_to_archive", "archiving")
            for v in zh_unc_variants
        )
        if already_cached_or_active:
            skipped_cached_count += 1
            continue

        downloadable = [v for v in zh_unc_variants if v.get("torrent_hash")]
        if not downloadable:
            no_torrent_count += 1
            continue

        best_largest = max(downloadable, key=_zh_uncensored_largest_key)
        gid = int(best_largest["gid"])
        try:
            await push_gallery_to_115(gid=gid, settings=settings, db=db)
            pushed_items.append(
                {
                    "gid": gid,
                    "title": work.get("canonical_title") or best_largest.get("title_jpn") or best_largest.get("title") or f"GID {gid}",
                    "torrent_size": best_largest.get("torrent_size") or "",
                    "torrent_fsize": int(best_largest.get("torrent_fsize") or 0) or parse_size_to_bytes(best_largest.get("torrent_size")),
                }
            )
        except Exception as exc:
            errors.append(f"GID {gid}: {exc}")

    pushed_cnt = len(pushed_items)
    if matched_works_count == 0:
        msg = "该作者暂无符合「中文 + 无修正」的作品"
    elif pushed_cnt == 0 and skipped_cached_count > 0:
        msg = f"✅ 该作者 {matched_works_count} 部中文无修正作品均已缓存/下载中"
    else:
        msg = f"✅ 中文无修正共 {matched_works_count} 部：已选最大体积推送 {pushed_cnt} 部"
        if skipped_cached_count > 0:
            msg += f"（已跳过 {skipped_cached_count} 部）"
        if no_torrent_count > 0:
            msg += f"（{no_torrent_count} 部无种子）"

    return {
        "ok": True,
        "matched_works_count": matched_works_count,
        "pushed_count": pushed_cnt,
        "skipped_cached_count": skipped_cached_count,
        "no_torrent_count": no_torrent_count,
        "pushed_items": pushed_items,
        "errors": errors,
        "message": msg,
    }


async def _cleanup_115_after_archive(
    *,
    cookie: str,
    target_cid: str,
    row: dict[str, Any] | None,
    entry: Path,
) -> bool:
    fid = (row or {}).get("cloud115_file_id") or ""
    deleted_remote = False
    if cookie and fid:
        deleted_remote = await delete_115_file(cookie, target_cid, fid)
    if not deleted_remote and cookie and target_cid:
        try:
            files_115 = await list_115_folder_files(cookie, target_cid)
            for f115 in files_115:
                if str(f115.get("n") or "") == entry.name:
                    fid_found = str(f115.get("fid") or f115.get("cid") or "")
                    if fid_found:
                        deleted_remote = await delete_115_file(cookie, target_cid, fid_found)
                    break
        except Exception as exc:
            logger.warning("查询 115 目录清理失败 (%s): %s", entry.name, exc)

    if not deleted_remote:
        try:
            if entry.is_dir():
                shutil.rmtree(entry, ignore_errors=True)
            elif entry.is_file():
                entry.unlink(missing_ok=True)
        except Exception:
            pass
    return deleted_remote


def delete_gallery_complete(
    *,
    gid: int,
    delete_files: bool = True,
    cache_only: bool = False,
    settings: Settings,
    db: GalleryDatabase,
) -> dict[str, Any]:
    row = db.get_by_gid(gid)
    if not row:
        raise RuntimeError(f"未找到画廊 GID {gid}")

    rt = get_runtime_config(settings, db)
    lib_root = Path(rt["library_dir"]).resolve()
    removed_paths: list[str] = []

    if delete_files or cache_only:
        lp_str = str(row.get("local_path") or "").strip()
        if lp_str:
            lp = Path(lp_str).resolve()
            # Only remove directories residing cleanly under library_dir
            try:
                lp.relative_to(lib_root)
                is_safe = lp != lib_root
            except ValueError:
                is_safe = False
            if is_safe and lp.exists():
                shutil.rmtree(lp, ignore_errors=True)
                removed_paths.append(str(lp))
                # Prune empty author parent folder if no other works remain inside it
                try:
                    if lp.parent != lib_root and lp.parent.is_dir() and not any(lp.parent.iterdir()):
                        lp.parent.rmdir()
                except Exception:
                    pass

    if cache_only:
        db.update_gallery_cache_state(
            gid,
            cache_state="uncached",
            progress_115=0,
            cloud115_file_id="",
            local_path="",
            torrent_status="已删除本地缓存",
        )
        db.update_gallery_visual_hashes(gid, page_hashes={})
        return {
            "ok": True,
            "gid": gid,
            "cache_only": True,
            "removed_paths": removed_paths,
            "message": "已删除本地缓存文件夹（保留元数据条目）",
        }

    # Permanent full removal: remove metadata_dir, cached cover, thumb cache, and DB row
    if delete_files:
        mdir_str = str(row.get("metadata_dir") or "").strip()
        if mdir_str:
            mp = Path(mdir_str).resolve()
            try:
                mp.relative_to(settings.metadata_dir.resolve())
                if mp.is_dir():
                    shutil.rmtree(mp, ignore_errors=True)
                    removed_paths.append(str(mp))
            except ValueError:
                pass
        cov = settings.covers_dir / f"{gid}.jpg"
        if cov.is_file():
            cov.unlink(missing_ok=True)
        thumb_dir = settings.data_dir / "thumbs" / str(gid)
        if thumb_dir.is_dir():
            shutil.rmtree(thumb_dir, ignore_errors=True)

    db.delete_gallery(gid)
    # If author's cover was this deleted gid, clear or let stats pick next fallback
    aid = row.get("author_id") or ""
    if aid:
        author = db.get_author(aid)
        if author and int(author.get("cover_gid") or 0) == int(gid):
            remaining = db.list_by_author(aid)
            next_cov = remaining[0] if remaining else None
            db.update_author_sync(
                aid,
                cover_gid=int(next_cov["gid"]) if next_cov else 0,
                cover_url=(next_cov.get("thumb_url") or "") if next_cov else "",
            )

    return {
        "ok": True,
        "gid": gid,
        "cache_only": False,
        "removed_paths": removed_paths,
        "message": f"已整部删除「{row.get('title_jpn') or row.get('title') or gid}」",
    }


def delete_cached_gallery_pages(
    *,
    gid: int,
    targets: list[str],
    db: GalleryDatabase,
) -> dict[str, Any]:
    row = db.get_by_gid(gid)
    if not row or not row.get("local_path"):
        raise RuntimeError("该作品尚未归档到本地目录")
    if not targets:
        raise RuntimeError("请先选择要删除的页面")

    res = delete_local_manga_pages(row["local_path"], targets)
    remaining: list[Path] = res["remaining"]
    root = Path(row["local_path"]).resolve()
    new_cnt = len(remaining)
    row["filecount"] = new_cnt
    row["torrent_status"] = f"✅ 已解压归档 ({new_cnt} 页)" if new_cnt > 0 else "⚠️ 本地页面已清空"
    db.upsert(row)
    db.update_gallery_cache_state(
        gid,
        cache_state="cached",
        progress_115=100,
        local_path=row["local_path"],
        torrent_status=row["torrent_status"],
    )
    db.update_gallery_visual_hashes(gid, page_hashes={})

    from urllib.parse import quote as _quote

    pages_payload = []
    for idx, p in enumerate(remaining):
        rel = str(p.relative_to(root)).replace("\\", "/")
        st = p.stat()
        pages_payload.append(
            {
                "index": idx,
                "name": p.name,
                "rel_path": rel,
                "size": st.st_size,
                "url": f"/api/galleries/{gid}/page/{idx}?n={_quote(rel)}&v={st.st_mtime_ns}_{st.st_size}",
            }
        )

    return {
        "ok": True,
        "gid": gid,
        "deleted_count": res["deleted_count"],
        "deleted": res["deleted"],
        "page_count": new_cnt,
        "pages": pages_payload,
        "message": f"已永久删除 {res['deleted_count']} 页（剩余 {new_cnt} 页）",
    }


async def sync_115_tasks_and_archive(
    *,
    settings: Settings,
    db: GalleryDatabase,
    force_gid: int | None = None,
) -> dict[str, Any]:
    async with _ARCHIVE_LOCK:
        rt = get_runtime_config(settings, db)
        cookie = rt["cloud115_cookie"]
        active = db.list_active_tasks()
        if force_gid:
            forced_row = db.get_by_gid(force_gid)
            if forced_row and all(x["gid"] != force_gid for x in active):
                active.append(forced_row)

        if not active:
            return {"ok": True, "updated": 0, "archived": 0}

        tasks_by_hash = await fetch_offline_tasks_by_hash(cookie, max_pages=4) if cookie else {}
        updated_cnt = 0
        ready_rows: list[dict[str, Any]] = []

        for row in active:
            gid = row["gid"]
            th = (row.get("torrent_hash") or "").lower()
            t = tasks_by_hash.get(th)
            if t:
                is_done = t.get("status") == 2 or t.get("display_status") == "finished"
                pct = 100 if is_done else int(t.get("display_percent") or t.get("percentDone") or 0)
                fid = str(t.get("file_id") or row.get("cloud115_file_id") or "")
                st_text = str(t.get("status_text") or ("离线完成" if is_done else f"115 云下载中 ({pct}%)"))
                t_name = str(t.get("name") or "")
                if t_name and not row.get("torrent_name"):
                    row["torrent_name"] = t_name
                    db.upsert(row)
                if is_done:
                    db.update_gallery_cache_state(
                        gid,
                        cache_state="ready_to_archive",
                        progress_115=100,
                        cloud115_file_id=fid,
                        torrent_status="115 离线完成，待解压归档",
                    )
                    ready_rows.append(db.get_by_gid(gid) or row)
                elif t.get("status") == -1:
                    db.update_gallery_cache_state(
                        gid,
                        cache_state="error",
                        progress_115=pct,
                        torrent_status=f"115 离线失败: {st_text}",
                    )
                else:
                    db.update_gallery_cache_state(
                        gid,
                        cache_state="downloading_115",
                        progress_115=pct,
                        cloud115_file_id=fid,
                        torrent_status=f"115 云下载中 ({pct}%) · {st_text}",
                    )
                updated_cnt += 1
            elif row.get("cache_state") == "ready_to_archive" or force_gid == gid:
                ready_rows.append(row)

        should_archive = rt["auto_archive"] or (force_gid is not None)
        if not ready_rows or not should_archive:
            return {"ok": True, "updated": updated_cnt, "archived": 0}

        cache_dir = Path(rt["cache_115_dir"])
        library_dir = Path(rt["library_dir"])
        mount_refreshed = False
        archived_cnt = 0

        for row in ready_rows:
            if force_gid is not None and row["gid"] != force_gid and not rt["auto_archive"]:
                continue
            gid = row["gid"]
            entry = find_matching_cache_entry(
                cache_dir,
                torrent_name=row.get("torrent_name", ""),
                title_jpn=row.get("title_jpn", ""),
                title=row.get("title", ""),
                gid=gid,
            )
            if not entry and not mount_refreshed:
                await refresh_feiniu_115_mount(
                    host_refresh_url=settings.host_refresh_url,
                    host_refresh_token=settings.host_refresh_token,
                    rclone_rc_url=settings.rclone_rc_url,
                    folder_name=rt["cloud115_folder_name"],
                )
                mount_refreshed = True
                entry = find_matching_cache_entry(
                    cache_dir,
                    torrent_name=row.get("torrent_name", ""),
                    title_jpn=row.get("title_jpn", ""),
                    title=row.get("title", ""),
                    gid=gid,
                )

            if not entry:
                logger.info("暂未在挂载目录 %s 找到画廊 %s 的文件，稍后重试", cache_dir, gid)
                continue

            db.update_gallery_cache_state(
                gid,
                cache_state="archiving",
                progress_115=100,
                torrent_status=f"正在解压归档: {entry.name}",
            )
            author_folder = _resolve_author_folder_name(row, db)
            work_title = row.get("title_jpn") or row.get("title") or entry.stem
            mdir = Path(row["metadata_dir"]) if row.get("metadata_dir") else None

            try:
                arc_res = await asyncio.to_thread(
                    archive_entry_to_library,
                    source_entry=entry,
                    library_root=library_dir,
                    author_folder_name=author_folder,
                    work_folder_name=f"{work_title} [{gid}]",
                    staging_root=settings.data_dir / "tmp_extract",
                    metadata_dir=mdir,
                    remove_local_source=False,
                )
                if rt["delete_after_archive"]:
                    try:
                        await _cleanup_115_after_archive(
                            cookie=cookie,
                            target_cid=rt["cloud115_target_cid"],
                            row=row,
                            entry=entry,
                        )
                    except Exception as cleanup_exc:
                        logger.warning("画廊 %s 归档后清理 115 暂存失败（已保留本地归档）: %s", gid, cleanup_exc)

                db.update_gallery_cache_state(
                    gid,
                    cache_state="cached",
                    progress_115=100,
                    local_path=arc_res["local_path"],
                    torrent_status=f"✅ 已解压归档 ({arc_res['image_count']} 页)",
                )
                db.update_gallery_visual_hashes(gid, page_hashes={})
                archived_cnt += 1
            except Exception as exc:
                logger.exception("画廊 %s 解压归档失败", gid)
                db.update_gallery_cache_state(
                    gid,
                    cache_state="error",
                    torrent_status=f"解压失败: {exc}",
                )

        return {"ok": True, "updated": updated_cnt, "archived": archived_cnt}


async def scan_cache_directory_manual(
    *,
    refresh_mount: bool,
    settings: Settings,
    db: GalleryDatabase,
) -> dict[str, Any]:
    rt = get_runtime_config(settings, db)
    if refresh_mount:
        await refresh_feiniu_115_mount(
            host_refresh_url=settings.host_refresh_url,
            host_refresh_token=settings.host_refresh_token,
            rclone_rc_url=settings.rclone_rc_url,
            folder_name=rt["cloud115_folder_name"],
        )

    # First run standard tracked tasks sync & archive
    tracked_res = await sync_115_tasks_and_archive(settings=settings, db=db)

    # Next inspect remaining files in cache_115_dir and match against DB or archive standalone
    async with _ARCHIVE_LOCK:
        cache_dir = Path(rt["cache_115_dir"])
        library_dir = Path(rt["library_dir"])
        if not cache_dir.is_dir():
            return {
                "ok": False,
                "message": f"暂存目录不存在或未挂载: {cache_dir}",
                "archived_tracked": tracked_res["archived"],
                "archived_standalone": 0,
            }

        all_db_gals = db.list_recent(limit=500)
        standalone_cnt = 0
        matched_extra = 0

        for entry in list(cache_dir.iterdir()):
            if entry.name.startswith("."):
                continue
            is_arc = entry.is_file() and entry.suffix.lower() in ARCHIVE_EXTS
            is_img_dir = entry.is_dir() and dir_has_archives_or_images(entry)
            if not (is_arc or is_img_dir):
                continue

            # Try matching any uncached DB gallery first
            matched_gal: dict[str, Any] | None = None
            for g in all_db_gals:
                if g.get("cache_state") == "cached":
                    continue
                found = find_matching_cache_entry(
                    cache_dir,
                    torrent_name=g.get("torrent_name", ""),
                    title_jpn=g.get("title_jpn", ""),
                    title=g.get("title", ""),
                    gid=g["gid"],
                )
                if found and found.name == entry.name:
                    matched_gal = g
                    break

            if matched_gal:
                author_folder = _resolve_author_folder_name(matched_gal, db)
                work_title = f"{matched_gal.get('title_jpn') or matched_gal.get('title')} [{matched_gal['gid']}]"
                mdir = Path(matched_gal["metadata_dir"]) if matched_gal.get("metadata_dir") else None
                arc_res = await asyncio.to_thread(
                    archive_entry_to_library,
                    source_entry=entry,
                    library_root=library_dir,
                    author_folder_name=author_folder,
                    work_folder_name=work_title,
                    staging_root=settings.data_dir / "tmp_extract",
                    metadata_dir=mdir,
                    remove_local_source=False,
                )
                if rt["delete_after_archive"]:
                    try:
                        await _cleanup_115_after_archive(
                            cookie=rt["cloud115_cookie"],
                            target_cid=rt["cloud115_target_cid"],
                            row=matched_gal,
                            entry=entry,
                        )
                    except Exception as cleanup_exc:
                        logger.warning("画廊 %s 扫描归档后清理 115 暂存失败（已保留本地归档）: %s", matched_gal["gid"], cleanup_exc)
                db.update_gallery_cache_state(
                    matched_gal["gid"],
                    cache_state="cached",
                    progress_115=100,
                    local_path=arc_res["local_path"],
                    torrent_status=f"✅ 已解压归档 ({arc_res['image_count']} 页)",
                )
                db.update_gallery_visual_hashes(matched_gal["gid"], page_hashes={})
                matched_extra += 1
            else:
                # Standalone archive dropped into 115 漫画 folder
                alias = extract_jp_creator_alias(entry.stem) or "手动导入"
                await asyncio.to_thread(
                    archive_entry_to_library,
                    source_entry=entry,
                    library_root=library_dir,
                    author_folder_name=alias,
                    work_folder_name=entry.stem,
                    staging_root=settings.data_dir / "tmp_extract",
                    metadata_dir=None,
                    remove_local_source=False,
                )
                if rt["delete_after_archive"]:
                    await _cleanup_115_after_archive(
                        cookie=rt["cloud115_cookie"],
                        target_cid=rt["cloud115_target_cid"],
                        row=None,
                        entry=entry,
                    )
                standalone_cnt += 1

        total_arc = tracked_res["archived"] + matched_extra + standalone_cnt
        return {
            "ok": True,
            "message": f"扫描完成：本次共解压归档 {total_arc} 部作品" if total_arc else "扫描完成：暂存目录暂无新的待归档文件",
            "archived_tracked": tracked_res["archived"] + matched_extra,
            "archived_standalone": standalone_cnt,
        }


async def run_author_ai_check(
    *,
    author_id: str,
    settings: Settings,
    db: GalleryDatabase,
    require_chinese: bool | None = None,
    require_uncensored: bool | None = None,
    auto_push: bool | None = None,
    sync_first: bool | None = None,
) -> dict[str, Any]:
    author = db.get_author(author_id)
    if not author:
        raise RuntimeError("未找到该作者")
    rt = get_runtime_config(settings, db)
    eff_zh = rt["ai_chase_require_chinese"] if require_chinese is None else bool(require_chinese)
    eff_unc = rt["ai_chase_require_uncensored"] if require_uncensored is None else bool(require_uncensored)
    eff_auto_push = rt["ai_chase_auto_push_115"] if auto_push is None else bool(auto_push)
    eff_sync = rt["ai_chase_sync_before_check"] if sync_first is None else bool(sync_first)

    synced_count = 0
    if eff_sync:
        try:
            sync_res = await favorite_and_sync_author(
                ns=author["ns"],
                name=author["name"],
                alias=author.get("alias") or "",
                cover_gid=int(author.get("cover_gid") or 0),
                max_pages=5,
                incremental=True,
                settings=settings,
                db=db,
            )
            synced_count = int(sync_res.get("synced_count") or 0)
        except Exception as exc:
            logger.warning("AI 追更前同步 E 站失败（继续用现有库分析）: %s", exc)

    galleries = db.list_by_author(author_id)
    by_gid = {int(g["gid"]): g for g in galleries}
    author_folder = sanitize_filename(author.get("alias") or author["name"], fallback=author["name"], max_len=60)
    local_author_dir = Path(rt["library_dir"]) / author_folder

    report = await analyze_author_catalog_with_ai(
        base_url=rt["ai_base_url"],
        api_key=rt["ai_api_key"],
        model=rt["ai_model"],
        author_name=author["name"],
        author_alias=author.get("alias") or "",
        galleries=galleries,
        local_author_dir=local_author_dir,
        require_chinese=eff_zh,
        require_uncensored=eff_unc,
    )

    # Deterministically verify AI recommendations against user preferences & cache status
    filtered_recs: list[dict[str, Any]] = []
    seen_rec_gids: set[int] = set()
    for item in report.get("recommend_cache") or []:
        if not isinstance(item, dict):
            continue
        try:
            gid_val = int(item.get("gid") or 0)
        except (TypeError, ValueError):
            continue
        if gid_val <= 0 or gid_val in seen_rec_gids:
            continue
        gal = by_gid.get(gid_val)
        if not gal:
            continue
        if gal.get("cache_state") in ("cached", "downloading_115", "ready_to_archive", "archiving"):
            continue
        if not gal.get("torrent_hash"):
            continue
        if eff_zh and not gal.get("is_chinese"):
            continue
        if eff_unc and not gal.get("effective_uncensored"):
            continue
        seen_rec_gids.add(gid_val)
        filtered_recs.append(item)
    report["recommend_cache"] = filtered_recs
    report["preferences"] = {
        "require_chinese": eff_zh,
        "require_uncensored": eff_unc,
        "auto_push": eff_auto_push,
        "sync_first": eff_sync,
    }

    pushed_items: list[dict[str, Any]] = []
    push_errors: list[str] = []
    if eff_auto_push and filtered_recs and rt["cloud115_cookie"]:
        for rec in filtered_recs:
            rec_gid = int(rec["gid"])
            try:
                await push_gallery_to_115(gid=rec_gid, settings=settings, db=db)
                pushed_items.append({"gid": rec_gid, "title": rec.get("work_title") or str(rec_gid)})
            except Exception as exc:
                push_errors.append(f"GID {rec_gid}: {exc}")

    report["pushed_count"] = len(pushed_items)
    report["pushed_items"] = pushed_items
    if push_errors:
        report["push_errors"] = push_errors
    db.update_author_sync(author_id, ai_report=report)
    return {
        "ok": True,
        "synced_count": synced_count,
        "pushed_count": len(pushed_items),
        "pushed_items": pushed_items,
        "push_errors": push_errors,
        "report": report,
    }


def build_author_canonical_works(author: dict[str, Any], galleries: list[dict[str, Any]]) -> list[dict[str, Any]]:
    ai_dedup = author.get("ai_dedup") or {}
    merge_groups = ai_dedup.get("merge_groups") if isinstance(ai_dedup, dict) else None
    return organize_author_works(galleries, ai_merge_groups=merge_groups)


def build_author_series_works(
    author: dict[str, Any],
    canonical_works: list[dict[str, Any]],
) -> list[dict[str, Any]]:
    ai_dedup = author.get("ai_dedup") or {}
    series_groups = ai_dedup.get("series_groups") if isinstance(ai_dedup, dict) else None
    prefixes = tuple(x for x in (author.get("name"), author.get("alias")) if x)
    return organize_author_series(
        canonical_works,
        ai_series_groups=series_groups,
        author_prefixes=prefixes,
    )


async def _ensure_author_visual_hashes(
    *,
    author_id: str,
    galleries: list[dict[str, Any]],
    settings: Settings,
    db: GalleryDatabase,
    eh_cookie: str,
) -> list[dict[str, Any]]:
    await _backfill_author_cover_dhashes(
        galleries=galleries,
        settings=settings,
        db=db,
        eh_cookie=eh_cookie,
        limit=60,
    )
    for g in galleries:
        lpath = str(g.get("local_path") or "").strip()
        if not lpath or not Path(lpath).is_dir():
            continue
        existing_ph = g.get("page_hashes")
        if isinstance(existing_ph, dict) and existing_ph.get("samples"):
            continue
        ph = await asyncio.to_thread(sample_gallery_page_hashes, lpath)
        if ph.get("samples"):
            db.update_gallery_visual_hashes(int(g["gid"]), page_hashes=ph)
    return db.list_by_author(author_id)


async def run_author_ai_dedup(
    *,
    author_id: str,
    settings: Settings,
    db: GalleryDatabase,
) -> dict[str, Any]:
    author = db.get_author(author_id)
    if not author:
        raise RuntimeError("未找到该作者")
    rt = get_runtime_config(settings, db)
    galleries = db.list_by_author(author_id)
    galleries = await _ensure_author_visual_hashes(
        author_id=author_id,
        galleries=galleries,
        settings=settings,
        db=db,
        eh_cookie=rt["eh_cookie"],
    )
    visual_matches = compute_visual_similarity_candidates(galleries)
    dedup_res = await deduplicate_author_works_with_ai(
        base_url=rt["ai_base_url"],
        api_key=rt["ai_api_key"],
        model=rt["ai_model"],
        author_name=author["name"],
        author_alias=author.get("alias") or "",
        galleries=galleries,
        visual_hash_matches=visual_matches,
    )
    dedup_res["visual_matches_count"] = len(visual_matches)
    db.update_author_sync(author_id, ai_dedup=dedup_res)
    updated_author = db.get_author(author_id) or author
    canonical_works = build_author_canonical_works(updated_author, galleries)
    series_works = build_author_series_works(updated_author, canonical_works)
    return {
        "ok": True,
        "summary": dedup_res["summary"],
        "merge_groups_count": len(dedup_res["merge_groups"]),
        "series_groups_count": len(dedup_res.get("series_groups") or []),
        "visual_matches_count": len(visual_matches),
        "visual_matches": visual_matches[:15],
        "canonical_works_count": len(canonical_works),
        "canonical_works": canonical_works,
        "series_works": series_works,
    }


def get_author_official_bundle(author: dict[str, Any], galleries: list[dict[str, Any]], db: GalleryDatabase) -> dict[str, Any]:
    fav_ids = {a["id"] for a in db.list_authors_with_stats()}
    return enrich_author_official_info(
        author=author,
        galleries=galleries,
        favorited_author_ids=fav_ids,
    )


async def probe_and_save_author_links(
    *,
    author_id: str,
    settings: Settings,
    db: GalleryDatabase,
) -> dict[str, Any]:
    author = db.get_author(author_id)
    if not author:
        raise RuntimeError("未找到该作者")
    galleries = db.list_by_author(author_id)
    canonical = build_author_canonical_works(author, galleries)
    bundle = get_author_official_bundle(author, galleries, db)

    keywords: list[str] = []
    if bundle["primary_circle"]:
        keywords.append(bundle["primary_circle"])
    if author.get("alias"):
        keywords.append(author["alias"])
    for w in canonical[:3]:
        if w.get("canonical_title"):
            keywords.append(str(w["canonical_title"]).split("#", 1)[0].strip())

    probed = await probe_dlsite_official_links(keywords=keywords, proxy_url=settings.proxy_url)
    existing_custom = list(author.get("custom_links") or [])
    seen_urls = {x.get("url") for x in existing_custom if isinstance(x, dict)}
    seen_urls.update(x["url"] for x in bundle["official_links"])

    added = 0
    for lk in probed:
        if lk["url"] not in seen_urls:
            existing_custom.append({"label": lk["label"], "url": lk["url"]})
            seen_urls.add(lk["url"])
            added += 1

    if added > 0:
        db.update_author_sync(author_id, custom_links=existing_custom)
        author = db.get_author(author_id) or author

    return {
        "ok": True,
        "added_count": added,
        "official_info": get_author_official_bundle(author, galleries, db),
    }


async def ai_discover_and_save_official_links(
    *,
    author_id: str,
    settings: Settings,
    db: GalleryDatabase,
) -> dict[str, Any]:
    author = db.get_author(author_id)
    if not author:
        raise RuntimeError("未找到该作者")
    rt = get_runtime_config(settings, db)
    galleries = db.list_by_author(author_id)
    canonical = build_author_canonical_works(author, galleries)
    bundle = get_author_official_bundle(author, galleries, db)

    keywords: list[str] = []
    if bundle["primary_circle"]:
        keywords.append(bundle["primary_circle"])
    if author.get("alias"):
        keywords.append(author["alias"])
    for w in canonical[:3]:
        if w.get("canonical_title"):
            keywords.append(str(w["canonical_title"]).split("#", 1)[0].strip())

    probed = await probe_dlsite_official_links(keywords=keywords, proxy_url=settings.proxy_url)
    sample_titles = [
        (g.get("title_jpn") or g.get("title") or "")
        for g in galleries[:8]
        if (g.get("title_jpn") or g.get("title"))
    ]
    ai_res = await discover_official_links_with_ai(
        base_url=rt["ai_base_url"],
        api_key=rt["ai_api_key"],
        model=rt["ai_model"],
        author_name=author["name"],
        author_alias=author.get("alias") or "",
        primary_circle=bundle.get("primary_circle") or "",
        sample_titles=sample_titles,
        existing_links=bundle.get("official_links") or [],
        dlsite_hits=probed,
    )

    existing_custom = list(author.get("custom_links") or [])
    seen_urls = {x.get("url") for x in existing_custom if isinstance(x, dict)}
    seen_urls.update(x["url"] for x in bundle.get("official_links") or [])

    added = 0
    for lk in [*probed, *(ai_res.get("links") or [])]:
        url = str(lk.get("url") or "").strip()
        if url.startswith(("http://", "https://")) and url not in seen_urls:
            info = classify_link(url, str(lk.get("label") or ""))
            existing_custom.append({"label": info["label"], "url": info["url"]})
            seen_urls.add(url)
            added += 1

    if added > 0:
        db.update_author_sync(author_id, custom_links=existing_custom)
        author = db.get_author(author_id) or author

    return {
        "ok": True,
        "added_count": added,
        "summary": ai_res.get("summary") or f"AI 检索完成，新增 {added} 个主页",
        "official_info": get_author_official_bundle(author, galleries, db),
    }


def build_cached_reader_catalog(db: GalleryDatabase) -> dict[str, Any]:
    """
    Build a deterministic, sequence-ordered catalog of all locally cached works across
    all authors so the reader supports instant cross-author Work/Episode Picker & Auto-Next.
    """
    authors = db.list_authors_with_stats()
    seen_gids: set[int] = set()
    flat_items: list[dict[str, Any]] = []
    author_sections: list[dict[str, Any]] = []

    for author in authors:
        aid = author["id"]
        aname = author.get("alias") or author["name"]
        arating = int(author.get("rating") or 0)
        gals = db.list_by_author(aid)
        canonical = build_author_canonical_works(author, gals)
        series_list = build_author_series_works(author, canonical)

        sec_items: list[dict[str, Any]] = []
        for s in series_list:
            stitle = str(s.get("series_title") or "")
            is_series = bool(s.get("is_series"))
            sbadge = str(s.get("series_badge") or "")
            for part in s.get("parts") or []:
                work = part.get("work") or {}
                plabel = str(part.get("part_label") or "")
                variants = [
                    v for v in (work.get("variants") or [])
                    if v.get("cache_state") == "cached" and str(v.get("local_path") or "").strip()
                ]
                for v in variants:
                    gid = int(v["gid"])
                    if gid in seen_gids:
                        continue
                    seen_gids.add(gid)
                    item = {
                        "gid": gid,
                        "title": str(v.get("title_jpn") or v.get("title") or work.get("canonical_title") or f"GID {gid}"),
                        "canonical_title": str(work.get("canonical_title") or ""),
                        "author_id": aid,
                        "author_name": aname,
                        "author_rating": arating,
                        "series_title": stitle if is_series else "",
                        "series_badge": sbadge if is_series else "",
                        "part_label": plabel if is_series else "",
                        "filecount": int(v.get("filecount") or 0),
                        "is_chinese": bool(v.get("is_chinese")),
                        "effective_uncensored": bool(v.get("effective_uncensored")),
                    }
                    sec_items.append(item)
                    flat_items.append(item)

        if sec_items:
            author_sections.append(
                {
                    "author_id": aid,
                    "author_name": aname,
                    "rating": arating,
                    "cached_count": len(sec_items),
                    "items": sec_items,
                }
            )

    # Also capture any standalone cached galleries pushed directly without a favorited author
    other_items: list[dict[str, Any]] = []
    for g in db.list_recent(limit=500):
        gid = int(g["gid"])
        if gid in seen_gids:
            continue
        if g.get("cache_state") == "cached" and str(g.get("local_path") or "").strip():
            seen_gids.add(gid)
            item = {
                "gid": gid,
                "title": str(g.get("title_jpn") or g.get("title") or f"GID {gid}"),
                "canonical_title": str(g.get("title_jpn") or g.get("title") or f"GID {gid}"),
                "author_id": str(g.get("author_id") or ""),
                "author_name": str(g.get("creator") or "其他已缓存"),
                "author_rating": 0,
                "series_title": "",
                "series_badge": "",
                "part_label": "",
                "filecount": int(g.get("filecount") or 0),
                "is_chinese": bool(g.get("is_chinese")),
                "effective_uncensored": bool(g.get("effective_uncensored")),
            }
            other_items.append(item)
            flat_items.append(item)

    if other_items:
        author_sections.append(
            {
                "author_id": "_other",
                "author_name": "其他已缓存作品",
                "rating": 0,
                "cached_count": len(other_items),
                "items": other_items,
            }
        )

    return {
        "ok": True,
        "total_cached": len(flat_items),
        "authors": author_sections,
        "items": flat_items,
    }


def save_author_custom_links(
    *,
    author_id: str,
    raw_links: list[Any],
    db: GalleryDatabase,
) -> dict[str, Any]:
    author = db.get_author(author_id)
    if not author:
        raise RuntimeError("未找到该作者")
    cleaned: list[dict[str, str]] = []
    seen: set[str] = set()
    for item in raw_links:
        if isinstance(item, str):
            url = item.strip()
            lbl = ""
        elif isinstance(item, dict):
            url = str(item.get("url") or "").strip()
            lbl = str(item.get("label") or "")
        else:
            continue
        if not url.startswith(("http://", "https://")) or url in seen:
            continue
        seen.add(url)
        info = classify_link(url, lbl)
        cleaned.append({"label": info["label"], "url": info["url"]})
    db.update_author_sync(author_id, custom_links=cleaned)
    updated_author = db.get_author(author_id) or author
    galleries = db.list_by_author(author_id)
    return {
        "ok": True,
        "official_info": get_author_official_bundle(updated_author, galleries, db),
    }


def scan_existing_library_folders(*, settings: Settings, db: GalleryDatabase) -> dict[str, Any]:
    """
    Reverse-scan <library_dir>/<author>/<work> folders on disk and bind matching
    galleries in SQLite as 'cached' if they aren't linked yet.
    """
    import re as _re

    rt = get_runtime_config(settings, db)
    lib_root = Path(rt["library_dir"])
    if not lib_root.is_dir():
        return {"ok": False, "linked": 0, "message": f"漫画库目录不存在: {lib_root}"}

    all_gals = db.list_recent(limit=2000)
    by_gid = {int(g["gid"]): g for g in all_gals}
    gid_bracket_re = _re.compile(r"\[(\d{2,10})\]\s*$")
    linked = 0

    for author_dir in lib_root.iterdir():
        if not author_dir.is_dir() or author_dir.name.startswith("."):
            continue
        for work_dir in author_dir.iterdir():
            if not work_dir.is_dir() or work_dir.name.startswith("."):
                continue
            imgs = count_images_in_dir(work_dir)
            if imgs == 0:
                continue

            matched_gal: dict[str, Any] | None = None
            m = gid_bracket_re.search(work_dir.name)
            if m and int(m.group(1)) in by_gid:
                matched_gal = by_gid[int(m.group(1))]
            else:
                wnorm = normalize_key(work_dir.name)
                if len(wnorm) >= 4:
                    for g in all_gals:
                        if g.get("cache_state") == "cached" and g.get("local_path") and Path(g["local_path"]).is_dir():
                            continue
                        jnorm = normalize_key(g.get("title_jpn") or "")
                        enorm = normalize_key(g.get("title") or "")
                        if (jnorm and (wnorm in jnorm or jnorm in wnorm)) or (enorm and (wnorm in enorm or enorm in wnorm)):
                            matched_gal = g
                            break

            if matched_gal and (matched_gal.get("cache_state") != "cached" or matched_gal.get("local_path") != str(work_dir)):
                db.update_gallery_cache_state(
                    matched_gal["gid"],
                    cache_state="cached",
                    progress_115=100,
                    local_path=str(work_dir),
                    torrent_status=f"✅ 已关联本地归档 ({imgs} 页)",
                )
                linked += 1

    return {
        "ok": True,
        "linked": linked,
        "message": f"本地目录扫描完成：新关联 {linked} 部已归档漫画" if linked else "本地目录扫描完成：所有本地漫画均已关联",
    }


def _match_author_from_text(prompt: str, authors: list[dict[str, Any]]) -> str:
    low = (prompt or "").strip().lower()
    if not low:
        return ""
    for a in authors:
        aid = str(a["id"])
        name = str(a.get("name") or "").strip().lower()
        alias = str(a.get("alias") or "").strip().lower()
        if aid.lower() in low or (name and len(name) >= 3 and name in low) or (alias and len(alias) >= 2 and alias in low):
            return aid
    return ""


async def run_ai_library_chat(
    *,
    messages: list[dict[str, str]],
    author_id: str = "",
    auto_execute: bool = True,
    settings: Settings,
    db: GalleryDatabase,
) -> dict[str, Any]:
    rt = get_runtime_config(settings, db)
    authors = db.list_authors_with_stats()
    focused_aid = author_id.strip()
    if not focused_aid and messages:
        for m in reversed(messages):
            if str(m.get("role") or "") == "user":
                focused_aid = _match_author_from_text(str(m.get("content") or ""), authors)
                if focused_aid:
                    break

    authors_summary = [
        {
            "id": a["id"],
            "name": a["name"],
            "alias": a.get("alias") or "",
            "rating": int(a.get("rating") or 0),
            "cached": (a.get("stats") or {}).get("cached", 0),
            "uncached_chinese": (a.get("stats") or {}).get("uncached_chinese", 0),
            "uncached_total": (a.get("stats") or {}).get("uncached_total", 0),
        }
        for a in authors[:45]
    ]

    library_context: dict[str, Any] = {
        "total_authors": len(authors),
        "authors_summary": authors_summary,
        "ai_chase_settings": {
            "require_chinese": rt["ai_chase_require_chinese"],
            "require_uncensored": rt["ai_chase_require_uncensored"],
            "auto_push_115": rt["ai_chase_auto_push_115"],
            "sync_before_check": rt["ai_chase_sync_before_check"],
        },
    }

    if focused_aid:
        focused_author = db.get_author(focused_aid)
        if focused_author:
            gals = db.list_by_author(focused_aid)
            canonical = build_author_canonical_works(focused_author, gals)
            series = build_author_series_works(focused_author, canonical)
            visual_matches = compute_visual_similarity_candidates(gals)
            library_context["focused_author"] = {
                "id": focused_aid,
                "name": focused_author["name"],
                "alias": focused_author.get("alias") or "",
                "rating": int(focused_author.get("rating") or 0),
                "series_overview": [
                    {
                        "series_title": s.get("series_title"),
                        "is_series": bool(s.get("is_series")),
                        "badge": s.get("series_badge") or "",
                        "parts": [
                            {
                                "label": p.get("part_label") or "",
                                "gid": (p.get("work") or {}).get("best_variant", {}).get("gid"),
                                "cached": (p.get("work") or {}).get("has_cached"),
                                "zh": (p.get("work") or {}).get("has_chinese"),
                                "uncensored": (p.get("work") or {}).get("effective_uncensored"),
                            }
                            for p in (s.get("parts") or [])
                        ],
                    }
                    for s in series[:40]
                ],
                "galleries": [
                    {
                        "gid": g["gid"],
                        "title": (g.get("title_jpn") or g.get("title") or "")[:90],
                        "pages": g.get("filecount") or 0,
                        "zh": bool(g.get("is_chinese")),
                        "uncensored": bool(g.get("effective_uncensored")),
                        "cache_state": g.get("cache_state"),
                        "has_torrent": bool(g.get("torrent_hash")),
                        "cover_dhash": g.get("cover_dhash") or "",
                    }
                    for g in gals[:75]
                ],
                "visual_hash_matches": visual_matches[:15],
            }

    ai_out = await chat_with_library_ai(
        base_url=rt["ai_base_url"],
        api_key=rt["ai_api_key"],
        model=rt["ai_model"],
        messages=messages,
        library_context=library_context,
    )

    executed: list[dict[str, Any]] = []
    pending_actions: list[dict[str, Any]] = []
    mutated = False

    for act in ai_out.get("actions") or []:
        atype = str(act.get("type") or "").strip()
        aid_arg = str(act.get("author_id") or focused_aid or "").strip()
        if atype == "delete_gallery":
            pending_actions.append(act)
            continue
        if not auto_execute:
            pending_actions.append(act)
            continue

        try:
            if atype == "ai_dedup" and aid_arg:
                r = await run_author_ai_dedup(author_id=aid_arg, settings=settings, db=db)
                executed.append({"type": atype, "ok": True, "summary": r.get("summary")})
                mutated = True
            elif atype == "ai_check" and aid_arg:
                r = await run_author_ai_check(
                    author_id=aid_arg,
                    settings=settings,
                    db=db,
                    require_chinese=act.get("require_chinese") if "require_chinese" in act else None,
                    require_uncensored=act.get("require_uncensored") if "require_uncensored" in act else None,
                    auto_push=act.get("auto_push") if "auto_push" in act else None,
                    sync_first=act.get("sync_first") if "sync_first" in act else None,
                )
                executed.append({"type": atype, "ok": True, "summary": r["report"].get("summary"), "pushed": r.get("pushed_count", 0)})
                mutated = True
            elif atype == "batch_cache_zh_uncensored" and aid_arg:
                r = await batch_cache_author_zh_uncensored(author_id=aid_arg, settings=settings, db=db, sync_first=bool(act.get("sync_first", False)))
                executed.append({"type": atype, "ok": True, "summary": r.get("message")})
                mutated = True
            elif atype == "push_115" and str(act.get("gid", "")).isdigit():
                r = await push_gallery_to_115(gid=int(act["gid"]), settings=settings, db=db)
                executed.append({"type": atype, "ok": True, "summary": r.get("message")})
                mutated = True
            elif atype == "set_rating" and aid_arg and "rating" in act:
                upd = db.update_author_rating(aid_arg, int(act["rating"]))
                executed.append({"type": atype, "ok": bool(upd), "summary": f"评分已设为 {act['rating']} 星" if upd else "未找到作者"})
                mutated = True
            elif atype == "update_ai_chase_settings":
                cfg_updates: dict[str, str] = {}
                for k_in, k_db in (
                    ("require_chinese", "ai_chase_require_chinese"),
                    ("require_uncensored", "ai_chase_require_uncensored"),
                    ("auto_push_115", "ai_chase_auto_push_115"),
                    ("sync_before_check", "ai_chase_sync_before_check"),
                ):
                    if k_in in act:
                        cfg_updates[k_db] = "true" if bool(act[k_in]) else "false"
                if cfg_updates:
                    db.set_settings(cfg_updates)
                    executed.append({"type": atype, "ok": True, "summary": f"已更新追更偏好: {cfg_updates}"})
                    mutated = True
            elif atype == "ai_official_search" and aid_arg:
                r = await ai_discover_and_save_official_links(author_id=aid_arg, settings=settings, db=db)
                executed.append({"type": atype, "ok": True, "summary": r.get("summary")})
                mutated = True
            elif atype == "sync_author" and aid_arg:
                au = db.get_author(aid_arg)
                if au:
                    r = await favorite_and_sync_author(
                        ns=au["ns"],
                        name=au["name"],
                        alias=au.get("alias") or "",
                        cover_gid=int(au.get("cover_gid") or 0),
                        max_pages=min(25, max(1, int(act.get("max_pages") or 5))),
                        incremental=bool(act.get("incremental", True)),
                        settings=settings,
                        db=db,
                    )
                    executed.append({"type": atype, "ok": True, "summary": f"同步新增 {r.get('synced_count', 0)} 个画廊"})
                    mutated = True
            elif atype == "scan_library":
                r = scan_existing_library_folders(settings=settings, db=db)
                executed.append({"type": atype, "ok": True, "summary": r.get("message")})
                mutated = True
        except Exception as exc:
            executed.append({"type": atype, "ok": False, "summary": str(exc)})

    return {
        "ok": True,
        "reply": ai_out["reply"],
        "executed": executed,
        "pending_actions": pending_actions,
        "focused_author_id": focused_aid,
        "mutated": mutated,
    }
