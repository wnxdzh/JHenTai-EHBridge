"""
Canonical work deduplication & priority selection for EH-Bridge.

Title extraction and work-grouping heuristics are adapted from:
- RichardGuan1/eh-index-mcp (src/gallery-title.ts, src/gallery-works.ts, Apache-2.0)
- EhViewer-NekoInverter/EhViewer (EhUtils.extractTitle, Apache-2.0)
"""
from __future__ import annotations

import html as _html
import re
import unicodedata
from typing import Any

# Prefix decorators like (C104), [Circle (Artist)], {tag}, ~tag~
_TITLE_PREFIX_RE = re.compile(
    r"^(?:(?:\([^)]*\)|\[[^\]]*\]|【[^】]*】|\{[^}]*\}|~[^~]*~)|\s+)*"
)
# Trailing bracketed edition / scanlator / language tags
_TRAILING_BRACKET_RE = re.compile(r"\s*(?:\[([^\]]+)\]|【([^】]+)】)\s*$")
_TRAILING_PAREN_RE = re.compile(r"\s*\(([^()]+)\)\s*$")
_NON_ALNUM_RE = re.compile(r"[^\w\u3040-\u30ff\u3400-\u4dbf\u4e00-\u9fff\uac00-\ud7af]+", re.UNICODE)

_EDITION_KEYWORDS = (
    "digital",
    "dl版",
    "dl",
    "translated",
    "rewrite",
    "colorized",
    "decensored",
    "uncensored",
    "無修正",
    "无修正",
    "无码",
    "無碼",
    "去码",
    "去碼",
    "中国翻訳",
    "中国語",
    "中文",
    "汉化",
    "漢化",
    "個人漢化",
    "个人汉化",
    "机翻",
    "機翻",
    "嵌字",
    "chinese",
    "english",
    "korean",
    "spanish",
    "portuguese",
    "russian",
    "french",
    "german",
    "ongoing",
    "incomplete",
    "page",
    "修正",
    "掃圖",
    "扫图",
    "白杨",
    "个人翻译",
    "个人汉化",
    "個人漢化",
    "自译",
    "韓国翻訳",
    "タイ翻訳",
    "スペイン翻訳",
    "ドイツ翻訳",
    "ウクライナ翻訳",
    "ポルトガル翻訳",
    "ロシア翻訳",
    "フランス翻訳",
    "台湾版",
    "中国版",
    "重嵌",
    "修图",
    "complete",
)


def parse_size_to_bytes(size_str: str | int | None) -> int:
    if isinstance(size_str, (int, float)):
        return max(0, int(size_str))
    text = str(size_str or "").strip().upper()
    m = re.match(r"^([\d.]+)\s*(TB|GB|MB|KB|B)\b", text)
    if not m:
        return 0
    val = float(m.group(1))
    unit = m.group(2)
    mult = {"B": 1, "KB": 1024, "MB": 1024**2, "GB": 1024**3, "TB": 1024**4}[unit]
    return int(val * mult)


def _is_edition_or_scanlator_label(label: str) -> bool:
    low = unicodedata.normalize("NFKC", label).strip().lower()
    if not low:
        return True
    return any(kw in low for kw in _EDITION_KEYWORDS)


def _strip_trailing_editions(title: str, is_translated: bool) -> str:
    s = unicodedata.normalize("NFKC", title).strip()
    suffixes: list[tuple[int, str]] = []
    cursor = len(s)
    while cursor > 0:
        m = _TRAILING_BRACKET_RE.search(s[:cursor])
        if not m:
            break
        label = (m.group(1) or m.group(2) or "").strip()
        suffixes.insert(0, (m.start(), label))
        cursor = m.start()

    if suffixes:
        # Strip trailing bracket groups when all are edition/lang/scanlator labels,
        # OR for translated galleries strip from the first edition/lang label onward
        # (which also catches scanlation group names like [B_Meow个人汉化] or [xxx汉化组]).
        if all(_is_edition_or_scanlator_label(lbl) for _, lbl in suffixes):
            s = s[: suffixes[0][0]].strip()
        elif is_translated:
            for idx, lbl in suffixes:
                if _is_edition_or_scanlator_label(lbl):
                    s = s[:idx].strip()
                    break
        else:
            # Strip trailing individual edition brackets from the right
            cut = len(s)
            for idx, lbl in reversed(suffixes):
                if _is_edition_or_scanlator_label(lbl):
                    cut = idx
                else:
                    break
            s = s[:cut].strip()
    return s


def _strip_parody_qualifier(title: str, parodies: list[str]) -> str:
    m = _TRAILING_PAREN_RE.search(title)
    if not m:
        return title
    inner_key = normalize_key(m.group(1))
    parody_keys = {normalize_key(p) for p in parodies if p}
    if inner_key in parody_keys or inner_key in ("original", "オリジナル"):
        return title[: m.start()].strip()
    return title


def normalize_key(value: str) -> str:
    s = unicodedata.normalize("NFKC", value or "").lower()
    s = _NON_ALNUM_RE.sub(" ", s)
    # Join letter+digit boundaries like "erumero 2" -> "erumero2" (from eh-index-mcp)
    s = re.sub(r"(?<=[^\d\s])\s+(?=\d)|(?<=\d)\s+(?=[^\d\s])", "", s)
    return re.sub(r"\s+", " ", s).strip()


