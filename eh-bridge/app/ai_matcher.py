from __future__ import annotations

import json
import re
from pathlib import Path
from typing import Any

import httpx


class AIMatcherError(RuntimeError):
    pass


def _normalize_base_url(base_url: str) -> str:
    cleaned = (base_url or "").strip().rstrip("/")
    if not cleaned:
        raise AIMatcherError("请先在「库与 AI 设置」中填写 AI Base URL")
    if cleaned.endswith("/chat/completions"):
        cleaned = cleaned[: -len("/chat/completions")]
    return cleaned


def _extract_json_object(raw_text: str) -> dict[str, Any]:
    # Strip <think>...</think> reasoning blocks if present
    cleaned = re.sub(r"<think>[\s\S]*?</think>", "", raw_text or "", flags=re.IGNORECASE).strip()
    fence = re.search(r"```(?:json)?\s*([\s\S]*?)```", cleaned)
    if fence:
        cleaned = fence.group(1).strip()
    start = cleaned.find("{")
    end = cleaned.rfind("}")
    if start != -1 and end != -1 and end > start:
        cleaned = cleaned[start : end + 1]
    data = json.loads(cleaned)
    if not isinstance(data, dict):
        raise ValueError("AI 返回结果不是 JSON 对象")
    return data


def _build_ai_headers(api_key: str) -> dict[str, str]:
    headers = {"Content-Type": "application/json"}
    cleaned_key = (api_key or "").strip()
    if cleaned_key:
        headers["Authorization"] = f"Bearer {cleaned_key}"
    return headers


async def list_ai_models(*, base_url: str, api_key: str = "") -> list[str]:
    norm_url = _normalize_base_url(base_url)
    headers = _build_ai_headers(api_key)
    models: list[str] = []
    async with httpx.AsyncClient(trust_env=False, timeout=15.0) as client:
        # 1. Try OpenAI-compatible GET {base_url}/models
        try:
            r = await client.get(f"{norm_url}/models", headers=headers)
            if r.status_code == 200:
                data = r.json().get("data") or []
                models = [str(m["id"]) for m in data if isinstance(m, dict) and m.get("id")]
        except Exception:
            pass
        # 2. Fallback to Ollama native GET /api/tags
        if not models:
            ollama_root = norm_url[:-3] if norm_url.endswith("/v1") else norm_url
            try:
                r2 = await client.get(f"{ollama_root}/api/tags")
                if r2.status_code == 200:
                    data2 = r2.json().get("models") or []
                    models = [str(m["name"]) for m in data2 if isinstance(m, dict) and m.get("name")]
            except Exception:
                pass
    if not models:
        raise AIMatcherError("未获取到模型列表，请检查 Base URL 是否可达，或手动填写模型名")
    return models


async def test_ai_connection(*, base_url: str, api_key: str, model: str) -> dict[str, Any]:
    norm_url = _normalize_base_url(base_url)
    if not model.strip():
        raise AIMatcherError("请填写 AI 模型名称（例如 qwen2.5:14b / deepseek-chat / gpt-4o-mini）")

    async with httpx.AsyncClient(trust_env=False, timeout=60.0) as client:
        resp = await client.post(
            f"{norm_url}/chat/completions",
            headers=_build_ai_headers(api_key),
            json={
                "model": model.strip(),
                "messages": [{"role": "user", "content": "请只回复 OK 两个字母"}],
                "max_tokens": 16,
                "temperature": 0.0,
            },
        )
        if resp.status_code != 200:
            raise AIMatcherError(f"AI 接口返回 {resp.status_code}: {resp.text[:300]}")
        body = resp.json()
        reply = (((body.get("choices") or [{}])[0].get("message") or {}).get("content") or "").strip()
        return {"ok": True, "reply": reply, "model": model.strip()}


