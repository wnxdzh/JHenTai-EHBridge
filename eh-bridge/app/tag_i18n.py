from __future__ import annotations

import json
from pathlib import Path

_TAG_ZH_PATH = Path(__file__).resolve().parent / "tag_zh.json"
_SKIP_NAMESPACES = frozenset({"artist", "cosplayer", "group"})


def _load_tag_map() -> dict[str, dict[str, str]]:
    if not _TAG_ZH_PATH.is_file():
        return {}
    try:
        data = json.loads(_TAG_ZH_PATH.read_text(encoding="utf-8"))
        return data if isinstance(data, dict) else {}
    except Exception:
        return {}


TAG_ZH_MAP: dict[str, dict[str, str]] = _load_tag_map()


def translate_tag(ns: str, raw_val: str) -> str:
    ns_key = (ns or "").strip().lower()
    val = (raw_val or "").strip()
    if not val or ns_key in _SKIP_NAMESPACES:
        return val
    if ns_key == "misc" and ":" in val:
        sub_ns, sub_val = val.split(":", 1)
        sub_ns_key = sub_ns.strip().lower()
        sub_val_clean = sub_val.strip()
        if sub_ns_key in _SKIP_NAMESPACES:
            return sub_val_clean
        zh = TAG_ZH_MAP.get(sub_ns_key, {}).get(sub_val_clean)
        return zh or val
    return TAG_ZH_MAP.get(ns_key, {}).get(val) or val


def translate_tags_dict(tags_dict: dict[str, list[str]]) -> dict[str, list[str]]:
    return {
        ns: [translate_tag(ns, val) for val in values]
        for ns, values in (tags_dict or {}).items()
    }