def extract_canonical_base_title(full_title: str, tags_dict: dict[str, list[str]]) -> str:
    if not full_title or not full_title.strip():
        return ""
    decoded = _html.unescape(full_title)
    # Split on "|" or "｜" taking the canonical pre-pipe title (from eh-index-mcp)
    primary = re.split(r"[|｜]", decoded, maxsplit=1)[0].strip()
    langs = [v.lower() for v in (tags_dict.get("language") or [])]
    is_translated = ("translated" in langs) or ("rewrite" in langs) or ("chinese" in langs)
    stripped = _strip_trailing_editions(primary, is_translated)
    stripped = _strip_parody_qualifier(stripped, tags_dict.get("parody") or [])
    without_prefix = _TITLE_PREFIX_RE.sub("", stripped).strip()
    # Run one more trailing bracket strip in case prefix removal exposed another
    without_prefix = _strip_trailing_editions(without_prefix, is_translated)
    return without_prefix


def variant_priority_key(g: dict[str, Any]) -> tuple:
    """
    Priority rule:
    1. 带无修正优先 (effective_uncensored True > False)
    2. 带中文优先 (is_chinese True > False)
    3. 体积大的优先 (torrent_fsize bytes descending)
    4. Tie-breakers: has torrent > native uncensored over decensored > page count > rating > posted
    """
    eff_unc = 1 if g.get("effective_uncensored") else 0
    zh_score = 1 if g.get("is_chinese") else 0
    fsize = int(g.get("torrent_fsize") or 0) or parse_size_to_bytes(g.get("torrent_size"))
    has_tor = 1 if g.get("torrent_hash") else 0
    unc_sub = 2 if (eff_unc and g.get("uncensored_type") != "decensored") else (1 if eff_unc else 0)
    pages = int(g.get("filecount") or 0)
    try:
        rating = float(g.get("rating") or 0.0)
    except (TypeError, ValueError):
        rating = 0.0
    posted = int(g.get("posted") or 0)
    return (eff_unc, zh_score, fsize, has_tor, unc_sub, pages, rating, posted)


class _UnionFind:
    def __init__(self, items: list[int]) -> None:
        self.parent = {x: x for x in items}

    def find(self, x: int) -> int:
        while self.parent[x] != x:
            self.parent[x] = self.parent[self.parent[x]]
            x = self.parent[x]
        return x

    def union(self, a: int, b: int) -> None:
        if a not in self.parent or b not in self.parent:
            return
        ra, rb = self.find(a), self.find(b)
        if ra != rb:
            self.parent[rb] = ra


def hamming_distance_hex(h1: str, h2: str) -> int:
    if not h1 or not h2 or len(h1) != len(h2):
        return 64
    try:
        return (int(h1, 16) ^ int(h2, 16)).bit_count()
    except ValueError:
        return 64


_SEQ_NUM_RE = re.compile(
    r"(?:ch\.?|vol\.?|part|ep\.?|第|#|~)?\s*(\d{1,3})\s*(?:話|话|章|巻|卷)?"
    r"|(前編|前篇|後編|後篇|中編|中篇|zenpen|kouhen|上巻|中巻|下巻|総集編|soushuuhen|omake|番外)",
    re.IGNORECASE,
)


def _extract_sequence_signature(title: str) -> tuple[str, ...]:
    s = unicodedata.normalize("NFKC", title or "").lower()
    # Ignore trailing bracketed metadata such as [Digital], [DL版], [C104] when detecting chapter markers
    s = re.sub(r"^\s*(?:\[[^\]]+\]|\([^)]+\))\s*", "", s)
    s = re.sub(r"(?:\[[^\]]+\]|\([^)]+\))\s*$", "", s)
    tokens: list[str] = []
    for m in _SEQ_NUM_RE.finditer(s):
        tok = (m.group(1) or m.group(2) or "").strip()
        if not tok:
            continue
        # Normalize JP/EN aliases for 前編/後編
        if tok in ("前篇", "zenpen"):
            tok = "前編"
        elif tok in ("後篇", "kouhen"):
            tok = "後編"
        elif tok in ("中篇",):
            tok = "中編"
        elif tok in ("総集編", "soushuuhen"):
            tok = "総集編"
        if tok not in tokens:
            tokens.append(tok)
    return tuple(tokens)


def _signatures_conflict(sig1: tuple[str, ...], sig2: tuple[str, ...]) -> bool:
    if not sig1 or not sig2:
        return False
    # If both specify episode/part markers and they differ (e.g. '5' vs '6', '前編' vs '後編'), do NOT merge visually
    return set(sig1) != set(sig2)


def _pages_close(p1: int, p2: int) -> bool:
    if p1 <= 0 or p2 <= 0:
        return False
    tol = max(4, int(round(max(p1, p2) * 0.15)))
    return abs(p1 - p2) <= tol


