from __future__ import annotations

import re
import ssl
from typing import Any
from urllib.parse import quote, urlparse

import httpx

GALLERY_URL_RE = re.compile(
    r"https?://(?:e-hentai|exhentai)\.org/g/(\d+)/([0-9a-fA-F]+)",
    re.IGNORECASE,
)

ZH_TITLE_HINT_RE = re.compile(
    r"中国翻訳|中国語|中文|汉化|漢化|chinese",
    re.IGNORECASE,
)

UNCENSORED_TITLE_RE = re.compile(
    r"無修正|无修正|无码|無碼|uncensored",
    re.IGNORECASE,
)

DECENSORED_TITLE_RE = re.compile(
    r"去码|去碼|decensored",
    re.IGNORECASE,
)

JP_BRACKET_CREATOR_RE = re.compile(r"^\s*\[([^\]]+)\]")

TAG_NAMESPACES = (
    "cosplayer",
    "character",
    "artist",
    "parody",
    "group",
    "language",
    "female",
    "male",
    "misc",
)

EH_API_URL = "https://api.e-hentai.org/api.php"

FRONTING_HOST_IPS: dict[str, tuple[str, ...]] = {
    "api.e-hentai.org": (
        "37.48.92.161",
        "212.7.202.51",
        "5.79.104.110",
        "37.48.81.204",
        "212.7.200.104",
    ),
    "ehgt.org": ("62.112.8.152",),
    "e-hentai.org": ("172.66.132.196", "172.66.140.62"),
}


class EhentaiError(RuntimeError):
    pass


def _no_sni_ssl_context() -> ssl.SSLContext:
    ctx = ssl.SSLContext(ssl.PROTOCOL_TLS_CLIENT)
    ctx.check_hostname = False
    ctx.verify_mode = ssl.CERT_NONE
    return ctx


async def _request_with_fronting(
    method: str,
    url: str,
    *,
    json_body: dict[str, Any] | None = None,
    extra_headers: dict[str, str] | None = None,
    proxy_url: str | None = None,
    domain_fronting: bool = True,
    timeout: float = 18.0,
) -> httpx.Response:
    parsed = urlparse(url)
    host = (parsed.hostname or "").lower()
    ips = FRONTING_HOST_IPS.get(host, ()) if domain_fronting else ()
    base_headers = {"User-Agent": "Mozilla/5.0", **(extra_headers or {})}

    if ips:
        path_with_qs = parsed.path or "/"
        if parsed.query:
            path_with_qs = f"{path_with_qs}?{parsed.query}"
        ctx = _no_sni_ssl_context()
        for ip in ips:
            try:
                async with httpx.AsyncClient(verify=ctx, timeout=min(timeout, 10.0), follow_redirects=False) as client:
                    resp = await client.request(
                        method,
                        f"https://{ip}{path_with_qs}",
                        headers={**base_headers, "Host": host},
                        json=json_body,
                    )
                    if resp.status_code < 500:
                        return resp
            except Exception:
                continue

    async with httpx.AsyncClient(proxy=proxy_url, timeout=timeout, follow_redirects=True) as client:
        return await client.request(method, url, headers=base_headers, json=json_body)


def has_valid_ex_cookie(eh_cookie: str) -> bool:
    raw = (eh_cookie or "").strip()
    if not raw:
        return False
    m_id = re.search(r"ipb_member_id=([^;\s]+)", raw)
    m_hash = re.search(r"ipb_pass_hash=([^;\s]+)", raw)
    if not m_id or not m_hash:
        return False
    if m_id.group(1) in ("0", "") or m_hash.group(1) in ("0", ""):
        return False
    m_ign = re.search(r"igneous=([^;\s]+)", raw)
    if m_ign and m_ign.group(1).lower() in ("mystery", ""):
        return False
    return True


def _build_eh_cookie_header(eh_cookie: str) -> str:
    cleaned = (eh_cookie or "").strip().strip(";")
    if not cleaned:
        return "nw=1"
    if "nw=" in cleaned:
        return cleaned
    return f"nw=1; {cleaned}"
