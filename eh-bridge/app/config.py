from __future__ import annotations

import os
from dataclasses import dataclass
from pathlib import Path


@dataclass(frozen=True)
class Settings:
    api_token: str
    proxy_url: str | None
    eh_domain_fronting: bool
    eh_tracker_url: str | None
    qb_url: str | None
    qb_user: str
    qb_pass: str
    qb_save_root: str
    data_dir: Path
    cache_115_dir: str
    library_dir: str
    auto_archive: bool
    delete_after_archive: bool
    cloud115_cookie: str
    cloud115_target_cid: str
    cloud115_folder_name: str
    host_refresh_url: str | None
    host_refresh_token: str
    rclone_rc_url: str | None
    ai_base_url: str
    ai_api_key: str
    ai_model: str
    tg_bot_token: str | None
    tg_allowed_user_ids: frozenset[int]

    @property
    def db_path(self) -> Path:
        return self.data_dir / "eh_bridge.db"

    @property
    def metadata_dir(self) -> Path:
        return self.data_dir / "metadata"

    @property
    def covers_dir(self) -> Path:
        return self.data_dir / "covers"


def _parse_allowed_user_ids(raw: str | None) -> frozenset[int]:
    if not raw:
        return frozenset()
    ids: set[int] = set()
    for part in raw.split(","):
        cleaned = part.strip()
        if cleaned.lstrip("-").isdigit():
            ids.add(int(cleaned))
    return frozenset(ids)


def _env_bool(name: str, default: bool = True) -> bool:
    raw = os.getenv(name)
    if raw is None or not raw.strip():
        return default
    return raw.strip().lower() not in ("0", "false", "no", "off")


def load_settings() -> Settings:
    return Settings(
        api_token=os.getenv("API_TOKEN", "").strip(),
        proxy_url=os.getenv("PROXY_URL", "").strip() or None,
        eh_domain_fronting=_env_bool("EH_DOMAIN_FRONTING", True),
        eh_tracker_url=os.getenv("EH_TRACKER_URL", "").strip() or None,
        qb_url=os.getenv("QB_URL", "").strip().rstrip("/") or None,
        qb_user=os.getenv("QB_USER", "").strip(),
        qb_pass=os.getenv("QB_PASS", ""),
        qb_save_root=os.getenv("QB_SAVE_ROOT", "/downloads/eh").strip() or "/downloads/eh",
        data_dir=Path(os.getenv("DATA_DIR", "/data")).resolve(),
        cache_115_dir=os.getenv("CACHE_115_DIR", "/mnt/115/comics").strip() or "/mnt/115/comics",
        library_dir=os.getenv("LIBRARY_DIR", "/mnt/library/comics").strip() or "/mnt/library/comics",
        auto_archive=_env_bool("AUTO_ARCHIVE", True),
        delete_after_archive=_env_bool("DELETE_AFTER_ARCHIVE", True),
        cloud115_cookie=os.getenv("CLOUD115_COOKIE", "").strip(),
        cloud115_target_cid=os.getenv("CLOUD115_TARGET_CID", "").strip(),
        cloud115_folder_name=os.getenv("CLOUD115_FOLDER_NAME", "漫画").strip() or "漫画",
        host_refresh_url=os.getenv("HOST_REFRESH_URL", "").strip().rstrip("/") or None,
        host_refresh_token=os.getenv("HOST_REFRESH_TOKEN", "").strip(),
        rclone_rc_url=os.getenv("RCLONE_RC_URL", "").strip().rstrip("/") or None,
        ai_base_url=os.getenv("AI_BASE_URL", "").strip().rstrip("/"),
        ai_api_key=os.getenv("AI_API_KEY", "").strip(),
        ai_model=os.getenv("AI_MODEL", "").strip(),
        tg_bot_token=os.getenv("TG_BOT_TOKEN", "").strip() or None,
        tg_allowed_user_ids=_parse_allowed_user_ids(os.getenv("TG_ALLOWED_USER_ID")),
    )