async def analyze_author_catalog_with_ai(
    *,
    base_url: str,
    api_key: str,
    model: str,
    author_name: str,
    author_alias: str,
    galleries: list[dict[str, Any]],
    local_author_dir: Path | None = None,
    require_chinese: bool = True,
    require_uncensored: bool = True,
) -> dict[str, Any]:
    norm_url = _normalize_base_url(base_url)
    if not model.strip():
        raise AIMatcherError("请先在右上角「库与 AI 设置」中配置 AI Base URL 和模型名称")

    cached_items: list[dict[str, Any]] = []
    uncached_items: list[dict[str, Any]] = []
    seen_local_paths: set[str] = set()

    for g in galleries:
        entry = {
            "gid": g["gid"],
            "title_jpn": g.get("title_jpn") or "",
            "title_en_or_cn": g.get("title") or "",
            "is_chinese": bool(g.get("is_chinese")),
            "is_uncensored": bool(g.get("effective_uncensored")),
            "languages": (g.get("tags") or {}).get("language") or [],
            "pages": g.get("filecount") or 0,
            "torrent_size": g.get("torrent_size") or "",
            "has_torrent": bool(g.get("torrent_hash")),
        }
        if g.get("cache_state") in ("cached", "downloading_115", "ready_to_archive", "archiving"):
            cached_items.append(entry)
            if g.get("local_path"):
                seen_local_paths.add(Path(g["local_path"]).name)
        else:
            uncached_items.append(entry)

    # Also include any manually placed local subfolders under <library_dir>/<author>/
    extra_local_folders: list[str] = []
    if local_author_dir and local_author_dir.is_dir():
        for sub in sorted(local_author_dir.iterdir()):
            if sub.is_dir() and not sub.name.startswith(".") and sub.name not in seen_local_paths:
                extra_local_folders.append(sub.name)

    pref_desc_parts: list[str] = []
    if require_chinese:
        pref_desc_parts.append("必须带中文 (is_chinese=true)")
    if require_uncensored:
        pref_desc_parts.append("必须无修正 (is_uncensored=true)")
    pref_rule = "且".join(pref_desc_parts) if pref_desc_parts else "任意语言与修正状态（同作仍优先无修正>中文>大体积）"

    system_prompt = (
        "你是专业的漫画与同人志归档追更助手。你需要对比一位作者的【已缓存作品】与 E-Hentai 上的【未缓存画廊列表】，"
        "识别同一部作品的不同汉化组译名、修正版/DL版/单行本重发、以及中日英跨语种标题对应关系。\n"
        f"【用户当前追更筛选偏好】：{pref_rule}。请严格按此偏好挑选 `recommend_cache`（必须有种子 has_torrent=true）。\n"
        "请输出严格的 JSON 对象（不要输出任何额外解释），格式如下：\n"
        "{\n"
        '  "summary": "一句话总结当前追更情况（如：已缓存 X 部，按偏好发现 Y 部符合条件的全新新作可追更，另有 Z 部暂缺对应版本）",\n'
        '  "recommend_cache": [\n'
        '    {"gid": 12345, "work_title": "识别出的核心作品中文/日文名", "reason": "符合用户追更偏好（同作有多个版本时，只挑无修正优先>中文>体积最大的那一个）"}\n'
        "  ],\n"
        '  "missing_chinese": [\n'
        '    {"gid": 23456, "work_title": "识别出的核心作品名", "available_lang": "日文原版 / 英文版 / 仅含马赛克版", "note": "该作品暂无符合用户偏好的中文/无修正汉化版本，提示缺漏"}\n'
        "  ],\n"
        '  "duplicate_variants": [\n'
        '    {"gid": 34567, "matched_with": "对应的已缓存作品名或推荐项名", "reason": "属于已缓存作品的另一汉化组/重发/外语版，无需重复下载"}\n'
        "  ]\n"
        "}\n"
        "核心规则：\n"
        "1. 去掉标题中的 [社团 (作者)]、[中国翻訳]、[DL版]、[无修正]、[Digital] 等修饰词后再比对核心作品名（含系列卷号如 1、2、前编、后编、总集篇要区分开！第1话和第2话是不同作品！）。\n"
        "2. 如果某部作品已经存在于【已缓存作品】或【本地目录已有文件夹】中（哪怕语言不同或汉化组译名略有差异），它的其他版本一律放入 duplicate_variants。\n"
        "3. 对于全新的、尚未缓存的作品：挑满足用户筛选偏好且 has_torrent=true 的最佳 gid 放入 recommend_cache；若缺乏中文或无修正版，则放入 missing_chinese 提醒用户缺失。"
    )

    user_payload = {
        "author": f"{author_alias} ({author_name})" if author_alias else author_name,
        "chase_preferences": {
            "require_chinese": bool(require_chinese),
            "require_uncensored": bool(require_uncensored),
        },
        "cached_works": cached_items,
        "extra_local_folders": extra_local_folders,
        "uncached_eh_galleries": uncached_items[:120],
    }

    async with httpx.AsyncClient(trust_env=False, timeout=180.0) as client:
        resp = await client.post(
            f"{norm_url}/chat/completions",
            headers=_build_ai_headers(api_key),
            json={
                "model": model.strip(),
                "messages": [
                    {"role": "system", "content": system_prompt},
                    {"role": "user", "content": json.dumps(user_payload, ensure_ascii=False)},
                ],
                "temperature": 0.1,
            },
        )
        if resp.status_code != 200:
            raise AIMatcherError(f"AI 请求失败 ({resp.status_code}): {resp.text[:300]}")
        body = resp.json()

    raw_content = (((body.get("choices") or [{}])[0].get("message") or {}).get("content") or "").strip()
    try:
        parsed = _extract_json_object(raw_content)
    except Exception as exc:
        raise AIMatcherError(f"解析 AI 返回 JSON 失败: {exc} | 原始内容: {raw_content[:300]}") from exc

    return {
        "summary": str(parsed.get("summary") or "AI 分析完成"),
        "recommend_cache": list(parsed.get("recommend_cache") or []),
        "missing_chinese": list(parsed.get("missing_chinese") or []),
        "duplicate_variants": list(parsed.get("duplicate_variants") or []),
    }


