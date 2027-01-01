from __future__ import annotations

import json
import xml.etree.ElementTree as ET
from datetime import datetime, timezone
from pathlib import Path
from typing import Any

from .ehentai import sanitize_filename


def _build_comic_info_xml(
    *,
    title: str,
    series: str,
    category: str,
    rating: str,
    filecount: int,
    posted_ts: int,
    source_url: str,
    tags_dict: dict[str, list[str]],
) -> str:
    root = ET.Element("ComicInfo")

    def add_el(tag: str, text: str | None) -> None:
        if text:
            el = ET.SubElement(root, tag)
            el.text = text

    writers = tags_dict.get("cosplayer") or tags_dict.get("artist") or tags_dict.get("group") or []
    pencillers = tags_dict.get("artist") or tags_dict.get("cosplayer") or []
    characters = tags_dict.get("character") or []
    languages = tags_dict.get("language") or []

    all_tags: list[str] = []
    for ns, values in tags_dict.items():
        for val in values:
            all_tags.append(f"{ns}:{val}" if ns != "misc" else val)

    add_el("Title", title)
    add_el("Series", series or title)
    add_el("Genre", category)
    add_el("Writer", ", ".join(writers))
    add_el("Penciller", ", ".join(pencillers))
    add_el("Characters", ", ".join(characters))
    add_el("Tags", ", ".join(all_tags))
    add_el("LanguageISO", ", ".join(languages))
    add_el("Web", source_url)
    if filecount > 0:
        add_el("PageCount", str(filecount))
    if rating:
        add_el("CommunityRating", str(rating))
    if posted_ts > 0:
        dt = datetime.fromtimestamp(posted_ts, tz=timezone.utc)
        add_el("Year", str(dt.year))
        add_el("Month", str(dt.month))
        add_el("Day", str(dt.day))

    ET.indent(root, space="  ")
    return '<?xml version="1.0" encoding="utf-8"?>\n' + ET.tostring(root, encoding="unicode")


def save_gallery_metadata(
    *,
    metadata_root: Path,
    gid: int,
    title: str,
    title_jpn: str,
    category: str,
    rating: str,
    filecount: int,
    posted_ts: int,
    source_url: str,
    tags_dict: dict[str, list[str]],
    raw_gdata: dict[str, Any],
    selected_torrent: dict[str, Any] | None,
    cover_bytes: bytes | None,
) -> Path:
    safe_title = sanitize_filename(title_jpn or title, fallback=str(gid), max_len=60)
    target_dir = metadata_root / f"{gid}_{safe_title}"
    target_dir.mkdir(parents=True, exist_ok=True)

    payload = {
        "gid": gid,
        "token": raw_gdata.get("token"),
        "title": title,
        "title_jpn": title_jpn,
        "category": category,
        "rating": rating,
        "filecount": filecount,
        "uploader": raw_gdata.get("uploader"),
        "posted": posted_ts,
        "thumb": raw_gdata.get("thumb"),
        "source_url": source_url,
        "tags": tags_dict,
        "selected_torrent": selected_torrent,
    }
    (target_dir / "metadata.json").write_text(
        json.dumps(payload, ensure_ascii=False, indent=2),
        encoding="utf-8",
    )

    xml_text = _build_comic_info_xml(
        title=title_jpn or title,
        series=title,
        category=category,
        rating=rating,
        filecount=filecount,
        posted_ts=posted_ts,
        source_url=source_url,
        tags_dict=tags_dict,
    )
    (target_dir / "ComicInfo.xml").write_text(xml_text, encoding="utf-8")

    if cover_bytes:
        (target_dir / "cover.jpg").write_bytes(cover_bytes)

    return target_dir
