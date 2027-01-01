from __future__ import annotations

import asyncio
import logging
import re
from typing import Any

import httpx

logger = logging.getLogger("eh-bridge.115")

_DELETE_115_LOCK = asyncio.Lock()

UA = (
    "Mozilla/5.0 (Windows NT 10.0; Win64; x64) "
    "AppleWebKit/537.36 (KHTML, like Gecko) Chrome/131.0.0.0 Safari/537.36"
)


class Cloud115Error(RuntimeError):
    pass


def _extract_uid_from_cookie(cookie: str) -> str:
    m = re.search(r"(?:^|;\s*)UID=([^;_]+)", cookie or "")
    return m.group(1).strip() if m else ""


def _headers(cookie: str, form: bool = False) -> dict[str, str]:
    h = {
        "Cookie": cookie,
        "User-Agent": UA,
        "Referer": "https://115.com/",
        "Origin": "https://115.com",
    }
    if form:
        h["Content-Type"] = "application/x-www-form-urlencoded; charset=UTF-8"
    return h


async def ensure_target_folder(
    cookie: str,
    *,
    folder_name: str = "漫画",
    preferred_cid: str = "",
) -> str:
    if not cookie.strip():
        raise Cloud115Error("未配置 115 Cookie")

    async with httpx.AsyncClient(trust_env=False, timeout=15.0) as client:
        resp = await client.get(
            "https://webapi.115.com/files",
            params={"aid": 1, "cid": 0, "offset": 0, "limit": 100, "show_dir": 1},
            headers=_headers(cookie),
        )
        data = resp.json()
        if not data.get("state"):
            raise Cloud115Error(f"读取 115 目录失败: {data.get('error') or data}")

        dirs = [x for x in (data.get("data") or []) if not x.get("fid")]
        if preferred_cid:
            for d in dirs:
                if str(d.get("cid")) == str(preferred_cid):
                    return str(preferred_cid)
        for d in dirs:
            if str(d.get("n") or "").strip() == folder_name:
                return str(d["cid"])

        create_resp = await client.post(
            "https://webapi.115.com/files/add",
            headers=_headers(cookie, form=True),
            data={"pid": "0", "cname": folder_name},
        )
        cdata = create_resp.json()
        if cdata.get("state") and cdata.get("cid"):
            return str(cdata["cid"])
        if preferred_cid:
            return preferred_cid
        raise Cloud115Error(f"创建 115「{folder_name}」目录失败: {cdata}")


async def _fetch_offline_sign(client: httpx.AsyncClient, cookie: str) -> tuple[str, str]:
    resp = await client.get("https://115.com/?ct=offline&ac=space", headers=_headers(cookie))
    data = resp.json()
    if not data.get("state") or not data.get("sign"):
        raise Cloud115Error(f"获取 115 离线签名失败 (Cookie 可能已失效): {data}")
    return str(data["sign"]), str(data["time"])


async def fetch_offline_tasks_by_hash(cookie: str, max_pages: int = 3) -> dict[str, dict[str, Any]]:
    if not cookie.strip():
        return {}
    by_hash: dict[str, dict[str, Any]] = {}
    async with httpx.AsyncClient(trust_env=False, timeout=15.0) as client:
        for page in range(1, max_pages + 1):
            resp = await client.post(
                "https://lixian.115.com/web/lixian/?ct=lixian&ac=task_lists",
                headers=_headers(cookie, form=True),
                data={"page": str(page)},
            )
            data = resp.json()
            if not data.get("state"):
                break
            tasks = data.get("tasks") or []
            for t in tasks:
                ih = str(t.get("info_hash") or "").strip().lower()
                if ih and ih not in by_hash:
                    by_hash[ih] = t
            page_count = int(data.get("page_count") or 1)
            if page >= page_count or not tasks:
                break
    return by_hash


async def move_115_file(cookie: str, file_id: str, target_cid: str) -> bool:
    if not cookie.strip() or not file_id or not target_cid:
        return False
    async with httpx.AsyncClient(trust_env=False, timeout=15.0) as client:
        resp = await client.post(
            "https://webapi.115.com/files/move",
            headers=_headers(cookie, form=True),
            data={"pid": str(target_cid), "fid[0]": str(file_id), "move_prohibit": "0"},
        )
        data = resp.json()
        return bool(data.get("state"))