async def deduplicate_author_works_with_ai(
    *,
    base_url: str,
    api_key: str,
    model: str,
    author_name: str,
    author_alias: str,
    galleries: list[dict[str, Any]],
    visual_hash_matches: list[dict[str, Any]] | None = None,
) -> dict[str, Any]:
    norm_url = _normalize_base_url(base_url)
    if not model.strip():
        raise AIMatcherError("请先在「库与 AI 设置」中配置 AI Base URL 和模型名称")

    compact = [
        {
            "gid": g["gid"],
            "title_jpn": g.get("title_jpn") or "",
            "title": g.get("title") or "",
            "pages": g.get("filecount") or 0,
            "is_chinese": bool(g.get("is_chinese")),
            "is_uncensored": bool(g.get("effective_uncensored")),
            "cover_dhash": g.get("cover_dhash") or "",
            "cached": g.get("cache_state") == "cached",
        }
        for g in galleries[:150]
    ]

    system_prompt = (
        "你是漫画作品去重与系列合集整理专家。你会收到同一位作者在 E-Hentai 上的画廊列表，"
        "以及系统预先计算好的图片感知哈希对比结果 `visual_hash_matches`（包含 `cover_hamming` 封面64位dHash汉明距离、以及已缓存作品前10页和抽样内页的 `front_pages_matched` / `matched_sample_pages` / `overlap_ratio` 重合度）。\n"
        "请完成以下两项判断并严格输出 JSON（不要包含任何额外说明文字）：\n"
        "{\n"
        '  "summary": "一句话总结：合并了多少组同作重复版本（含哈希比对命中的）、识别出多少个多部系列合集，以及图片哈希对比结论",\n'
        '  "merge_groups": [\n'
        '    {"work_title": "规范作品名", "gids": [4430398, 4429748]}\n'
        "  ],\n"
        '  "series_groups": [\n'
        '    {\n'
        '      "series_title": "系列共有主标题（去掉第1/2部数字和分章副标题）",\n'
        '      "parts": [{"gid": 4275436, "label": "1"}, {"gid": 4198074, "label": "2"}]\n'
        "    }\n"
        "  ]\n"
        "}\n"
        "核心判断规则（标题语义 + 图片哈希联合判定）：\n"
        "1. 【merge_groups（同作重复去重）】：\n"
        "   - 当多个 gid 属于【完全同一部本子/同一章节】（同作日版、汉化版、不同汉化组译名、无修正/DL修正版）时，放入 merge_groups。\n"
        "   - **图片哈希强证据**：在 `visual_hash_matches` 中，如果两本已缓存作品 `front_pages_matched >= 3` 或 `overlap_ratio >= 0.45`（非空白前几页/内页实质重复），哪怕标题完全不同甚至标成不同话数，也要识别为内容重复并在 summary 点明（页数相近时直接收入 merge_groups）；若封面 `cover_hamming <= 6` 且页数接近（且标题不含明确不同话号如 5 与 6），同样收入 merge_groups！\n"
        "   - 绝对不要把封面不同且内容页无重合的第1部与第2部（如「5」与「6 前編」）放进 merge_groups！\n"
        "2. 【series_groups（系列/序列合集分组）】：\n"
        "   - 当多个不同作品属于【同一系列的前后续作/前篇后篇/同一世界观连载】（例如「作品 1」和「作品 2」、「5」和「6 前編」和「6 後編」和「7」、本篇与おまけ/総集編），且它们本身不是内容重复时，将每部的代表 gid 按顺序放入 series_groups，并标出简短序号 label（如 \"1\"、\"2\"、\"5\"、\"6前\"、\"6後\"、\"总集\"、\"番外\"）。\n"
        "3. 同一部作品如果有多个重复版本且已放入 merge_groups，series_groups 里只需填该部作品里的任意一个 gid（推荐第一个）即可。"
    )

    user_payload: dict[str, Any] = {
        "author": f"{author_alias} ({author_name})" if author_alias else author_name,
        "galleries": compact,
    }
    if visual_hash_matches:
        user_payload["visual_hash_matches"] = visual_hash_matches[:40]

    async with httpx.AsyncClient(trust_env=False, timeout=180.0) as client:
        resp = await client.post(
            f"{norm_url}/chat/completions",
            headers=_build_ai_headers(api_key),
            json={
                "model": model.strip(),
                "messages": [
                    {"role": "system", "content": system_prompt},
                    {
                        "role": "user",
                        "content": json.dumps(user_payload, ensure_ascii=False),
                    },
                ],
                "temperature": 0.1,
            },
        )
        if resp.status_code != 200:
            raise AIMatcherError(f"AI 请求失败 ({resp.status_code}): {resp.text[:300]}")
        body = resp.json()

    raw_content = (((body.get("choices") or [{}])[0].get("message") or {}).get("content") or "").strip()
    try:
        parsed = _extract_json_object(raw_content)
    except Exception as exc:
        raise AIMatcherError(f"解析 AI 返回 JSON 失败: {exc} | 原始内容: {raw_content[:300]}") from exc

    merge_groups: list[list[int]] = []
    for item in parsed.get("merge_groups") or []:
        if isinstance(item, dict) and isinstance(item.get("gids"), list):
            ids = [int(x) for x in item["gids"] if str(x).isdigit()]
            if len(ids) >= 2:
                merge_groups.append(ids)
        elif isinstance(item, list):
            ids = [int(x) for x in item if str(x).isdigit()]
            if len(ids) >= 2:
                merge_groups.append(ids)

    series_groups: list[dict[str, Any]] = []
    for sg in parsed.get("series_groups") or []:
        if isinstance(sg, dict):
            parts_raw = sg.get("parts") or sg.get("gids") or []
            clean_parts: list[dict[str, Any]] = []
            for p in parts_raw:
                if isinstance(p, dict) and str(p.get("gid", "")).isdigit():
                    clean_parts.append({"gid": int(p["gid"]), "label": str(p.get("label") or "").strip()})
                elif str(p).isdigit():
                    clean_parts.append({"gid": int(p), "label": ""})
            if len(clean_parts) >= 2:
                series_groups.append(
                    {
                        "series_title": str(sg.get("series_title") or "").strip(),
                        "parts": clean_parts,
                    }
                )
        elif isinstance(sg, list):
            ids = [int(x) for x in sg if str(x).isdigit()]
            if len(ids) >= 2:
                series_groups.append(
                    {
                        "series_title": "",
                        "parts": [{"gid": gid_val, "label": str(i + 1)} for i, gid_val in enumerate(ids)],
                    }
                )

    return {
        "summary": str(
            parsed.get("summary")
            or f"AI 合并了 {len(merge_groups)} 组重复版本，识别出 {len(series_groups)} 个系列合集"
        ),
        "merge_groups": merge_groups,
        "series_groups": series_groups,
    }