def _extract_nonblank_samples(gallery: dict[str, Any]) -> list[tuple[int, str]]:
    ph = gallery.get("page_hashes")
    if not isinstance(ph, dict):
        return []
    out: list[tuple[int, str]] = []
    for s in ph.get("samples") or []:
        if not isinstance(s, dict) or s.get("blank"):
            continue
        dh = str(s.get("dhash") or "").strip().lower()
        if len(dh) == 16:
            out.append((int(s.get("idx") or 0), dh))
    return out


def compute_visual_similarity_candidates(galleries: list[dict[str, Any]]) -> list[dict[str, Any]]:
    """
    Compare all galleries of an author using both cover_dhash (64-bit) and sampled
    interior page dHashes (front pages + middle/end) to surface potential duplicates,
    even when titles are renamed or covers differ slightly.
    """
    n = len(galleries)
    if n < 2:
        return []

    sample_cache = {int(g["gid"]): _extract_nonblank_samples(g) for g in galleries}
    candidates: list[dict[str, Any]] = []

    for i in range(n):
        g1 = galleries[i]
        id1 = int(g1["gid"])
        h1 = str(g1.get("cover_dhash") or "").strip().lower()
        p1 = int(g1.get("filecount") or 0)
        s1 = sample_cache.get(id1) or []

        for j in range(i + 1, n):
            g2 = galleries[j]
            id2 = int(g2["gid"])
            h2 = str(g2.get("cover_dhash") or "").strip().lower()
            p2 = int(g2.get("filecount") or 0)
            s2 = sample_cache.get(id2) or []

            cover_dist: int | None = None
            if len(h1) == 16 and len(h2) == 16:
                cover_dist = hamming_distance_hex(h1, h2)

            matched_pages = 0
            front_matched = 0
            sample_matches: list[dict[str, int]] = []
            if s1 and s2:
                used_b: set[int] = set()
                for idx_a, ha in s1:
                    best_dist = 99
                    best_b = -1
                    for idx_b, hb in s2:
                        if idx_b in used_b:
                            continue
                        d = hamming_distance_hex(ha, hb)
                        if d <= 6 and d < best_dist:
                            best_dist = d
                            best_b = idx_b
                    if best_b != -1:
                        used_b.add(best_b)
                        matched_pages += 1
                        if idx_a < 8 and best_b < 8:
                            front_matched += 1
                        sample_matches.append({"a_page": idx_a + 1, "b_page": best_b + 1, "dist": best_dist})

            min_samples = min(len(s1), len(s2)) if (s1 and s2) else 0
            overlap_ratio = round(matched_pages / max(1, min_samples), 2) if min_samples > 0 else 0.0

            is_cover_sim = cover_dist is not None and cover_dist <= 10
            is_page_sim = front_matched >= 2 or matched_pages >= 3
            if not is_cover_sim and not is_page_sim:
                continue

            if front_matched >= 3 or matched_pages >= 4:
                hint = "high_page_overlap"
            elif cover_dist is not None and cover_dist <= 6 and _pages_close(p1, p2):
                hint = "cover_and_pages_match"
            elif is_page_sim:
                hint = "partial_page_overlap"
            else:
                hint = "cover_similar"

            score = (front_matched * 100) + (matched_pages * 40) + (20 - min(20, cover_dist if cover_dist is not None else 20))
            candidates.append(
                {
                    "gid_a": id1,
                    "title_a": (g1.get("title_jpn") or g1.get("title") or str(id1))[:60],
                    "pages_a": p1,
                    "gid_b": id2,
                    "title_b": (g2.get("title_jpn") or g2.get("title") or str(id2))[:60],
                    "pages_b": p2,
                    "cover_hamming": cover_dist,
                    "matched_sample_pages": matched_pages,
                    "front_pages_matched": front_matched,
                    "compared_samples": min_samples,
                    "overlap_ratio": overlap_ratio,
                    "sample_pairs_preview": sample_matches[:6],
                    "hint": hint,
                    "_score": score,
                }
            )

    candidates.sort(key=lambda c: c.get("_score", 0), reverse=True)
    for c in candidates:
        c.pop("_score", None)
    return candidates[:40]


