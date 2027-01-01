from __future__ import annotations

import json
import sqlite3
from contextlib import closing
from datetime import datetime, timezone
from pathlib import Path
from typing import Any

from .creator_links import get_offline_creator_profile
from .ehentai import detect_uncensored_type
from .tag_i18n import translate_tags_dict
from .work_organizer import parse_size_to_bytes


class GalleryDatabase:
    def __init__(self, db_path: Path) -> None:
        self.db_path = db_path
        self.db_path.parent.mkdir(parents=True, exist_ok=True)
        self._init_schema()

    def _connect(self) -> sqlite3.Connection:
        conn = sqlite3.connect(self.db_path, timeout=15.0)
        conn.row_factory = sqlite3.Row
        return conn

    def _init_schema(self) -> None:
        with closing(self._connect()) as conn:
            conn.execute(
                """
                CREATE TABLE IF NOT EXISTS app_settings (
                    key TEXT PRIMARY KEY,
                    value TEXT NOT NULL
                )
                """
            )
            conn.execute(
                """
                CREATE TABLE IF NOT EXISTS authors (
                    id TEXT PRIMARY KEY,
                    ns TEXT NOT NULL,
                    name TEXT NOT NULL,
                    alias TEXT NOT NULL DEFAULT '',
                    cover_gid INTEGER NOT NULL DEFAULT 0,
                    cover_url TEXT NOT NULL DEFAULT '',
                    last_synced_at TEXT NOT NULL DEFAULT '',
                    ai_report_json TEXT NOT NULL DEFAULT '',
                    ai_dedup_json TEXT NOT NULL DEFAULT '',
                    custom_links_json TEXT NOT NULL DEFAULT '[]',
                    rating INTEGER NOT NULL DEFAULT 0,
                    created_at TEXT NOT NULL,
                    updated_at TEXT NOT NULL
                )
                """
            )
            author_cols = {
                row["name"]
                for row in conn.execute("PRAGMA table_info(authors)").fetchall()
            }
            if "ai_dedup_json" not in author_cols:
                conn.execute("ALTER TABLE authors ADD COLUMN ai_dedup_json TEXT NOT NULL DEFAULT ''")
            if "custom_links_json" not in author_cols:
                conn.execute("ALTER TABLE authors ADD COLUMN custom_links_json TEXT NOT NULL DEFAULT '[]'")
            if "rating" not in author_cols:
                conn.execute("ALTER TABLE authors ADD COLUMN rating INTEGER NOT NULL DEFAULT 0")
            conn.execute(
                """
                CREATE TABLE IF NOT EXISTS galleries (
                    gid INTEGER PRIMARY KEY,
                    token TEXT NOT NULL,
                    title TEXT NOT NULL,
                    title_jpn TEXT NOT NULL DEFAULT '',
                    category TEXT NOT NULL DEFAULT '',
                    creator TEXT NOT NULL DEFAULT '',
                    author_id TEXT NOT NULL DEFAULT '',
                    rating TEXT NOT NULL DEFAULT '',
                    filecount INTEGER NOT NULL DEFAULT 0,
                    posted INTEGER NOT NULL DEFAULT 0,
                    thumb_url TEXT NOT NULL DEFAULT '',
                    cover_dhash TEXT NOT NULL DEFAULT '',
                    page_hashes_json TEXT NOT NULL DEFAULT '',
                    source_url TEXT NOT NULL,
                    tags_json TEXT NOT NULL,
                    tags_search TEXT NOT NULL DEFAULT '',
                    is_chinese INTEGER NOT NULL DEFAULT 0,
                    is_uncensored INTEGER NOT NULL DEFAULT 0,
                    uncensored_type TEXT NOT NULL DEFAULT '',
                    custom_uncensored TEXT NOT NULL DEFAULT '',
                    custom_tags_json TEXT NOT NULL DEFAULT '[]',
                    torrent_hash TEXT NOT NULL DEFAULT '',
                    torrent_name TEXT NOT NULL DEFAULT '',
                    torrent_status TEXT NOT NULL DEFAULT '',
                    torrent_size TEXT NOT NULL DEFAULT '',
                    torrent_fsize INTEGER NOT NULL DEFAULT 0,
                    current_gid INTEGER NOT NULL DEFAULT 0,
                    cache_state TEXT NOT NULL DEFAULT 'uncached',
                    progress_115 INTEGER NOT NULL DEFAULT 0,
                    cloud115_file_id TEXT NOT NULL DEFAULT '',
                    local_path TEXT NOT NULL DEFAULT '',
                    metadata_dir TEXT NOT NULL DEFAULT '',
                    save_path TEXT NOT NULL DEFAULT '',
                    created_at TEXT NOT NULL,
                    updated_at TEXT NOT NULL
                )
                """
            )
            existing_cols = {
                row["name"]
                for row in conn.execute("PRAGMA table_info(galleries)").fetchall()
            }
            migrations = [
                ("author_id", "TEXT NOT NULL DEFAULT ''"),
                ("posted", "INTEGER NOT NULL DEFAULT 0"),
                ("thumb_url", "TEXT NOT NULL DEFAULT ''"),
                ("cover_dhash", "TEXT NOT NULL DEFAULT ''"),
                ("page_hashes_json", "TEXT NOT NULL DEFAULT ''"),
                ("is_chinese", "INTEGER NOT NULL DEFAULT 0"),
                ("is_uncensored", "INTEGER NOT NULL DEFAULT 0"),
                ("uncensored_type", "TEXT NOT NULL DEFAULT ''"),
                ("custom_uncensored", "TEXT NOT NULL DEFAULT ''"),
                ("custom_tags_json", "TEXT NOT NULL DEFAULT '[]'"),
                ("torrent_name", "TEXT NOT NULL DEFAULT ''"),
                ("torrent_fsize", "INTEGER NOT NULL DEFAULT 0"),
                ("current_gid", "INTEGER NOT NULL DEFAULT 0"),
                ("cache_state", "TEXT NOT NULL DEFAULT 'uncached'"),
                ("progress_115", "INTEGER NOT NULL DEFAULT 0"),
                ("cloud115_file_id", "TEXT NOT NULL DEFAULT ''"),
                ("local_path", "TEXT NOT NULL DEFAULT ''"),
            ]
            for col_name, col_def in migrations:
                if col_name not in existing_cols:
                    conn.execute(f"ALTER TABLE galleries ADD COLUMN {col_name} {col_def}")

            # Backfill uncensored detection and torrent_fsize for existing rows
            rows = conn.execute(
                "SELECT gid, title, title_jpn, tags_json, is_uncensored, uncensored_type, torrent_size, torrent_fsize FROM galleries"
            ).fetchall()
            for r in rows:
                try:
                    tdict = json.loads(r["tags_json"] or "{}")
                except Exception:
                    tdict = {}
                utype = detect_uncensored_type(tdict, r["title"] or "", r["title_jpn"] or "")
                is_unc = 1 if utype else 0
                fsize = int(r["torrent_fsize"] or 0) or parse_size_to_bytes(r["torrent_size"])
                if r["is_uncensored"] != is_unc or (r["uncensored_type"] or "") != utype or int(r["torrent_fsize"] or 0) != fsize:
                    conn.execute(
                        "UPDATE galleries SET is_uncensored = ?, uncensored_type = ?, torrent_fsize = ? WHERE gid = ?",
                        (is_unc, utype, fsize, r["gid"]),
                    )
            conn.commit()

    # ---------- App Settings ----------
    def get_all_settings(self) -> dict[str, str]:
        with closing(self._connect()) as conn:
            rows = conn.execute("SELECT key, value FROM app_settings").fetchall()
        return {r["key"]: r["value"] for r in rows}

    def set_settings(self, updates: dict[str, str]) -> None:
        with closing(self._connect()) as conn:
            for k, v in updates.items():
                conn.execute(
                    "INSERT INTO app_settings (key, value) VALUES (?, ?) "
                    "ON CONFLICT(key) DO UPDATE SET value=excluded.value",
                    (k, str(v)),
                )
            conn.commit()

    # ---------- Authors ----------
    def get_author(self, author_id: str) -> dict[str, Any] | None:
        with closing(self._connect()) as conn:
            row = conn.execute("SELECT * FROM authors WHERE id = ?", (author_id,)).fetchone()
        return self._author_to_dict(row) if row else None

    def upsert_author(
        self,
        *,
        ns: str,
        name: str,
        alias: str = "",
        cover_gid: int = 0,
        cover_url: str = "",
    ) -> dict[str, Any]:
        ns_clean = ns.strip().lower()
        name_clean = name.strip().lower()
        author_id = f"{ns_clean}:{name_clean}"
        now = datetime.now(timezone.utc).isoformat()
        with closing(self._connect()) as conn:
            existing = conn.execute("SELECT * FROM authors WHERE id = ?", (author_id,)).fetchone()
            if existing:
                new_alias = alias.strip() or existing["alias"]
                new_cover_gid = cover_gid or existing["cover_gid"]
                new_cover_url = cover_url or existing["cover_url"]
                conn.execute(
                    """
                    UPDATE authors
                    SET alias = ?, cover_gid = ?, cover_url = ?, updated_at = ?
                    WHERE id = ?
                    """,
                    (new_alias, new_cover_gid, new_cover_url, now, author_id),
                )
            else:
                conn.execute(
                    """
                    INSERT INTO authors (
                        id, ns, name, alias, cover_gid, cover_url, last_synced_at, ai_report_json, created_at, updated_at
                    ) VALUES (?, ?, ?, ?, ?, ?, '', '', ?, ?)
                    """,
                    (author_id, ns_clean, name_clean, alias.strip(), cover_gid, cover_url, now, now),
                )
            conn.commit()
        return self.get_author(author_id) or {"id": author_id, "ns": ns_clean, "name": name_clean}

    def update_author_sync(
        self,
        author_id: str,
        *,
        alias: str | None = None,
        cover_gid: int | None = None,
        cover_url: str | None = None,
        ai_report: dict[str, Any] | None = None,
        ai_dedup: dict[str, Any] | None = None,
        custom_links: list[dict[str, str]] | None = None,
        mark_synced: bool = False,
    ) -> None:
        now = datetime.now(timezone.utc).isoformat()
        with closing(self._connect()) as conn:
            existing = conn.execute("SELECT * FROM authors WHERE id = ?", (author_id,)).fetchone()
            if not existing:
                return
            conn.execute(
                """
                UPDATE authors
                SET alias = ?,
                    cover_gid = ?,
                    cover_url = ?,
                    last_synced_at = ?,
                    ai_report_json = ?,
                    ai_dedup_json = ?,
                    custom_links_json = ?,
                    updated_at = ?
                WHERE id = ?
                """,
                (
                    alias if alias is not None else existing["alias"],
                    cover_gid if cover_gid is not None else existing["cover_gid"],
                    cover_url if cover_url is not None else existing["cover_url"],
                    now if mark_synced else existing["last_synced_at"],
                    json.dumps(ai_report, ensure_ascii=False) if ai_report is not None else existing["ai_report_json"],
                    json.dumps(ai_dedup, ensure_ascii=False) if ai_dedup is not None else existing["ai_dedup_json"],
                    json.dumps(custom_links, ensure_ascii=False) if custom_links is not None else existing["custom_links_json"],
                    now,
                    author_id,
                ),
            )
            conn.commit()

    def delete_author(self, author_id: str) -> None:
        with closing(self._connect()) as conn:
            conn.execute("DELETE FROM authors WHERE id = ?", (author_id,))
            conn.commit()

    def update_author_rating(self, author_id: str, rating: int) -> dict[str, Any] | None:
        clamped = max(0, min(5, int(rating)))
        with closing(self._connect()) as conn:
            existing = conn.execute("SELECT id FROM authors WHERE id = ?", (author_id,)).fetchone()
            if not existing:
                return None
            # Deliberately preserve updated_at order or bump lightly? Keep rating sorted separately so star toggle doesn't jumble unrated ones.
            conn.execute(
                "UPDATE authors SET rating = ? WHERE id = ?",
                (clamped, author_id),
            )
            conn.commit()
        return self.get_author(author_id)

    def delete_gallery(self, gid: int) -> dict[str, Any] | None:
        existing = self.get_by_gid(gid)
        if not existing:
            return None
        with closing(self._connect()) as conn:
            conn.execute("DELETE FROM galleries WHERE gid = ?", (int(gid),))
            conn.commit()
        return existing

    def update_gallery_cover_dhash(self, gid: int, dhash: str) -> None:
        if not dhash:
            return
        with closing(self._connect()) as conn:
            conn.execute("UPDATE galleries SET cover_dhash = ? WHERE gid = ?", (dhash.strip().lower(), int(gid)))
            conn.commit()

    def update_gallery_visual_hashes(
        self,
        gid: int,
        *,
        cover_dhash: str | None = None,
        page_hashes: dict[str, Any] | None = None,
    ) -> None:
        sets: list[str] = []
        params: list[Any] = []
        if cover_dhash is not None:
            sets.append("cover_dhash = ?")
            params.append(cover_dhash.strip().lower())
        if page_hashes is not None:
            sets.append("page_hashes_json = ?")
            params.append(json.dumps(page_hashes, ensure_ascii=False) if page_hashes else "")
        if not sets:
            return
        params.append(int(gid))
        with closing(self._connect()) as conn:
            conn.execute(f"UPDATE galleries SET {', '.join(sets)} WHERE gid = ?", tuple(params))
            conn.commit()

    def list_authors_with_stats(self) -> list[dict[str, Any]]:
        with closing(self._connect()) as conn:
            authors = [self._author_to_dict(r) for r in conn.execute("SELECT * FROM authors ORDER BY rating DESC, updated_at DESC").fetchall()]
            all_gals = conn.execute(
                "SELECT gid, author_id, tags_json, is_chinese, cache_state, thumb_url, posted FROM galleries ORDER BY posted DESC"
            ).fetchall()

        for author in authors:
            aid = author["id"]
            ns, name = author["ns"], author["name"]
            cached_cnt = 0
            downloading_cnt = 0
            uncached_zh_cnt = 0
            uncached_all_cnt = 0
            fallback_gid = 0
            fallback_thumb = ""
            top_group_raw = ""

            for g in all_gals:
                tdict: dict[str, Any] = {}
                try:
                    tdict = json.loads(g["tags_json"] or "{}")
                except Exception:
                    tdict = {}
                matched = g["author_id"] == aid or (name in [v.lower() for v in (tdict.get(ns) or [])])
                if not matched:
                    continue

                if not top_group_raw and ns != "group":
                    grps = tdict.get("group") or []
                    if grps:
                        top_group_raw = str(grps[0]).strip().lower()

                if not fallback_gid:
                    fallback_gid = g["gid"]
                    fallback_thumb = g["thumb_url"] or ""

                st = g["cache_state"] or "uncached"
                if st == "cached":
                    cached_cnt += 1
                elif st in ("downloading_115", "ready_to_archive", "archiving"):
                    downloading_cnt += 1
                else:
                    uncached_all_cnt += 1
                    if g["is_chinese"]:
                        uncached_zh_cnt += 1

            if not author["cover_gid"] and fallback_gid:
                author["cover_gid"] = fallback_gid
            if not author["cover_url"] and fallback_thumb:
                author["cover_url"] = fallback_thumb

            prof = get_offline_creator_profile(ns, name)
            if not author["alias"] and prof["jp_name"]:
                author["alias"] = prof["jp_name"]
            grp_prof = get_offline_creator_profile("group", top_group_raw) if top_group_raw else {"jp_name": "", "links": []}
            author["primary_circle"] = (grp_prof["jp_name"] or top_group_raw) if top_group_raw else ""
            seen_u = {x.get("url") for x in (author.get("custom_links") or []) if isinstance(x, dict) and x.get("url")}
            seen_u.update(x["url"] for x in prof["links"])
            seen_u.update(x["url"] for x in grp_prof["links"])
            author["official_link_count"] = len(seen_u)

            author["stats"] = {
                "cached": cached_cnt,
                "downloading": downloading_cnt,
                "uncached_chinese": uncached_zh_cnt,
                "uncached_total": uncached_all_cnt,
            }
        return authors

    # ---------- Galleries ----------
    def get_by_gid(self, gid: int) -> dict[str, Any] | None:
        with closing(self._connect()) as conn:
            row = conn.execute("SELECT * FROM galleries WHERE gid = ?", (gid,)).fetchone()
        return self._row_to_dict(row) if row else None

    def upsert(self, record: dict[str, Any]) -> None:
        now = datetime.now(timezone.utc).isoformat()
        tags_dict = record["tags"]
        tags_zh = translate_tags_dict(tags_dict)
        utype = record.get("uncensored_type")
        if utype is None:
            utype = detect_uncensored_type(tags_dict, record.get("title", ""), record.get("title_jpn", ""))
        is_unc = 1 if (record.get("is_uncensored") or utype) else 0

        with closing(self._connect()) as conn:
            existing = conn.execute("SELECT * FROM galleries WHERE gid = ?", (record["gid"],)).fetchone()
            created_at = existing["created_at"] if existing else now

            custom_uncensored = record.get("custom_uncensored")
            if custom_uncensored is None:
                custom_uncensored = existing["custom_uncensored"] if existing else ""

            custom_tags: list[str]
            if "custom_tags" in record and record["custom_tags"] is not None:
                custom_tags = [str(x).strip() for x in record["custom_tags"] if str(x).strip()]
            elif existing:
                try:
                    custom_tags = json.loads(existing["custom_tags_json"] or "[]")
                except Exception:
                    custom_tags = []
            else:
                custom_tags = []

            flat_terms: list[str] = [
                record.get("title", ""),
                record.get("title_jpn", ""),
                record.get("category", ""),
                record.get("creator", ""),
                *custom_tags,
            ]
            if custom_uncensored == "ai_decensored":
                flat_terms.extend(["ai无修正", "ai去码", "自改无修正", "无修正"])
            elif custom_uncensored == "manual_uncensored":
                flat_terms.extend(["自改无修正", "手动无修正", "无修正"])
            for ns, values in tags_dict.items():
                for val in values:
                    flat_terms.append(f"{ns}:{val}")
                    flat_terms.append(val)
            for ns, values in tags_zh.items():
                for val in values:
                    flat_terms.append(val)
            tags_search = " ".join(flat_terms).lower()

            cache_state = record.get("cache_state")
            if not cache_state:
                cache_state = existing["cache_state"] if existing else "uncached"

            progress_115 = record.get("progress_115")
            if progress_115 is None:
                progress_115 = existing["progress_115"] if existing else 0

            cloud115_file_id = record.get("cloud115_file_id")
            if cloud115_file_id is None:
                cloud115_file_id = existing["cloud115_file_id"] if existing else ""

            local_path = record.get("local_path")
            if local_path is None:
                local_path = existing["local_path"] if existing else ""

            metadata_dir = record.get("metadata_dir")
            if not metadata_dir and existing:
                metadata_dir = existing["metadata_dir"]

            torrent_status = record.get("torrent_status")
            if torrent_status is None:
                torrent_status = existing["torrent_status"] if existing else ""

            author_id = record.get("author_id")
            if not author_id and existing:
                author_id = existing["author_id"]

            torrent_fsize = int(record.get("torrent_fsize") or 0) or parse_size_to_bytes(record.get("torrent_size"))
            current_gid = int(record.get("current_gid") or 0)

            cover_dhash = str(record.get("cover_dhash") or "").strip().lower()
            if not cover_dhash and existing:
                try:
                    cover_dhash = existing["cover_dhash"] or ""
                except Exception:
                    cover_dhash = ""

            conn.execute(
                """
                INSERT INTO galleries (
                    gid, token, title, title_jpn, category, creator, author_id,
                    rating, filecount, posted, thumb_url, cover_dhash, source_url,
                    tags_json, tags_search, is_chinese,
                    is_uncensored, uncensored_type, custom_uncensored, custom_tags_json,
                    torrent_hash, torrent_name, torrent_status, torrent_size, torrent_fsize, current_gid,
                    cache_state, progress_115, cloud115_file_id, local_path,
                    metadata_dir, save_path, created_at, updated_at
                ) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
                ON CONFLICT(gid) DO UPDATE SET
                    token=excluded.token,
                    title=excluded.title,
                    title_jpn=excluded.title_jpn,
                    category=excluded.category,
                    creator=excluded.creator,
                    author_id=CASE WHEN excluded.author_id != '' THEN excluded.author_id ELSE galleries.author_id END,
                    rating=excluded.rating,
                    filecount=excluded.filecount,
                    posted=CASE WHEN excluded.posted > 0 THEN excluded.posted ELSE galleries.posted END,
                    thumb_url=CASE WHEN excluded.thumb_url != '' THEN excluded.thumb_url ELSE galleries.thumb_url END,
                    cover_dhash=CASE WHEN excluded.cover_dhash != '' THEN excluded.cover_dhash ELSE galleries.cover_dhash END,
                    source_url=excluded.source_url,
                    tags_json=excluded.tags_json,
                    tags_search=excluded.tags_search,
                    is_chinese=excluded.is_chinese,
                    is_uncensored=excluded.is_uncensored,
                    uncensored_type=excluded.uncensored_type,
                    custom_uncensored=excluded.custom_uncensored,
                    custom_tags_json=excluded.custom_tags_json,
                    torrent_hash=CASE WHEN excluded.torrent_hash != '' THEN excluded.torrent_hash ELSE galleries.torrent_hash END,
                    torrent_name=CASE WHEN excluded.torrent_name != '' THEN excluded.torrent_name ELSE galleries.torrent_name END,
                    torrent_status=excluded.torrent_status,
                    torrent_size=CASE WHEN excluded.torrent_size != '' THEN excluded.torrent_size ELSE galleries.torrent_size END,
                    torrent_fsize=CASE WHEN excluded.torrent_fsize > 0 THEN excluded.torrent_fsize ELSE galleries.torrent_fsize END,
                    current_gid=CASE WHEN excluded.current_gid > 0 THEN excluded.current_gid ELSE galleries.current_gid END,
                    cache_state=excluded.cache_state,
                    progress_115=excluded.progress_115,
                    cloud115_file_id=excluded.cloud115_file_id,
                    local_path=excluded.local_path,
                    metadata_dir=CASE WHEN excluded.metadata_dir != '' THEN excluded.metadata_dir ELSE galleries.metadata_dir END,
                    save_path=CASE WHEN excluded.save_path != '' THEN excluded.save_path ELSE galleries.save_path END,
                    updated_at=excluded.updated_at
                """,
                (
                    int(record["gid"]),
                    record["token"],
                    record["title"],
                    record.get("title_jpn", ""),
                    record.get("category", ""),
                    record.get("creator", ""),
                    author_id or "",
                    str(record.get("rating", "")),
                    int(record.get("filecount", 0) or 0),
                    int(record.get("posted", 0) or 0),
                    record.get("thumb_url", ""),
                    cover_dhash,
                    record["source_url"],
                    json.dumps(tags_dict, ensure_ascii=False),
                    tags_search,
                    1 if record.get("is_chinese") else 0,
                    is_unc,
                    utype or "",
                    custom_uncensored or "",
                    json.dumps(custom_tags, ensure_ascii=False),
                    record.get("torrent_hash", ""),
                    record.get("torrent_name", ""),
                    torrent_status or "",
                    record.get("torrent_size", ""),
                    torrent_fsize,
                    current_gid,
                    cache_state,
                    int(progress_115 or 0),
                    cloud115_file_id or "",
                    local_path or "",
                    metadata_dir or "",
                    record.get("save_path", ""),
                    created_at,
                    now,
                ),
            )
            conn.commit()

    def update_gallery_custom_tags(
        self,
        gid: int,
        *,
        custom_uncensored: str | None = None,
        custom_tags: list[str] | None = None,
    ) -> dict[str, Any] | None:
        existing = self.get_by_gid(gid)
        if not existing:
            return None
        if custom_uncensored is not None:
            existing["custom_uncensored"] = custom_uncensored.strip()
        if custom_tags is not None:
            cleaned: list[str] = []
            for t in custom_tags:
                s = str(t).strip()
                if s and s not in cleaned:
                    cleaned.append(s)
            existing["custom_tags"] = cleaned
        self.upsert(existing)
        return self.get_by_gid(gid)

    def update_gallery_cache_state(
        self,
        gid: int,
        *,
        cache_state: str,
        progress_115: int | None = None,
        torrent_status: str | None = None,
        cloud115_file_id: str | None = None,
        local_path: str | None = None,
    ) -> None:
        now = datetime.now(timezone.utc).isoformat()
        with closing(self._connect()) as conn:
            row = conn.execute("SELECT * FROM galleries WHERE gid = ?", (gid,)).fetchone()
            if not row:
                return
            conn.execute(
                """
                UPDATE galleries
                SET cache_state = ?,
                    progress_115 = ?,
                    torrent_status = ?,
                    cloud115_file_id = ?,
                    local_path = ?,
                    updated_at = ?
                WHERE gid = ?
                """,
                (
                    cache_state,
                    progress_115 if progress_115 is not None else row["progress_115"],
                    torrent_status if torrent_status is not None else row["torrent_status"],
                    cloud115_file_id if cloud115_file_id is not None else row["cloud115_file_id"],
                    local_path if local_path is not None else row["local_path"],
                    now,
                    gid,
                ),
            )
            conn.commit()

    def list_by_author(self, author_id: str) -> list[dict[str, Any]]:
        if ":" not in author_id:
            return []
        ns, name = author_id.split(":", 1)
        name_low = name.lower()
        with closing(self._connect()) as conn:
            rows = conn.execute(
                "SELECT * FROM galleries ORDER BY posted DESC, updated_at DESC"
            ).fetchall()
        matched: list[dict[str, Any]] = []
        for r in rows:
            if r["author_id"] == author_id:
                matched.append(self._row_to_dict(r))
                continue
            try:
                tdict = json.loads(r["tags_json"] or "{}")
                if name_low in [v.lower() for v in (tdict.get(ns) or [])]:
                    matched.append(self._row_to_dict(r))
            except Exception:
                pass
        return matched

    def list_active_tasks(self) -> list[dict[str, Any]]:
        with closing(self._connect()) as conn:
            rows = conn.execute(
                "SELECT * FROM galleries WHERE cache_state IN ('downloading_115', 'ready_to_archive') ORDER BY updated_at DESC"
            ).fetchall()
        return [self._row_to_dict(r) for r in rows]

    def list_recent(self, query: str = "", limit: int = 100) -> list[dict[str, Any]]:
        q = query.strip().lower()
        with closing(self._connect()) as conn:
            if q:
                like = f"%{q}%"
                rows = conn.execute(
                    """
                    SELECT * FROM galleries
                    WHERE tags_search LIKE ? OR CAST(gid AS TEXT) LIKE ?
                    ORDER BY posted DESC, updated_at DESC
                    LIMIT ?
                    """,
                    (like, like, limit),
                ).fetchall()
            else:
                rows = conn.execute(
                    "SELECT * FROM galleries ORDER BY updated_at DESC LIMIT ?",
                    (limit,),
                ).fetchall()
        return [self._row_to_dict(r) for r in rows]

    @staticmethod
    def _author_to_dict(row: sqlite3.Row) -> dict[str, Any]:
        item = dict(row)
        raw_rep = item.pop("ai_report_json", "") or ""
        try:
            item["ai_report"] = json.loads(raw_rep) if raw_rep else None
        except Exception:
            item["ai_report"] = None
        raw_dedup = item.pop("ai_dedup_json", "") or ""
        try:
            item["ai_dedup"] = json.loads(raw_dedup) if raw_dedup else None
        except Exception:
            item["ai_dedup"] = None
        raw_clinks = item.pop("custom_links_json", "[]") or "[]"
        try:
            item["custom_links"] = json.loads(raw_clinks) if raw_clinks else []
        except Exception:
            item["custom_links"] = []
        return item

    @staticmethod
    def _row_to_dict(row: sqlite3.Row) -> dict[str, Any]:
        item = dict(row)
        item["tags"] = json.loads(item.pop("tags_json", "{}"))
        item["tags_zh"] = translate_tags_dict(item["tags"])
        item["is_chinese"] = bool(item.get("is_chinese"))
        raw_unc = bool(item.get("is_uncensored"))
        item["is_uncensored"] = raw_unc
        raw_ph = item.pop("page_hashes_json", "") or ""
        try:
            item["page_hashes"] = json.loads(raw_ph) if raw_ph else {}
        except Exception:
            item["page_hashes"] = {}
        custom_unc = item.get("custom_uncensored") or ""
        try:
            item["custom_tags"] = json.loads(item.pop("custom_tags_json", "[]") or "[]")
        except Exception:
            item["custom_tags"] = []
        if custom_unc in ("ai_decensored", "manual_uncensored"):
            item["effective_uncensored"] = True
        elif custom_unc == "force_censored":
            item["effective_uncensored"] = False
        else:
            item["effective_uncensored"] = raw_unc
        item.pop("tags_search", None)
        return item
