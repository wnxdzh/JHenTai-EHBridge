"""
Creator & Circle/Team official links, bios, and legitimate store discovery.

Combines:
1. Offline EhTagTranslation creator database (25,800+ artists/groups/cosplayers & 5,100+ direct links)
2. User-saved / auto-discovered custom official links (Pixiv, X, FANBOX, Fantia, DLsite, FANZA, etc.)
3. Automatic Artist <-> Group/Circle relationship extraction from the author's galleries
4. Direct legitimate storefront search & DLsite maker auto-probe URLs
"""
from __future__ import annotations

import json
import re
from collections import Counter
from pathlib import Path
from typing import Any
from urllib.parse import quote, urlparse

import httpx

_PROFILES_PATH = Path(__file__).resolve().parent / "creator_profiles.json"

PLATFORM_META: dict[str, dict[str, str]] = {
    "DLsite": {"icon": "🛒", "cls": "plat-store"},
    "FANZA": {"icon": "🛒", "cls": "plat-store"},
    "Melonbooks": {"icon": "📗", "cls": "plat-store"},
    "虎之穴": {"icon": "📙", "cls": "plat-store"},
    "BOOTH": {"icon": "🛍️", "cls": "plat-store"},
    "Gumroad": {"icon": "🛍️", "cls": "plat-store"},
    "FANBOX": {"icon": "🎁", "cls": "plat-support"},
    "Fantia": {"icon": "💎", "cls": "plat-support"},
    "Ci-en": {"icon": "💌", "cls": "plat-support"},
    "Patreon": {"icon": "🧡", "cls": "plat-support"},
    "Skeb": {"icon": "✒️", "cls": "plat-support"},
    "Pixiv": {"icon": "🎨", "cls": "plat-social"},
    "X": {"icon": "🐦", "cls": "plat-social"},
}

DOMAIN_RULES: tuple[tuple[str, str], ...] = (
    ("ci-en.", "Ci-en"),
    ("dlsite.com", "DLsite"),
    ("dmm.co.jp", "FANZA"),
    ("melonbooks.co.jp", "Melonbooks"),
    ("toranoana.jp", "虎之穴"),
    ("booth.pm", "BOOTH"),
    ("fanbox.cc", "FANBOX"),
    ("fantia.jp", "Fantia"),
    ("pixiv.net", "Pixiv"),
    ("x.com", "X"),
    ("twitter.com", "X"),
    ("skeb.jp", "Skeb"),
    ("patreon.com", "Patreon"),
    ("gumroad.com", "Gumroad"),
    ("nijie.info", "Nijie"),
    ("bsky.app", "Bluesky"),
    ("misskey.", "Misskey"),
    ("pawoo.net", "Pawoo"),
    ("baraag.net", "Baraag"),
    ("weibo.com", "微博"),
    ("bilibili.com", "Bilibili"),
    ("youtube.com", "YouTube"),
    ("lit.link", "Lit.Link"),
    ("linktr.ee", "Linktree"),
)

# Curated overrides for newer creators not yet updated in EhTagTranslation's links column
BUILTIN_SEED_LINKS: dict[str, list[tuple[str, str]]] = {
    "artist:sinokuma suketarou": [
        ("DLsite", "https://www.dlsite.com/maniax/circle/profile/=/maker_id/RG01018452.html"),
        ("X", "https://x.com/ONMO37"),
        ("X (@ONMO37pon)", "https://x.com/ONMO37pon"),
    ],
    "group:sinokuma syoutengai": [
        ("DLsite", "https://www.dlsite.com/maniax/circle/profile/=/maker_id/RG01018452.html"),
        ("X", "https://x.com/ONMO37"),
    ],
}


def _load_profiles() -> dict[str, dict[str, dict[str, Any]]]:
    if not _PROFILES_PATH.is_file():
        return {}
    try:
        data = json.loads(_PROFILES_PATH.read_text(encoding="utf-8"))
        return data if isinstance(data, dict) else {}
    except Exception:
        return {}


CREATOR_PROFILES: dict[str, dict[str, dict[str, Any]]] = _load_profiles()