def organize_author_works(
    galleries: list[dict[str, Any]],
    *,
    ai_merge_groups: list[list[int]] | None = None,
) -> list[dict[str, Any]]:
    """
    Group an author's galleries into deduplicated canonical works and select the best
    variant according to priority: 无修正 > 中文 > 体积大.
    Supports:
    1) official current_gid chain
    2) normalized English/Japanese canonical title
    3) visual cover dHash + page-count proximity (with sequel/part anti-collision guard)
    4) optional AI deep-dedup merge groups
    """
    if not galleries:
        return []

    by_gid = {int(g["gid"]): g for g in galleries}
    gids = list(by_gid.keys())
    uf = _UnionFind(gids)

    key_owners: dict[str, int] = {}
    base_titles: dict[int, str] = {}
    seq_sigs: dict[int, tuple[str, ...]] = {}
    basis_map: dict[int, str] = {}

    for gid, g in by_gid.items():
        tags = g.get("tags") or {}
        en_base = extract_canonical_base_title(g.get("title") or "", tags)
        jp_base = extract_canonical_base_title(g.get("title_jpn") or "", tags)
        chosen = jp_base or en_base or g.get("title_jpn") or g.get("title") or f"GID {gid}"
        base_titles[gid] = chosen
        seq_sigs[gid] = _extract_sequence_signature(jp_base or en_base or chosen)

        keys: list[tuple[str, str]] = []
        cur_gid = int(g.get("current_gid") or 0)
        if cur_gid > 0:
            keys.append((f"official:{cur_gid}", "official-version-chain"))
            keys.append((f"official:{gid}", "official-version-chain"))

        en_key = normalize_key(en_base)
        jp_key = normalize_key(jp_base)
        if len(en_key) >= 3:
            keys.append((f"en:{en_key}", "normalized-title"))
        if len(jp_key) >= 2:
            keys.append((f"jp:{jp_key}", "normalized-title"))

        for k, basis in keys:
            if k in key_owners:
                uf.union(key_owners[k], gid)
                basis_map[uf.find(gid)] = basis
            else:
                key_owners[k] = gid

    # Tier 3: Cover dHash + page-count proximity deduplication (catches untagged/renamed re-uploads safely)
    hashed_gids = [gid for gid in gids if len(str(by_gid[gid].get("cover_dhash") or "")) == 16]
    for i in range(len(hashed_gids)):
        g1 = hashed_gids[i]
        r1 = by_gid[g1]
        h1 = str(r1.get("cover_dhash") or "")
        p1 = int(r1.get("filecount") or 0)
        for j in range(i + 1, len(hashed_gids)):
            g2 = hashed_gids[j]
            if uf.find(g1) == uf.find(g2):
                continue
            r2 = by_gid[g2]
            h2 = str(r2.get("cover_dhash") or "")
            p2 = int(r2.get("filecount") or 0)
            dist = hamming_distance_hex(h1, h2)
            # Tight Hamming threshold (<= 6 bits out of 64) + similar page counts + non-conflicting chapter numbers
            if dist <= 6 and _pages_close(p1, p2) and not _signatures_conflict(seq_sigs[g1], seq_sigs[g2]):
                uf.union(g1, g2)
                basis_map.setdefault(uf.find(g1), "phash+pages")

    # Tier 3b: Strong cached interior front-page hash overlap (catches renamed/re-archived duplicates directly)
    for vm in compute_visual_similarity_candidates(galleries):
        g1 = vm["gid_a"]
        g2 = vm["gid_b"]
        if uf.find(g1) == uf.find(g2):
            continue
        if (
            vm["front_pages_matched"] >= 5
            and vm["overlap_ratio"] >= 0.65
            and _pages_close(vm["pages_a"], vm["pages_b"])
        ):
            uf.union(g1, g2)
            basis_map[uf.find(g1)] = "page-phash"

    # Apply persisted AI deep-dedup merge groups if any
    for grp in ai_merge_groups or []:
        valid_ids = [int(x) for x in grp if str(x).isdigit() and int(x) in by_gid]
        if len(valid_ids) >= 2:
            anchor = valid_ids[0]
            for other in valid_ids[1:]:
                uf.union(anchor, other)
            basis_map[uf.find(anchor)] = "ai-merged"

    # Collect connected components
    clusters: dict[int, list[dict[str, Any]]] = {}
    for gid, g in by_gid.items():
        root = uf.find(gid)
        clusters.setdefault(root, []).append(g)

    works: list[dict[str, Any]] = []
    for root, variants in clusters.items():
        # Sort all variants strictly by priority: 无修正 > 中文 > 大体积
        ranked = sorted(variants, key=variant_priority_key, reverse=True)
        best = ranked[0]
        downloadable = [v for v in ranked if v.get("torrent_hash")]
        recommended = downloadable[0] if downloadable else best

        cached_vars = [v for v in ranked if v.get("cache_state") == "cached"]
        downloading_vars = [
            v for v in ranked if v.get("cache_state") in ("downloading_115", "ready_to_archive", "archiving")
        ]
        has_cached = len(cached_vars) > 0
        has_downloading = len(downloading_vars) > 0

        # Check if an uncached downloadable variant beats every cached variant on (无修正, 中文, 体积)
        has_better_uncached = False
        if has_cached and recommended.get("cache_state") == "uncached" and recommended.get("torrent_hash"):
            best_cached_key = max(variant_priority_key(c)[:3] for c in cached_vars)
            rec_key = variant_priority_key(recommended)[:3]
            if rec_key > best_cached_key:
                has_better_uncached = True

        # Pick display title: prefer a Chinese or JP canonical base title
        display_title = base_titles.get(best["gid"]) or best.get("title_jpn") or best.get("title")
        basis = basis_map.get(root) if len(ranked) > 1 else "standalone"

        works.append(
            {
                "work_key": f"work:{root}",
                "canonical_title": display_title,
                "variant_count": len(ranked),
                "grouping_basis": basis or "normalized-title",
                "best_variant": best,
                "recommended_cache_variant": recommended,
                "cached_variant": cached_vars[0] if cached_vars else None,
                "downloading_variant": downloading_vars[0] if downloading_vars else None,
                "has_cached": has_cached,
                "has_downloading": has_downloading,
                "has_better_uncached": has_better_uncached,
                "effective_uncensored": any(v.get("effective_uncensored") for v in ranked),
                "has_chinese": any(v.get("is_chinese") for v in ranked),
                "latest_posted": max(int(v.get("posted") or 0) for v in ranked),
                "latest_created_at": max((str(v.get("created_at") or "") for v in ranked), default=""),
                "max_pages": max((int(v.get("filecount") or 0) for v in ranked), default=0),
                "max_fsize": max((int(v.get("torrent_fsize") or 0) or parse_size_to_bytes(v.get("torrent_size")) for v in ranked), default=0),
                "variants": ranked,
            }
        )

    # Order works newest first (by latest posted timestamp across variants)
    works.sort(key=lambda w: (w["latest_posted"], w["best_variant"]["gid"]), reverse=True)
    return works