async def delete_115_file(cookie: str, parent_cid: str, file_id: str) -> bool:
    if not cookie.strip() or not file_id:
        return False
    async with _DELETE_115_LOCK:
        async with httpx.AsyncClient(trust_env=False, timeout=15.0) as client:
            payload: dict[str, str] = {"fid[0]": str(file_id), "ignore_warn": "1"}
            if parent_cid:
                payload["pid"] = str(parent_cid)

            for attempt in range(8):
                try:
                    resp = await client.post(
                        "https://webapi.115.com/rb/delete",
                        headers=_headers(cookie, form=True),
                        data=payload,
                    )
                    data = resp.json()
                    if data.get("state"):
                        await asyncio.sleep(2.0)
                        return True
                    errno = str(data.get("errno") or "")
                    # 990009 = "操作尚未执行完成，请稍后再试" (115 async delete queue still busy)
                    if errno == "990009" and attempt < 7:
                        await asyncio.sleep(2.5 + attempt * 1.0)
                        continue
                    # 231011 = already deleted
                    if errno == "231011":
                        return True
                    if "pid" in payload and attempt == 0:
                        payload.pop("pid", None)
                        continue
                    logger.warning(
                        "115 删除源文件未成功 (fid=%s, errno=%s): %s",
                        file_id,
                        errno,
                        data,
                    )
                    return False
                except Exception as exc:
                    logger.warning("115 删除源文件请求异常 (fid=%s): %s", file_id, exc)
                    if attempt < 7:
                        await asyncio.sleep(1.5)
            return False


async def list_115_folder_files(cookie: str, cid: str) -> list[dict[str, Any]]:
    if not cookie.strip() or not cid:
        return []
    async with httpx.AsyncClient(trust_env=False, timeout=15.0) as client:
        resp = await client.get(
            "https://webapi.115.com/files",
            params={"aid": 1, "cid": cid, "offset": 0, "limit": 200, "show_dir": 1},
            headers=_headers(cookie),
        )
        data = resp.json()
        if not data.get("state"):
            return []
        return list(data.get("data") or [])


async def add_offline_magnet(
    cookie: str,
    *,
    torrent_hash: str,
    target_cid: str,
) -> dict[str, Any]:
    if not cookie.strip():
        raise Cloud115Error("未配置 115 Cookie，请在设置中填入或确认已同步")
    clean_hash = torrent_hash.strip().lower()
    if not clean_hash:
        raise Cloud115Error("该画廊没有可用的种子 Hash")

    magnet = f"magnet:?xt=urn:btih:{clean_hash}"
    uid = _extract_uid_from_cookie(cookie)

    async with httpx.AsyncClient(trust_env=False, timeout=18.0) as client:
        sign, ts = await _fetch_offline_sign(client, cookie)
        resp = await client.post(
            "https://115.com/web/lixian/?ct=lixian&ac=add_task_url",
            headers=_headers(cookie, form=True),
            data={
                "url": magnet,
                "savepath": "",
                "wp_path_id": str(target_cid),
                "uid": uid,
                "sign": sign,
                "time": ts,
            },
        )
        data = resp.json()

    already_exists = data.get("errcode") == 10008
    ok = bool(data.get("state")) or already_exists
    if not ok:
        raise Cloud115Error(data.get("error_msg") or f"115 离线提交失败: {data}")

    # Check immediate status (115 often finishes cached torrents instantly!)
    tasks = await fetch_offline_tasks_by_hash(cookie, max_pages=3)
    task = tasks.get(clean_hash)
    moved = False
    if already_exists and task and task.get("file_id"):
        if str(task.get("wp_path_id") or "") != str(target_cid):
            moved = await move_115_file(cookie, str(task["file_id"]), str(target_cid))

    return {
        "ok": True,
        "already_exists": already_exists,
        "moved_to_target": moved,
        "info_hash": clean_hash,
        "task": task,
    }


async def refresh_feiniu_115_mount(
    *,
    host_refresh_url: str | None,
    host_refresh_token: str,
    rclone_rc_url: str | None,
    folder_name: str = "漫画",
) -> dict[str, Any]:
    result: dict[str, Any] = {"host_refresh": False, "rclone_refresh": False}
    async with httpx.AsyncClient(trust_env=False, timeout=65.0) as client:
        if host_refresh_url and host_refresh_token:
            try:
                r = await client.post(
                    f"{host_refresh_url.rstrip('/')}/refresh115",
                    headers={"Content-Type": "application/json", "X-Token": host_refresh_token},
                    content=b"{}",
                )
                result["host_refresh"] = r.status_code == 200
                await asyncio.sleep(1.5)
            except Exception as exc:
                logger.warning("refresh115 调用失败: %s", exc)

        if rclone_rc_url:
            for dir_arg in (folder_name, ""):
                try:
                    data_payload = {"recursive": "true"}
                    if dir_arg:
                        data_payload["dir"] = dir_arg
                    r2 = await client.post(
                        f"{rclone_rc_url.rstrip('/')}/vfs/refresh",
                        headers={"Content-Type": "application/x-www-form-urlencoded"},
                        data=data_payload,
                        timeout=20.0,
                    )
                    if r2.status_code == 200:
                        result["rclone_refresh"] = True
                        break
                except Exception as exc:
                    logger.warning("rclone vfs/refresh 调用失败: %s", exc)
    return result