def classify_link(url: str, label: str = "") -> dict[str, str]:
    clean_url = (url or "").strip()
    host = (urlparse(clean_url).hostname or "").lower()
    detected = ""
    for needle, plat in DOMAIN_RULES:
        if needle in host:
            detected = plat
            break
    final_label = label.strip() or detected or "官方主页"
    meta = PLATFORM_META.get(detected or final_label, {"icon": "🌐", "cls": "plat-social"})
    return {
        "label": final_label,
        "platform": detected or final_label,
        "url": clean_url,
        "icon": meta["icon"],
        "cls": meta["cls"],
    }


def get_offline_creator_profile(ns: str, name: str) -> dict[str, Any]:
    ns_key = (ns or "").strip().lower()
    name_key = (name or "").strip().lower()
    raw = (CREATOR_PROFILES.get(ns_key) or {}).get(name_key) or {}
    links: list[dict[str, str]] = []
    seen: set[str] = set()

    for plat, url in BUILTIN_SEED_LINKS.get(f"{ns_key}:{name_key}", []):
        if url not in seen:
            seen.add(url)
            links.append({**classify_link(url, plat), "source": "verified"})

    for pair in raw.get("l") or []:
        if isinstance(pair, list) and len(pair) == 2:
            lbl, url = str(pair[0]), str(pair[1])
            if url not in seen:
                seen.add(url)
                links.append({**classify_link(url, lbl), "source": "ehtag"})

    return {
        "jp_name": str(raw.get("n") or ""),
        "intro": str(raw.get("i") or ""),
        "links": links,
    }


def build_store_search_links(query_name: str) -> list[dict[str, str]]:
    q = quote((query_name or "").strip())
    if not q:
        return []
    return [
        {
            "label": "DLsite 同人",
            "icon": "🛒",
            "url": f"https://www.dlsite.com/maniax/fsr/=/keyword/{q}/",
        },
        {
            "label": "FANZA (DMM)",
            "icon": "🛒",
            "url": f"https://www.dmm.co.jp/dc/doujin/-/list/narrow/=/word={q}/",
        },
        {
            "label": "Melonbooks",
            "icon": "📗",
            "url": f"https://www.melonbooks.co.jp/search/search.php?mode=search&text_type=all&name={q}",
        },
        {
            "label": "BOOTH",
            "icon": "🛍️",
            "url": f"https://booth.pm/ja/search/{q}",
        },
        {
            "label": "Fantia",
            "icon": "💎",
            "url": f"https://fantia.jp/fanclubs?keyword={q}",
        },
        {
            "label": "Pixiv",
            "icon": "🎨",
            "url": f"https://www.pixiv.net/search/users?nick={q}&s_mode=s_usr",
        },
    ]


def extract_related_creators(
    *,
    author_ns: str,
    author_name: str,
    galleries: list[dict[str, Any]],
    favorited_author_ids: set[str],
) -> list[dict[str, Any]]:
    """
    For an artist, extract affiliated circles/teams (group);
    for a group/circle, extract affiliated artists (artist).
    """
    target_ns = "group" if author_ns in ("artist", "cosplayer") else "artist"
    counts: Counter[str] = Counter()
    jp_aliases: dict[str, str] = {}

    bracket_re = re.compile(r"^\s*\[([^\]]+)\]")
    paren_re = re.compile(r"^([^\(（]+)[\(（]([^\)）]+)[\)）]$")

    for g in galleries:
        tdict = g.get("tags") or {}
        vals = [v.strip().lower() for v in (tdict.get(target_ns) or []) if v.strip()]
        for val in vals:
            counts[val] += 1
            if val not in jp_aliases and g.get("title_jpn"):
                m = bracket_re.search(g["title_jpn"])
                if m:
                    inside = m.group(1).strip()
                    pm = paren_re.search(inside)
                    if pm:
                        jp_aliases[val] = pm.group(1).strip() if target_ns == "group" else pm.group(2).strip()
                    elif target_ns == "group" and len(vals) == 1:
                        jp_aliases[val] = inside

    related: list[dict[str, Any]] = []
    for rel_name, cnt in counts.most_common(8):
        if rel_name == author_name:
            continue
        prof = get_offline_creator_profile(target_ns, rel_name)
        alias = prof["jp_name"] or jp_aliases.get(rel_name) or ""
        rel_id = f"{target_ns}:{rel_name}"
        related.append(
            {
                "id": rel_id,
                "ns": target_ns,
                "role_label": "所属/合作社团" if target_ns == "group" else "社团成员/合作画师",
                "name": rel_name,
                "alias": alias,
                "work_count": cnt,
                "is_favorited": rel_id in favorited_author_ids,
                "links": prof["links"],
                "store_searches": build_store_search_links(alias or rel_name)[:3],
            }
        )
    return related