_MAGAZINE_SKIP_RE = re.compile(
    r"^(?:comic|コミック)\s*(?:快楽天|マグナム|magnum|x-?eros|ゼロス|阿吽|クリベロン|kuriberon)|^漫画ばんがいち",
    re.IGNORECASE,
)

_SERIES_PATTERNS: tuple[re.Pattern[str], ...] = (
    # 0. "#subtitle" pattern like "えるメロッ!2 #..." vs "えるメロッ!#..."
    re.compile(r"^(?P<stem>.{2,}?)(?P<num>\d{1,2})?\s*#(?P<sub_tag>[^#]+)$"),
    # 1. Named episode + ~subtitle~ / 編 / 前編・後編 e.g. "あなたが望むなら 6 前編 ..."
    re.compile(
        r"^(?P<stem>.{3,}?)\s*(?P<num>\d{1,2})\s*(?:(?P<part1>前編|前篇|後編|後篇|中編|中篇)\s*(?:[~〜～][^~〜～]{2,}[~〜～]|\s+.*)?|(?:[~〜～][^~〜～]{2,}[~〜～]|\s+\S+編.*)\s*(?P<part2>前編|前篇|後編|後篇|中編|中篇)?)$"
    ),
    # 2. "魔王城のサキュバス2 〜VS.聖騎士〜" / "魔王城のサキュバス VS. 淫紋術師"
    re.compile(r"^(?P<stem>.{3,}?)\s*(?P<num>\d{1,2})?\s*(?:[~〜～]\s*)?VS\.?\s*[^~〜～]+(?:[~〜～])?$", re.IGNORECASE),
    # 3. Extras, Omake, C104/C106 Omake, Tokuten, Special issues, Omnibuses
    re.compile(
        r"^(?P<stem>.{3,}?)\s*(?:(?P<enum>\d{1,2})\s*[+:：]\s*(?:(?:c\d{2,3}の)?(?:御負け|おまけ|extras?)|(?:デジタル特装版.*|特装版)?限定?.*特典.*)|[:：+]\s*(?P<extra>(?:c\d{2,3}の)?(?:御負け|おまけ|extras?)|クリスマス.*|番外.*)|\s+(?P<extra2>デジタル特装版特典|圣诞特刊|聖誕特刊)|(?:総集編|soushuuhen)\s*(?P<part>\([上中下]\)|[上中下])?)$",
        re.IGNORECASE,
    ),
    # 4. Bracketed/parenthesized ranges or continuation markers e.g. "?(1-12续)", " 02 (续)", " 03(完整版)"
    re.compile(
        r"^(?P<stem>.{2,}?)[?？]?\s*(?:(?P<pre_num>\d{1,2})\s*\((?P<paren_mode>完整版|续|續)\)|\((?P<rnum>\d{1,2}-\d{1,2}[续續]?)\))$",
        re.IGNORECASE,
    ),
    # 5. Trailing Roman numerals (II..VIII) or Chinese numeral sequels (叁续)
    re.compile(
        r"^(?P<stem>.{3,}?)(?:(?:\s+|(?<=[^\x00-\x7f]))(?P<roman>VIII|VII|VI|IV|V|III|II)|\s+(?P<cnsq>[壹贰叁肆伍六七八九十一二三四五]+)续)$",
        re.IGNORECASE,
    ),
    # 6. Explicit part/chapter counters: "#2", "Ch. 2", "Vol.2", "第2話", "23射目", "(上)", "06-07", "06", "10A", " 1", "!2"
    re.compile(
        r"^(?P<stem>.{2,}?)\s*(?:[#♯]\s*(?P<hash_num>\d{1,3}[A-Za-z]?)|(?:ch|ep|vol|part)\.?\s*(?P<ch_num>\d{1,3}[A-Za-z]?)|第?\s*(?P<cn_num>\d{1,3})\s*(?:話|话|章|巻|卷|部|射目?|回|幕|弾)|(?<!\d)(?P<range_num>\d{1,2}-\d{1,2}[续續]?)|(?P<tail_paren>\([上中下]\))|(?:(?<=[\s!！？〜～])|\s+)(?P<tail_num>\d{1,2}(?:[A-Za-z]|[续續])?)|(?<=\D)(?P<attached_num>\d{2}(?:[A-Za-z]|[续續])?))$",
        re.IGNORECASE,
    ),
)

