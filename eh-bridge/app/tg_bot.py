from __future__ import annotations

import asyncio
import logging

import httpx

from .config import Settings
from .db import GalleryDatabase
from .ehentai import GALLERY_URL_RE
from .service import process_gallery_push

logger = logging.getLogger("eh-bridge.tg")


async def _send_tg_message(
    client: httpx.AsyncClient,
    bot_token: str,
    chat_id: int,
    text: str,
    reply_to_message_id: int | None = None,
) -> None:
    payload: dict[str, object] = {"chat_id": chat_id, "text": text}
    if reply_to_message_id is not None:
        payload["reply_to_message_id"] = reply_to_message_id
    try:
        await client.post(f"https://api.telegram.org/bot{bot_token}/sendMessage", json=payload)
    except Exception as exc:
        logger.warning("Telegram 回复失败: %s", exc)


async def run_telegram_polling(settings: Settings, db: GalleryDatabase) -> None:
    bot_token = settings.tg_bot_token
    if not bot_token:
        return

    offset = 0
    logger.info("Telegram Bot Polling 已启动")
    async with httpx.AsyncClient(proxy=settings.proxy_url, timeout=40.0) as client:
        while True:
            try:
                resp = await client.get(
                    f"https://api.telegram.org/bot{bot_token}/getUpdates",
                    params={"timeout": 30, "offset": offset},
                )
                resp.raise_for_status()
                updates = resp.json().get("result") or []
                for upd in updates:
                    offset = max(offset, int(upd["update_id"]) + 1)
                    msg = upd.get("message") or {}
                    text = msg.get("text") or msg.get("caption") or ""
                    user_id = (msg.get("from") or {}).get("id")
                    chat_id = (msg.get("chat") or {}).get("id")
                    msg_id = msg.get("message_id")
                    if not chat_id or not text:
                        continue
                    if settings.tg_allowed_user_ids and user_id not in settings.tg_allowed_user_ids:
                        continue
                    if not GALLERY_URL_RE.search(text):
                        continue
                    try:
                        res = await process_gallery_push(text=text, settings=settings, db=db)
                        await _send_tg_message(client, bot_token, chat_id, res["message"], msg_id)
                    except Exception as exc:
                        await _send_tg_message(client, bot_token, chat_id, f"❌ 处理失败：{exc}", msg_id)
            except asyncio.CancelledError:
                raise
            except Exception as exc:
                logger.warning("Telegram Polling 异常: %s", exc)
                await asyncio.sleep(5)