def extract_gallery_id_token(text: str) -> tuple[int, str]:
    match = GALLERY_URL_RE.search(text or "")
    if not match:
        raise EhentaiError("未检测到有效的 E-Hentai / ExHentai 画廊链接")
    return int(match.group(1)), match.group(2).lower()


def parse_tags(raw_tags: list[str] | None) -> dict[str, list[str]]:
    grouped: dict[str, list[str]] = {ns: [] for ns in TAG_NAMESPACES}
    for tag in raw_tags or []:
        if ":" in tag:
            ns, val = tag.split(":", 1)
            ns_key = ns.strip().lower()
            val_clean = val.strip()
            if ns_key in grouped and val_clean:
                grouped[ns_key].append(val_clean)
            elif val_clean:
                grouped["misc"].append(f"{ns_key}:{val_clean}")
        else:
            cleaned = tag.strip()
            if cleaned:
                grouped["misc"].append(cleaned)
    return grouped


def is_chinese_gallery(tags_dict: dict[str, list[str]], title: str = "", title_jpn: str = "") -> bool:
    langs = [v.lower() for v in (tags_dict.get("language") or [])]
    if "chinese" in langs:
        return True
    return bool(ZH_TITLE_HINT_RE.search(f"{title} {title_jpn}"))


def detect_uncensored_type(tags_dict: dict[str, list[str]], title: str = "", title_jpn: str = "") -> str:
    misc_low = [v.lower() for v in (tags_dict.get("misc") or [])]
    combined = f"{title} {title_jpn}"
    if any(v in ("other:uncensored", "uncensored") for v in misc_low) or UNCENSORED_TITLE_RE.search(combined):
        return "uncensored"
    if any(v in ("other:decensored", "decensored") for v in misc_low) or DECENSORED_TITLE_RE.search(combined):
        return "decensored"
    return ""


def extract_jp_creator_alias(title_jpn: str, ns: str = "artist") -> str:
    m = JP_BRACKET_CREATOR_RE.search(title_jpn or "")
    if not m:
        return ""
    inside = m.group(1).strip()
    paren = re.search(r"^([^\(（]+)[\(（]([^\)）]+)[\)）]$", inside)
    if paren:
        grp_name = paren.group(1).strip()
        art_name = paren.group(2).strip()
        return grp_name if ns == "group" else art_name
    return inside


def sanitize_filename(name: str, fallback: str = "untitled", max_len: int = 80) -> str:
    cleaned = re.sub(r'[\\/:*?"<>|\x00-\x1f]+', "_", (name or "").strip())
    cleaned = re.sub(r"\s+", " ", cleaned).strip(" .")
    if not cleaned:
        return fallback
    return cleaned[:max_len].rstrip(" .") or fallback


def pick_primary_creator(tags_dict: dict[str, list[str]]) -> str:
    for key in ("cosplayer", "artist", "group"):
        items = tags_dict.get(key) or []
        if items:
            return items[0]
    return "未分类"


def extract_candidate_authors(tags_dict: dict[str, list[str]], title_jpn: str = "") -> list[dict[str, str]]:
    candidates: list[dict[str, str]] = []
    for ns in ("artist", "cosplayer", "group"):
        for val in tags_dict.get(ns) or []:
            alias = extract_jp_creator_alias(title_jpn, ns=ns)
            candidates.append(
                {
                    "id": f"{ns}:{val.lower()}",
                    "ns": ns,
                    "name": val.lower(),
                    "alias": alias,
                }
            )
    return candidates


def build_category_subdir(category: str, tags_dict: dict[str, list[str]]) -> tuple[str, str]:
    cat_clean = sanitize_filename(category or "Misc", fallback="Misc", max_len=40)
    creator_raw = pick_primary_creator(tags_dict)
    creator_clean = sanitize_filename(creator_raw, fallback="未分类", max_len=60)
    return f"{cat_clean}/{creator_clean}", creator_raw