_TRAILING_META_PAREN_RE = re.compile(r"\s*\(([^()]+)\)\s*$")
_NON_SERIES_PAREN_RE = re.compile(r"^(?:[上中下前後续續]|总集|完整|\d{1,2}(?:-\d{1,2})?[续續]?)$", re.IGNORECASE)
_TILDE_SUB_RE = re.compile(r"^(?P<stem>.{3,}?)\s*[~〜～](?P<sub>[^~〜～]{2,32})[~〜～]$")
_ROMAN_MAP = {"II": "2", "III": "3", "IV": "4", "V": "5", "VI": "6", "VII": "7", "VIII": "8"}
_CN_NUM_MAP = {"一": "1", "壹": "1", "二": "2", "贰": "2", "三": "3", "叁": "3", "四": "4", "肆": "4", "五": "5", "伍": "5", "六": "6", "七": "7", "八": "8", "九": "9", "十": "10"}


def _match_series_core(raw: str) -> tuple[str, str, str]:
    if "#" in raw:
        m_hash = _SERIES_PATTERNS[0].match(raw)
        if m_hash:
            stem = m_hash.group("stem").strip(" !?！？〜～-")
            sub = (m_hash.group("sub_tag") or "").strip()
            num = (m_hash.group("num") or "").strip()
            if sub and not re.match(r"^\d+[A-Za-z]?$", sub) and len(normalize_key(stem)) >= 3:
                return f"series:{normalize_key(stem)}", m_hash.group("stem").rstrip("0123456789 ").strip() or stem, (num or "1")

    for pat_idx, pat in enumerate(_SERIES_PATTERNS[1:], start=1):
        m = pat.match(raw)
        if not m:
            continue
        gd = m.groupdict()
        stem = (gd.get("stem") or "").strip(" :：+#-?？")
        if stem.count("〜") == 1 and not stem.endswith("〜"):
            idx_open = raw.find("〜")
            idx_close = raw.find("〜", idx_open + 1)
            if idx_close != -1 and idx_close >= len(stem):
                stem = raw[: idx_close + 1].strip()
        if len(normalize_key(stem)) < 2:
            continue

        if pat_idx == 1:
            num = (gd.get("num") or "").strip()
            part = (gd.get("part1") or gd.get("part2") or "").strip()
            if not num:
                continue
            if part:
                short_p = part.replace("前編", "前").replace("前篇", "前").replace("後編", "後").replace("後篇", "後").replace("中編", "中").replace("中篇", "中")
                lbl = f"{num}{short_p}"
            else:
                lbl = num
        elif pat_idx == 2:
            lbl = (gd.get("num") or "").strip() or "1"
        elif pat_idx == 3:
            enum = (gd.get("enum") or "").strip()
            extra = (gd.get("extra") or gd.get("extra2") or "").strip()
            part = (gd.get("part") or "").strip("()")
            if "総集編" in raw or "soushuuhen" in raw.lower():
                lbl = f"总集{part}" if part else "总集"
            elif enum:
                lbl = f"{enum}特典"
            elif "圣诞" in extra or "聖誕" in extra:
                lbl = "圣诞"
            elif "特典" in extra:
                lbl = "特典"
            elif "御負" in extra or "おまけ" in extra or "extra" in extra.lower():
                lbl = "番外"
            else:
                lbl = extra[:4] or "番外"
        elif pat_idx == 4:
            pre_num = (gd.get("pre_num") or "").strip()
            pmode = (gd.get("paren_mode") or "").strip()
            rnum = (gd.get("rnum") or "").strip()
            if rnum:
                lbl = rnum
            elif pre_num:
                lbl = f"{pre_num}续" if pmode in ("续", "續") else pre_num
            else:
                continue
        elif pat_idx == 5:
            rom = (gd.get("roman") or "").upper()
            cnsq = (gd.get("cnsq") or "").strip()
            if rom in _ROMAN_MAP:
                lbl = _ROMAN_MAP[rom]
            elif cnsq in _CN_NUM_MAP:
                lbl = f"{_CN_NUM_MAP[cnsq]}续"
            else:
                continue
        else:
            lbl = (
                gd.get("hash_num")
                or gd.get("ch_num")
                or gd.get("cn_num")
                or gd.get("range_num")
                or gd.get("tail_paren")
                or gd.get("tail_num")
                or gd.get("attached_num")
                or ""
            ).strip("()")
            if not lbl or re.match(r"^(?:19|20)\d\d$", lbl):
                continue

        return f"series:{normalize_key(stem)}", stem, lbl

    return "", raw, ""