def enrich_author_official_info(
    *,
    author: dict[str, Any],
    galleries: list[dict[str, Any]],
    favorited_author_ids: set[str],
) -> dict[str, Any]:
    ns = author["ns"]
    name = author["name"]
    prof = get_offline_creator_profile(ns, name)
    related = extract_related_creators(
        author_ns=ns,
        author_name=name,
        galleries=galleries,
        favorited_author_ids=favorited_author_ids,
    )

    # Merge custom links (user-saved / probed) + author offline links + primary circle offline links
    merged_links: list[dict[str, str]] = []
    seen_urls: set[str] = set()

    for cl in author.get("custom_links") or []:
        if isinstance(cl, dict) and cl.get("url"):
            u = str(cl["url"]).strip()
            if u and u not in seen_urls:
                seen_urls.add(u)
                merged_links.append({**classify_link(u, str(cl.get("label") or "")), "source": "custom"})

    for lk in prof["links"]:
        if lk["url"] not in seen_urls:
            seen_urls.add(lk["url"])
            merged_links.append(lk)

    for rel in related[:2]:
        for lk in rel["links"]:
            if lk["url"] not in seen_urls:
                seen_urls.add(lk["url"])
                merged_links.append({**lk, "label": f"{lk['label']} ({rel['alias'] or rel['name']})"})

    primary_circle_name = ""
    if ns != "group" and related:
        primary_circle_name = related[0]["alias"] or related[0]["name"]

    search_keyword = primary_circle_name or author.get("alias") or prof["jp_name"] or name
    store_searches = build_store_search_links(search_keyword)

    return {
        "intro": prof["intro"],
        "dict_jp_name": prof["jp_name"],
        "primary_circle": primary_circle_name,
        "official_links": merged_links,
        "related_creators": related,
        "store_search_keyword": search_keyword,
        "store_searches": store_searches,
    }


async def probe_dlsite_official_links(
    *,
    keywords: list[str],
    proxy_url: str | None = None,
) -> list[dict[str, str]]:
    """
    Probe DLsite search across candidate Japanese keywords (circle alias, author alias,
    or canonical work titles) to auto-discover exact RG maker profile URLs.
    """
    discovered: list[dict[str, str]] = []
    seen_makers: set[str] = set()
    clean_kws = [k.strip() for k in keywords if k and len(k.strip()) >= 2][:4]

    for use_proxy in (None, proxy_url):
        if discovered:
            break
        try:
            async with httpx.AsyncClient(
                proxy=use_proxy,
                trust_env=False,
                timeout=10.0,
                follow_redirects=True,
                headers={"User-Agent": "Mozilla/5.0"},
                cookies={"adultchecked": "1"},
            ) as client:
                for kw in clean_kws:
                    url = f"https://www.dlsite.com/maniax/fsr/=/keyword/{quote(kw)}/"
                    resp = await client.get(url)
                    if resp.status_code != 200:
                        continue
                    for rg_id in re.findall(r"maker_id/(RG\d+)\.html", resp.text):
                        if rg_id not in seen_makers:
                            seen_makers.add(rg_id)
                            maker_url = f"https://www.dlsite.com/maniax/circle/profile/=/maker_id/{rg_id}.html"
                            discovered.append(classify_link(maker_url, f"DLsite ({rg_id})"))
                    if discovered:
                        break
        except Exception:
            continue
    return discovered