def format_bytes(size_bytes: int | str | None) -> str:
    try:
        size = int(size_bytes or 0)
    except (TypeError, ValueError):
        return "未知大小"
    if size <= 0:
        return "未知大小"
    units = ("B", "KB", "MB", "GB", "TB")
    val = float(size)
    for unit in units:
        if val < 1024.0 or unit == units[-1]:
            return f"{val:.1f} {unit}" if unit != "B" else f"{int(val)} B"
        val /= 1024.0
    return f"{size} B"


async def fetch_galleries_batch(
    gid_tokens: list[tuple[int, str]],
    *,
    eh_cookie: str = "",
    proxy_url: str | None = None,
    domain_fronting: bool = True,
) -> list[dict[str, Any]]:
    results: list[dict[str, Any]] = []
    extra_hdrs = {"Cookie": _build_eh_cookie_header(eh_cookie)} if eh_cookie else None
    for idx in range(0, len(gid_tokens), 25):
        chunk = gid_tokens[idx : idx + 25]
        payload = {
            "method": "gdata",
            "gidlist": [[int(g), str(t)] for g, t in chunk],
            "namespace": 1,
        }
        try:
            resp = await _request_with_fronting(
                "POST",
                EH_API_URL,
                json_body=payload,
                extra_headers=extra_hdrs,
                proxy_url=proxy_url,
                domain_fronting=domain_fronting,
                timeout=22.0,
            )
            resp.raise_for_status()
            data = resp.json()
        except Exception as exc:
            raise EhentaiError(f"请求 E 站 API 失败: {exc}") from exc

        gmetadata = data.get("gmetadata")
        if not isinstance(gmetadata, list):
            raise EhentaiError(f"E 站 API 返回异常: {data}")
        for item in gmetadata:
            if isinstance(item, dict) and not item.get("error") and not item.get("expunged"):
                results.append(item)
    return results


async def fetch_gallery_metadata(
    gid: int,
    token: str,
    proxy_url: str | None = None,
    domain_fronting: bool = True,
    eh_cookie: str = "",
) -> dict[str, Any]:
    payload = {
        "method": "gdata",
        "gidlist": [[gid, token]],
        "namespace": 1,
    }
    extra_hdrs = {"Cookie": _build_eh_cookie_header(eh_cookie)} if eh_cookie else None
    try:
        resp = await _request_with_fronting(
            "POST",
            EH_API_URL,
            json_body=payload,
            extra_headers=extra_hdrs,
            proxy_url=proxy_url,
            domain_fronting=domain_fronting,
            timeout=20.0,
        )
        resp.raise_for_status()
        data = resp.json()
    except Exception as exc:
        raise EhentaiError(f"请求 E 站 API 失败: {exc}") from exc

    gmetadata = data.get("gmetadata")
    if not isinstance(gmetadata, list) or not gmetadata:
        raise EhentaiError(f"E 站 API 返回异常: {data}")

    item = gmetadata[0]
    if item.get("error"):
        raise EhentaiError(f"画廊获取失败: {item['error']}")
    if item.get("expunged"):
        raise EhentaiError("该画廊已被删除 (expunged)")
    return item