def extract_series_info(canonical_title: str, *, author_prefixes: tuple[str, ...] = ()) -> tuple[str, str, str]:
    """
    Extract (series_key, display_series_title, part_label) for grouping multi-part sequels.
    Returns ("", title, "") if this title does not expose a clear series marker.
    """
    raw = _html.unescape(unicodedata.normalize("NFKC", canonical_title or "")).strip()
    raw = re.sub(r"\s*\[(?:complete|incomplete|digital|dl版)\]\s*$", "", raw, flags=re.IGNORECASE).strip()
    if not raw or _MAGAZINE_SKIP_RE.search(raw):
        return "", raw, ""

    # Strip unbracketed bare author prefix e.g. "vchan 千娇百媚 10A" -> "千娇百媚 10A"
    for ap in author_prefixes:
        ap_clean = unicodedata.normalize("NFKC", ap or "").strip()
        if len(ap_clean) >= 3 and raw.lower().startswith(ap_clean.lower() + " "):
            raw = raw[len(ap_clean) :].strip()
            break

    skey, stem, lbl = _match_series_core(raw)
    if skey:
        return skey, stem, lbl

    # Retry after stripping trailing magazine/parody parenthetical like "(けいおん!)" / "(コミック エグゼ 77)"
    trimmed = raw
    for _ in range(2):
        pm = _TRAILING_META_PAREN_RE.search(trimmed)
        if not pm:
            break
        inner = (pm.group(1) or "").strip()
        if _NON_SERIES_PAREN_RE.match(inner):
            break
        trimmed = trimmed[: pm.start()].strip()
        skey2, stem2, lbl2 = _match_series_core(trimmed)
        if skey2:
            return skey2, stem2, lbl2

    # Check "~subtitle~" variant (e.g. "ほろ宵いと夏のせい ~sunset~(COMIC 快楽天 ...)" -> tilde family)
    tm = _TILDE_SUB_RE.match(trimmed)
    if tm:
        t_stem = tm.group("stem").strip(" :：+#-?？")
        t_sub = tm.group("sub").strip()
        if len(normalize_key(t_stem)) >= 3 and t_sub:
            return f"tilde:{normalize_key(t_stem)}", t_stem, t_sub[:6]

    return "", trimmed, ""


def _series_part_sort_key(part_label: str, latest_posted: int) -> tuple:
    lbl = unicodedata.normalize("NFKC", part_label or "").strip()
    is_range = 1 if ("-" in lbl or "总集" in lbl or "番外" in lbl or "extra" in lbl.lower()) else 0
    m = re.search(r"(\d+)", lbl)
    num = int(m.group(1)) if m else (999 if is_range else 1)
    sub_ord = 0
    if "前" in lbl:
        sub_ord = 1
    elif "中" in lbl:
        sub_ord = 2
    elif "後" in lbl or "后" in lbl:
        sub_ord = 3
    letter_m = re.search(r"[A-Za-z]", lbl)
    letter_ord = ord(letter_m.group(0).upper()) if letter_m else 0
    return (is_range, num, sub_ord, letter_ord, latest_posted)