async def discover_official_links_with_ai(
    *,
    base_url: str,
    api_key: str,
    model: str,
    author_name: str,
    author_alias: str,
    primary_circle: str,
    sample_titles: list[str],
    existing_links: list[dict[str, Any]],
    dlsite_hits: list[dict[str, Any]],
) -> dict[str, Any]:
    norm_url = _normalize_base_url(base_url)
    if not model.strip():
        raise AIMatcherError("请先在「库与 AI 设置」中配置 AI Base URL 和模型名称")

    system_prompt = (
        "你是日本同人漫画作家与社团正版主页检索助手。根据画师英文名、日文名、所属社团以及代表作信息，"
        "整理可确认的官方主页（Pixiv、X/Twitter、FANBOX、Fantia、DLsite 社团/作者主页、FANZA）。\n"
        "请严格返回 JSON：\n"
        "{\n"
        '  "summary": "简述检索到的核心正版发布渠道或社团名",\n'
        '  "links": [\n'
        '    {"platform": "X", "label": "X (@handle)", "url": "https://x.com/handle", "confidence": "high"}\n'
        "  ]\n"
        "}\n"
        "规则：\n"
        "1. 若已有 `dlsite_hits` 或确信某位知名画师/社团的真实官方账号/RG编号/Pixiv用户主页，可高置信度输出具体 URL。\n"
        "2. 绝不凭空编造不存在的数字 ID（如未知的 pixiv user id 或随机 RG 编号）！如果不确定具体主页数字 ID，宁可少输出或不输出低置信 URL，只保留确信主页或精准关键词直达链接。"
    )

    user_payload = {
        "author_name": author_name,
        "author_alias": author_alias,
        "primary_circle": primary_circle,
        "sample_titles": sample_titles[:8],
        "existing_links": [{"label": x.get("label"), "url": x.get("url")} for x in existing_links[:10]],
        "dlsite_probe_hits": dlsite_hits[:6],
    }

    async with httpx.AsyncClient(trust_env=False, timeout=120.0) as client:
        resp = await client.post(
            f"{norm_url}/chat/completions",
            headers=_build_ai_headers(api_key),
            json={
                "model": model.strip(),
                "messages": [
                    {"role": "system", "content": system_prompt},
                    {"role": "user", "content": json.dumps(user_payload, ensure_ascii=False)},
                ],
                "temperature": 0.1,
            },
        )
        if resp.status_code != 200:
            raise AIMatcherError(f"AI 请求失败 ({resp.status_code}): {resp.text[:300]}")
        body = resp.json()

    raw_content = (((body.get("choices") or [{}])[0].get("message") or {}).get("content") or "").strip()
    parsed = _extract_json_object(raw_content)
    cleaned_links: list[dict[str, str]] = []
    for lk in parsed.get("links") or []:
        if not isinstance(lk, dict):
            continue
        url = str(lk.get("url") or "").strip()
        conf = str(lk.get("confidence") or "high").strip().lower()
        if not url.startswith(("http://", "https://")) or conf == "low":
            continue
        cleaned_links.append(
            {
                "platform": str(lk.get("platform") or "").strip(),
                "label": str(lk.get("label") or lk.get("platform") or "官方主页").strip(),
                "url": url,
            }
        )
    return {
        "summary": str(parsed.get("summary") or f"AI 检索到 {len(cleaned_links)} 个正版主页线索"),
        "links": cleaned_links,
    }


