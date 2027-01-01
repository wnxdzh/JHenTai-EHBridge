from __future__ import annotations

import posixpath
from typing import Any

import httpx


class QBittorrentError(RuntimeError):
    pass


async def push_to_qbittorrent(
    *,
    qb_url: str,
    qb_user: str,
    qb_pass: str,
    save_root: str,
    category_subdir: str,
    category: str,
    gid: int,
    torrent_info: dict[str, Any],
    torrent_bytes: bytes | None,
    eh_tracker_url: str | None = None,
) -> dict[str, Any]:
    torrent_hash = str(torrent_info["hash"]).lower()
    save_path = posixpath.join(save_root.rstrip("/") or "/downloads/eh", category_subdir)
    tags = ",".join(t for t in ("ehentai", category.strip()) if t)

    async with httpx.AsyncClient(timeout=20.0) as client:
        if qb_user or qb_pass:
            login_resp = await client.post(
                f"{qb_url}/api/v2/auth/login",
                data={"username": qb_user, "password": qb_pass},
            )
            if login_resp.status_code != 200 or login_resp.text.strip() != "Ok.":
                raise QBittorrentError(f"qBittorrent 登录失败: {login_resp.status_code} {login_resp.text}")

        data = {
            "savepath": save_path,
            "tags": tags,
        }

        if torrent_bytes:
            add_resp = await client.post(
                f"{qb_url}/api/v2/torrents/add",
                data=data,
                files={"torrents": (f"{gid}_{torrent_hash}.torrent", torrent_bytes, "application/x-bittorrent")},
            )
            method_used = "torrent"
        else:
            magnet = f"magnet:?xt=urn:btih:{torrent_hash}"
            add_resp = await client.post(
                f"{qb_url}/api/v2/torrents/add",
                data={**data, "urls": magnet},
            )
            method_used = "magnet"

        if add_resp.status_code != 200 or "Fails." in add_resp.text:
            raise QBittorrentError(f"qBittorrent 添加种子失败: {add_resp.status_code} {add_resp.text}")

        tracker_added = False
        if eh_tracker_url:
            tr_resp = await client.post(
                f"{qb_url}/api/v2/torrents/addTrackers",
                data={"hash": torrent_hash, "urls": eh_tracker_url},
            )
            tracker_added = tr_resp.status_code == 200

    return {
        "method": method_used,
        "hash": torrent_hash,
        "save_path": save_path,
        "tracker_added": tracker_added,
    }