def organize_author_series(
    canonical_works: list[dict[str, Any]],
    *,
    ai_series_groups: list[dict[str, Any]] | None = None,
    author_prefixes: tuple[str, ...] = (),
) -> list[dict[str, Any]]:
    """
    Group multi-part sequential canonical works into crisp Series Stacks (e.g. "1+2")
    WITHOUT merging distinct episodes as duplicates (so missing installments stay individually
    accessible and "cache missing parts" downloads every installment!).
    """
    if not canonical_works:
        return []

    n = len(canonical_works)
    uf = _UnionFind(list(range(n)))
    work_gid_to_idx: dict[int, int] = {}
    rule_series_owners: dict[str, int] = {}
    rule_series_titles: dict[int, str] = {}
    part_labels: dict[int, str] = {}
    series_basis: dict[int, str] = {}

    extracted: list[tuple[str, str, str]] = []
    for idx, w in enumerate(canonical_works):
        for v in w.get("variants") or []:
            work_gid_to_idx[int(v["gid"])] = idx
        skey, stitle, plabel = extract_series_info(
            w.get("canonical_title") or "",
            author_prefixes=author_prefixes,
        )
        extracted.append((skey, stitle, plabel))
        if plabel:
            part_labels[idx] = plabel
        if skey:
            if skey in rule_series_owners:
                uf.union(rule_series_owners[skey], idx)
                series_basis[uf.find(idx)] = "rule-series"
            else:
                rule_series_owners[skey] = idx
                rule_series_titles[idx] = stitle

    # Also match an unnumbered standalone work exact-matching a series OR tilde stem!
    for idx, w in enumerate(canonical_works):
        skey, _, _ = extracted[idx]
        if skey:
            continue
        clean_title_for_stem = _TRAILING_META_PAREN_RE.sub("", w.get("canonical_title") or "").strip(" !?！？")
        nk = normalize_key(clean_title_for_stem or (w.get("canonical_title") or ""))
        for prefix in ("series:", "tilde:"):
            candidate_key = f"{prefix}{nk}"
            if candidate_key in rule_series_owners:
                other_idx = rule_series_owners[candidate_key]
                uf.union(other_idx, idx)
                part_labels.setdefault(idx, "1")
                series_basis[uf.find(idx)] = "rule-series"
                break

    # Apply AI-identified series groups (cross-language sequels / unnumbered spin-offs)
    ai_series_titles: dict[int, str] = {}
    for grp in ai_series_groups or []:
        if isinstance(grp, dict):
            raw_title = str(grp.get("series_title") or "").strip()
            parts_spec = grp.get("parts") or []
            gid_list: list[tuple[int, str]] = []
            for p in parts_spec:
                if isinstance(p, dict) and str(p.get("gid", "")).isdigit():
                    gid_list.append((int(p["gid"]), str(p.get("label") or "").strip()))
                elif str(p).isdigit():
                    gid_list.append((int(p), ""))
            for raw_g in grp.get("gids") or []:
                if str(raw_g).isdigit():
                    gid_list.append((int(raw_g), ""))
        elif isinstance(grp, list):
            raw_title = ""
            gid_list = [(int(x), "") for x in grp if str(x).isdigit()]
        else:
            continue

        matched_idxs: list[int] = []
        for g_int, custom_lbl in gid_list:
            w_idx = work_gid_to_idx.get(g_int)
            if w_idx is not None and w_idx not in matched_idxs:
                matched_idxs.append(w_idx)
                if custom_lbl:
                    part_labels[w_idx] = custom_lbl
        if len(matched_idxs) >= 2:
            anchor = matched_idxs[0]
            for other in matched_idxs[1:]:
                uf.union(anchor, other)
            root = uf.find(anchor)
            series_basis[root] = "ai-series"
            if raw_title:
                ai_series_titles[root] = raw_title

    clusters: dict[int, list[int]] = {}
    for idx in range(n):
        clusters.setdefault(uf.find(idx), []).append(idx)

    result: list[dict[str, Any]] = []
    for root, idxs in clusters.items():
        if len(idxs) == 1:
            w = canonical_works[idxs[0]]
            rec = w.get("recommended_cache_variant") or w["best_variant"]
            uncached_gids = [int(rec["gid"])] if (not w["has_cached"] and not w["has_downloading"] and rec.get("torrent_hash")) else []
            result.append(
                {
                    "series_key": w["work_key"],
                    "series_title": w["canonical_title"],
                    "is_series": False,
                    "part_count": 1,
                    "series_badge": "",
                    "grouping_basis": w["grouping_basis"],
                    "best_cover_gid": w["best_variant"]["gid"],
                    "cached_parts_count": 1 if w["has_cached"] else 0,
                    "downloading_parts_count": 1 if w["has_downloading"] else 0,
                    "total_variants_count": w["variant_count"],
                    "has_cached": w["has_cached"],
                    "has_downloading": w["has_downloading"],
                    "effective_uncensored": w["effective_uncensored"],
                    "has_chinese": w["has_chinese"],
                    "latest_posted": w["latest_posted"],
                    "latest_created_at": w.get("latest_created_at") or "",
                    "max_pages": int(w.get("max_pages") or 0),
                    "max_fsize": int(w.get("max_fsize") or 0),
                    "recommended_uncached_gids": uncached_gids,
                    "parts": [{"part_label": "", "work": w}],
                }
            )
            continue

        # Multi-part Series Stack: sort installments in logical reading sequence (1, 2, 3...)
        items = [
            {
                "part_label": part_labels.get(i) or f"#{pos + 1}",
                "work": canonical_works[i],
            }
            for pos, i in enumerate(idxs)
        ]
        items.sort(key=lambda it: _series_part_sort_key(it["part_label"], it["work"]["latest_posted"]))

        labels = [it["part_label"] for it in items]
        if len(labels) <= 4 and all(len(l) <= 5 for l in labels):
            badge = "+".join(labels)
        else:
            badge = f"{labels[0]}..{labels[-1]} 共{len(items)}部"

        stitle = ai_series_titles.get(root)
        if not stitle:
            for i in idxs:
                if i in rule_series_titles and rule_series_titles[i]:
                    stitle = rule_series_titles[i]
                    break
        if not stitle:
            stitle = items[0]["work"]["canonical_title"]

        cached_parts = sum(1 for it in items if it["work"]["has_cached"])
        dl_parts = sum(1 for it in items if it["work"]["has_downloading"])
        total_vars = sum(it["work"]["variant_count"] for it in items)
        uncached_gids: list[int] = []
        for it in items:
            w = it["work"]
            rec = w.get("recommended_cache_variant") or w["best_variant"]
            if not w["has_cached"] and not w["has_downloading"] and rec.get("torrent_hash"):
                uncached_gids.append(int(rec["gid"]))

        best_rep = next((it["work"]["cached_variant"] or it["work"]["best_variant"] for it in items if it["work"]["has_cached"]), items[-1]["work"]["best_variant"])

        result.append(
            {
                "series_key": f"series:{root}",
                "series_title": stitle,
                "is_series": True,
                "part_count": len(items),
                "series_badge": badge,
                "grouping_basis": series_basis.get(root, "rule-series"),
                "best_cover_gid": best_rep["gid"],
                "cached_parts_count": cached_parts,
                "downloading_parts_count": dl_parts,
                "total_variants_count": total_vars,
                "has_cached": cached_parts > 0,
                "has_downloading": dl_parts > 0,
                "effective_uncensored": any(it["work"]["effective_uncensored"] for it in items),
                "has_chinese": any(it["work"]["has_chinese"] for it in items),
                "latest_posted": max(it["work"]["latest_posted"] for it in items),
                "latest_created_at": max((str(it["work"].get("latest_created_at") or "") for it in items), default=""),
                "max_pages": max((int(it["work"].get("max_pages") or 0) for it in items), default=0),
                "max_fsize": max((int(it["work"].get("max_fsize") or 0) for it in items), default=0),
                "recommended_uncached_gids": uncached_gids,
                "parts": items,
            }
        )

    result.sort(key=lambda s: (s["latest_posted"], s["best_cover_gid"]), reverse=True)
    return result