async def chat_with_library_ai(
    *,
    base_url: str,
    api_key: str,
    model: str,
    messages: list[dict[str, str]],
    library_context: dict[str, Any],
) -> dict[str, Any]:
    norm_url = _normalize_base_url(base_url)
    if not model.strip():
        raise AIMatcherError("请先在「库与 AI 设置」中配置 AI Base URL 和模型名称")

    system_prompt = (
        "你是用户的个人漫画库 AI 专属管家（接入 EH-Bridge 系统）。"
        "你可以看到用户的作者库、当前焦点作者的作品与系列合集、封面与内页图像哈希对比候选 `visual_hash_matches`，以及当前的追更偏好设置。\n"
        "请用简洁自然的中文回答用户的需求，并尽量返回严格的 JSON 对象（不要用代码块以外多余废话）：\n"
        "{\n"
        '  "reply": "给用户的详细回复，解释发现的作品、重复排查情况、推荐清单或已完成的操作",\n'
        '  "actions": [\n'
        '    {"type": "ai_dedup", "author_id": "artist:..."},\n'
        '    {"type": "ai_check", "author_id": "artist:...", "require_chinese": true, "require_uncensored": true, "auto_push": false, "sync_first": false},\n'
        '    {"type": "batch_cache_zh_uncensored", "author_id": "artist:..."},\n'
        '    {"type": "push_115", "gid": 12345},\n'
        '    {"type": "set_rating", "author_id": "artist:...", "rating": 5},\n'
        '    {"type": "update_ai_chase_settings", "require_chinese": true, "require_uncensored": true, "auto_push_115": false, "sync_before_check": true},\n'
        '    {"type": "ai_official_search", "author_id": "artist:..."},\n'
        '    {"type": "sync_author", "author_id": "artist:...", "max_pages": 5, "incremental": true}\n'
        "  ]\n"
        "}\n"
        "重要规则：\n"
        "1. 仅当用户明确要求执行（如“帮我追更”“推115”“跑一下图像哈希去重”“帮我评5星”“改一下追更偏好”“检索正版主页”）时，才在 `actions` 里填入对应动作；如果只是提问/咨询/探讨，保持 `actions: []`。\n"
        "2. author_id 与 gid 必须严格来自上下文中的真实字段，不要编造不存在的 gid 或 author_id！\n"
        "3. 删除本地作品 (`delete_gallery`) 风险极高，仅在用户明确点名要删某部多余作品时才作为建议项输出 `{\"type\": \"delete_gallery\", \"gid\": 12345, \"title\": \"...\"}`。"
    )

    chat_msgs: list[dict[str, str]] = [
        {"role": "system", "content": system_prompt},
        {"role": "system", "content": f"【当前本地漫画库实时上下文】\n{json.dumps(library_context, ensure_ascii=False)}"},
    ]
    for m in messages[-16:]:
        role = str(m.get("role") or "user").strip().lower()
        if role not in ("user", "assistant"):
            role = "user"
        content = str(m.get("content") or "").strip()
        if content:
            chat_msgs.append({"role": role, "content": content})

    async with httpx.AsyncClient(trust_env=False, timeout=180.0) as client:
        resp = await client.post(
            f"{norm_url}/chat/completions",
            headers=_build_ai_headers(api_key),
            json={
                "model": model.strip(),
                "messages": chat_msgs,
                "temperature": 0.25,
            },
        )
        if resp.status_code != 200:
            raise AIMatcherError(f"AI 请求失败 ({resp.status_code}): {resp.text[:300]}")
        body = resp.json()

    raw_content = (((body.get("choices") or [{}])[0].get("message") or {}).get("content") or "").strip()
    cleaned = re.sub(r"<think>[\s\S]*?</think>", "", raw_content, flags=re.IGNORECASE).strip()
    try:
        parsed = _extract_json_object(cleaned)
        reply = str(parsed.get("reply") or cleaned).strip()
        raw_actions = parsed.get("actions") if isinstance(parsed.get("actions"), list) else []
        actions = [a for a in raw_actions if isinstance(a, dict) and a.get("type")]
        return {"reply": reply, "actions": actions}
    except Exception:
        # Graceful fallback if a local model answers directly in natural prose
        return {"reply": cleaned or "AI 未返回内容", "actions": []}