async def _scrape_search_site(
    base_origin: str,
    encoded_q: str,
    *,
    max_pages: int,
    known_gids: set[int] | None,
    incremental: bool,
    cookie_hdr: str,
    proxy_url: str | None,
    domain_fronting: bool,
) -> dict[int, str]:
    collected: dict[int, str] = {}
    next_cursor: str | None = None

    for _ in range(max_pages):
        url = f"{base_origin}/?f_search={encoded_q}"
        if next_cursor:
            url += f"&next={next_cursor}"
        resp = await _request_with_fronting(
            "GET",
            url,
            extra_headers={"Cookie": cookie_hdr},
            proxy_url=proxy_url,
            domain_fronting=domain_fronting,
            timeout=20.0,
        )
        if resp.status_code != 200:
            break
        ctype = (resp.headers.get("content-type") or "").lower()
        if "image/" in ctype:
            # Sad panda or image block
            break
        html = resp.text
        pairs = GALLERY_URL_RE.findall(html)
        if not pairs:
            break
        added_this_page = 0
        new_unknown_this_page = 0
        for g_str, tok in pairs:
            gid = int(g_str)
            if gid not in collected:
                collected[gid] = tok.lower()
                added_this_page += 1
                if not known_gids or gid not in known_gids:
                    new_unknown_this_page += 1
        if added_this_page == 0:
            break
        if incremental and known_gids and new_unknown_this_page == 0:
            break
        next_match = re.search(r'id="unext"[^>]*href="[^"]*?[?&]next=(\d+)', html)
        if not next_match:
            break
        next_cursor = next_match.group(1)

    return collected


async def search_author_gid_tokens(
    ns: str,
    name: str,
    *,
    max_pages: int = 5,
    known_gids: set[int] | None = None,
    incremental: bool = False,
    eh_cookie: str = "",
    proxy_url: str | None = None,
    domain_fronting: bool = True,
) -> list[tuple[int, str]]:
    query = f'{ns}:"{name}$"'
    encoded_q = quote(query, safe="")
    cookie_hdr = _build_eh_cookie_header(eh_cookie)

    use_ex = has_valid_ex_cookie(eh_cookie) and "igneous=" in eh_cookie
    collected: dict[int, str] = {}

    if use_ex:
        try:
            ex_results = await _scrape_search_site(
                "https://exhentai.org",
                encoded_q,
                max_pages=max_pages,
                known_gids=known_gids,
                incremental=incremental,
                cookie_hdr=cookie_hdr,
                proxy_url=proxy_url,
                domain_fronting=False,
            )
            collected.update(ex_results)
        except Exception:
            collected = {}

    # Always run E-Hentai fallback/merge if ExHentai returned empty or is not enabled
    if not collected:
        eh_results = await _scrape_search_site(
            "https://e-hentai.org",
            encoded_q,
            max_pages=max_pages,
            known_gids=known_gids,
            incremental=incremental,
            cookie_hdr=cookie_hdr,
            proxy_url=proxy_url,
            domain_fronting=domain_fronting,
        )
        collected.update(eh_results)

    return list(collected.items())


def select_latest_torrent(torrents: list[dict[str, Any]] | None) -> dict[str, Any] | None:
    valid = [t for t in (torrents or []) if isinstance(t, dict) and t.get("hash")]
    if not valid:
        return None
    return max(valid, key=lambda t: int(t.get("added") or 0))


async def download_torrent_bytes(
    gid: int,
    torrent_hash: str,
    proxy_url: str | None = None,
    domain_fronting: bool = True,
) -> bytes | None:
    url = f"https://ehtracker.org/get/{gid}/{torrent_hash}.torrent"
    try:
        resp = await _request_with_fronting(
            "GET",
            url,
            proxy_url=proxy_url,
            domain_fronting=domain_fronting,
            timeout=20.0,
        )
        if resp.status_code == 200 and resp.content.startswith(b"d"):
            return resp.content
    except Exception:
        return None
    return None


async def download_cover_bytes(
    thumb_url: str | None,
    proxy_url: str | None = None,
    domain_fronting: bool = True,
    eh_cookie: str = "",
) -> bytes | None:
    if not thumb_url:
        return None
    extra_hdrs = {"Cookie": _build_eh_cookie_header(eh_cookie)} if eh_cookie else None
    try:
        resp = await _request_with_fronting(
            "GET",
            thumb_url,
            extra_headers=extra_hdrs,
            proxy_url=proxy_url,
            domain_fronting=domain_fronting if "exhentai.org" not in thumb_url else False,
            timeout=20.0,
        )
        if resp.status_code == 200 and resp.content:
            return resp.content
    except Exception:
        return None
    return None
