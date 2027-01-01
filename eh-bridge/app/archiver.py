from __future__ import annotations

import logging
import os
import re
import shutil
import subprocess
import tempfile
import zipfile
from pathlib import Path
from typing import Any

from .ehentai import sanitize_filename

logger = logging.getLogger("eh-bridge.archiver")

ARCHIVE_EXTS = {".zip", ".cbz", ".rar", ".7z", ".tar"}
IMAGE_EXTS = {".jpg", ".jpeg", ".png", ".webp", ".gif", ".avif", ".bmp"}


def natural_sort_key(text: str) -> list[int | str]:
    return [int(tok) if tok.isdigit() else tok.lower() for tok in re.split(r"(\d+)", text)]


def decode_zip_filename(info: zipfile.ZipInfo) -> str:
    name = info.filename
    if info.flag_bits & 0x800:
        return name
    try:
        raw = name.encode("cp437")
    except UnicodeEncodeError:
        return name
    for enc in ("utf-8", "cp932", "gb18030"):
        try:
            return raw.decode(enc)
        except UnicodeDecodeError:
            continue
    return name


def _extract_zip_clean(archive_path: Path, dest_dir: Path) -> None:
    with zipfile.ZipFile(archive_path, "r") as zf:
        for info in zf.infolist():
            decoded = decode_zip_filename(info).replace("\\", "/").lstrip("/")
            if not decoded or ".." in decoded.split("/"):
                continue
            target = dest_dir / decoded
            if info.is_dir() or decoded.endswith("/"):
                target.mkdir(parents=True, exist_ok=True)
            else:
                target.parent.mkdir(parents=True, exist_ok=True)
                with zf.open(info, "r") as src, open(target, "wb") as dst:
                    shutil.copyfileobj(src, dst, length=256 * 1024)


def _extract_with_7z_or_bsdtar(archive_path: Path, dest_dir: Path) -> None:
    seven_z = shutil.which("7z") or shutil.which("7zz")
    if seven_z:
        proc = subprocess.run(
            [seven_z, "x", "-y", f"-o{dest_dir}", str(archive_path)],
            capture_output=True,
            text=True,
            timeout=300,
        )
        if proc.returncode == 0:
            return
    bsdtar = shutil.which("bsdtar")
    if bsdtar:
        proc = subprocess.run(
            [bsdtar, "-xf", str(archive_path), "-C", str(dest_dir)],
            capture_output=True,
            text=True,
            timeout=300,
        )
        if proc.returncode == 0:
            return
    raise RuntimeError(f"解压失败，不支持的压缩包或文件损坏: {archive_path.name}")


def extract_archive_to_dir(archive_path: Path, dest_dir: Path) -> None:
    dest_dir.mkdir(parents=True, exist_ok=True)
    ext = archive_path.suffix.lower()
    if ext in (".zip", ".cbz"):
        try:
            _extract_zip_clean(archive_path, dest_dir)
            return
        except Exception as exc:
            logger.warning("zipfile 解压回退 7z (%s): %s", archive_path.name, exc)
    _extract_with_7z_or_bsdtar(archive_path, dest_dir)


def _flatten_extracted_dir(root_dir: Path) -> None:
    # Remove macOS __MACOSX junk first
    macosx = root_dir / "__MACOSX"
    if macosx.exists():
        shutil.rmtree(macosx, ignore_errors=True)

    # Unwrap nested single subdirectories until we reach image files
    for _ in range(4):
        entries = [p for p in root_dir.iterdir() if not p.name.startswith(".")]
        if len(entries) == 1 and entries[0].is_dir():
            inner = entries[0]
            for child in list(inner.iterdir()):
                target = root_dir / child.name
                if target.exists():
                    target = root_dir / f"_{child.name}"
                shutil.move(str(child), str(target))
            shutil.rmtree(inner, ignore_errors=True)
        else:
            break


def count_images_in_dir(folder: Path) -> int:
    if not folder.is_dir():
        return 0
    return sum(1 for p in folder.rglob("*") if p.is_file() and p.suffix.lower() in IMAGE_EXTS)


def dir_has_archives_or_images(folder: Path) -> bool:
    if not folder.is_dir():
        return False
    for p in folder.rglob("*"):
        if p.is_file() and p.suffix.lower() in (IMAGE_EXTS | ARCHIVE_EXTS):
            return True
    return False


def list_local_manga_pages(local_path: str | Path) -> list[Path]:
    root = Path(local_path)
    if not root.is_dir():
        return []
    pages = [
        p
        for p in root.rglob("*")
        if p.is_file() and p.suffix.lower() in IMAGE_EXTS and p.name.lower() != "cover.jpg"
    ]
    if not pages and (root / "cover.jpg").is_file():
        pages = [root / "cover.jpg"]
    pages.sort(key=lambda p: natural_sort_key(str(p.relative_to(root))))
    return pages


def delete_local_manga_pages(local_path: str | Path, targets: list[str]) -> dict[str, Any]:
    root = Path(local_path).resolve()
    if not root.is_dir():
        raise RuntimeError(f"漫画本地目录不存在: {local_path}")

    existing_pages = list_local_manga_pages(root)
    rel_map: dict[str, Path] = {}
    name_map: dict[str, Path] = {}
    for p in existing_pages:
        rel = str(p.relative_to(root)).replace("\\", "/")
        rel_map[rel] = p
        name_map.setdefault(p.name, p)

    deleted_names: list[str] = []
    seen_paths: set[Path] = set()
    for raw_target in targets:
        cleaned = str(raw_target or "").strip().replace("\\", "/").lstrip("/")
        if not cleaned or ".." in cleaned.split("/"):
            continue
        candidate = rel_map.get(cleaned) or name_map.get(Path(cleaned).name)
        if not candidate:
            continue
        resolved = candidate.resolve()
        try:
            resolved.relative_to(root)
        except ValueError:
            continue
        if resolved in seen_paths or resolved.suffix.lower() not in IMAGE_EXTS:
            continue
        if resolved.is_file():
            resolved.unlink()
            seen_paths.add(resolved)
            deleted_names.append(str(candidate.relative_to(root)).replace("\\", "/"))

    remaining = list_local_manga_pages(root)
    return {
        "deleted_count": len(deleted_names),
        "deleted": deleted_names,
        "remaining": remaining,
    }


def _normalize_match_str(s: str) -> str:
    return re.sub(r"[\s\[\]\(\)（）【】\-_~!@#$%^&*+=,.;:'\"<>?/\\|〜～・:：]+", "", (s or "").lower())


def _strip_leading_bracket_norm(s: str) -> str:
    stripped = re.sub(r"^\s*(?:\([^)]+\)\s*)?(?:\[[^\]]+\]\s*)+", "", s or "")
    return _normalize_match_str(stripped)


def _extract_num_tokens(s: str) -> tuple[str, ...]:
    return tuple(re.findall(r"\d+|前編|前篇|後編|後篇|上|中|下", (s or "").lower()))


def compute_image_dhash(img_bytes: bytes) -> str:
    """Compute a 64-bit grayscale difference hash (16 hex chars) for perceptual deduplication."""
    if not img_bytes:
        return ""
    try:
        from io import BytesIO
        from PIL import Image, ImageOps

        with Image.open(BytesIO(img_bytes)) as img:
            gray = ImageOps.exif_transpose(img).convert("L").resize((9, 8), Image.Resampling.LANCZOS)
            pixels = list(gray.getdata())
        bits = 0
        for row in range(8):
            row_start = row * 9
            for col in range(8):
                bits = (bits << 1) | (1 if pixels[row_start + col] > pixels[row_start + col + 1] else 0)
        return f"{bits:016x}"
    except Exception:
        return ""


def _compute_file_dhash_and_blank(image_path: Path) -> tuple[str, bool]:
    try:
        from PIL import Image, ImageOps

        with Image.open(image_path) as img:
            gray = ImageOps.exif_transpose(img).convert("L")
            lo, hi = gray.getextrema()
            small = gray.resize((9, 8), Image.Resampling.LANCZOS)
            pixels = list(small.getdata())
        bits = 0
        for row in range(8):
            row_start = row * 9
            for col in range(8):
                bits = (bits << 1) | (1 if pixels[row_start + col] > pixels[row_start + col + 1] else 0)
        dh = f"{bits:016x}"
        # Solid white/black filler pages or near-empty spacers have narrow extrema or uniform diffs
        is_blank = (hi - lo) < 24 or dh in ("0000000000000000", "ffffffffffffffff")
        return dh, is_blank
    except Exception:
        return "", True


def sample_gallery_page_hashes(local_dir: str | Path, *, front_count: int = 10) -> dict[str, Any]:
    """
    Sample front pages + middle/end pages of a cached gallery and compute 64-bit dHashes
    so page-level overlaps (e.g. duplicate front pages or identical anthology stories)
    can be detected and inspected by AI.
    """
    pages = list_local_manga_pages(local_dir)
    if not pages:
        return {"total_pages": 0, "samples": []}

    indices: list[int] = list(range(min(front_count, len(pages))))
    for extra in (len(pages) // 2, len(pages) - 2):
        if 0 <= extra < len(pages) and extra not in indices:
            indices.append(extra)

    samples: list[dict[str, Any]] = []
    for idx in indices:
        dh, is_blank = _compute_file_dhash_and_blank(pages[idx])
        if dh:
            samples.append({"idx": idx, "dhash": dh, "blank": is_blank})
    return {"total_pages": len(pages), "samples": samples}


def generate_thumbnail_jpeg_bytes(image_path: str | Path, max_width: int = 260) -> bytes | None:
    """Downscale a manga page cleanly to JPEG thumbnail bytes to cut mobile LAN & decode heat."""
    p = Path(image_path)
    if not p.is_file():
        return None
    target_w = max(80, min(800, int(max_width)))
    try:
        from io import BytesIO
        from PIL import Image, ImageOps

        with Image.open(p) as img:
            img = ImageOps.exif_transpose(img)
            if img.mode not in ("RGB", "L"):
                img = img.convert("RGB")
            elif img.mode == "L":
                img = img.convert("RGB")
            w, h = img.size
            if w > target_w:
                new_h = max(1, int(round(h * (target_w / float(w)))))
                img = img.resize((target_w, new_h), Image.Resampling.LANCZOS)
            buf = BytesIO()
            img.save(buf, format="JPEG", quality=78, optimize=True)
            return buf.getvalue()
    except Exception:
        return None


def find_matching_cache_entry(
    cache_dir: Path,
    *,
    torrent_name: str = "",
    title_jpn: str = "",
    title: str = "",
    gid: int = 0,
) -> Path | None:
    try:
        if not cache_dir.is_dir():
            return None
        entries = list(cache_dir.iterdir())
    except OSError as exc:
        logger.warning("读取暂存目录异常 (%s): %s", cache_dir, exc)
        return None
    if not entries:
        return None

    # 1. Exact torrent_name match
    if torrent_name:
        exact = cache_dir / torrent_name
        if exact.exists():
            return exact
        stem = Path(torrent_name).stem
        for e in entries:
            e_stem = e.name[:-4] if (e.is_dir() and e.name.lower().endswith(".zip")) else e.stem
            if e.name == torrent_name or e.stem == stem or e_stem == stem:
                return e

    # 2. GID marker match (when folder/archive includes [gid])
    if gid > 0:
        gid_s = str(gid)
        for e in entries:
            if gid_s in e.name:
                return e

    # 3. Exact normalized torrent stem match (ignores minor punctuation differences)
    if torrent_name:
        t_stem = Path(torrent_name).stem
        t_norm = _normalize_match_str(t_stem)
        if len(t_norm) >= 6:
            for e in entries:
                e_raw = e.name[:-4] if (e.is_dir() and e.name.lower().endswith(".zip")) else e.stem
                if _normalize_match_str(e_raw) == t_norm:
                    return e

    # 4. Core title match AFTER stripping leading [Circle (Author)] bracket so works in the same series don't cross-match!
    raw_candidates = [
        Path(torrent_name).stem if torrent_name else "",
        title_jpn,
        title,
    ]
    core_candidates: list[tuple[str, tuple[str, ...]]] = []
    for rc in raw_candidates:
        if not rc:
            continue
        core = _strip_leading_bracket_norm(rc)
        if len(core) >= 6:
            core_candidates.append((core, _extract_num_tokens(rc)))

    for e in entries:
        e_raw = e.name[:-4] if (e.is_dir() and e.name.lower().endswith(".zip")) else e.stem
        e_core = _strip_leading_bracket_norm(e_raw)
        if len(e_core) < 6:
            continue
        e_nums = _extract_num_tokens(e_raw)
        for c_core, c_nums in core_candidates:
            if e_core == c_core:
                return e
            # Require sequence/chapter tokens to match and similar length before substring fallback
            if (e_core in c_core or c_core in e_core) and (not e_nums or not c_nums or e_nums == c_nums):
                ratio = min(len(e_core), len(c_core)) / max(len(e_core), len(c_core))
                if ratio >= 0.72:
                    return e

    return None


def _stage_and_extract_single_archive(archive_file: Path, dest_dir: Path, tmp_parent: Path) -> None:
    local_arc = tmp_parent / f"_arc_{os.getpid()}_{archive_file.stat().st_size}{archive_file.suffix.lower()}"
    try:
        shutil.copy2(archive_file, local_arc)
        extract_archive_to_dir(local_arc, dest_dir)
    finally:
        if local_arc.exists():
            local_arc.unlink(missing_ok=True)


def archive_entry_to_library(
    *,
    source_entry: Path,
    library_root: Path,
    author_folder_name: str,
    work_folder_name: str,
    staging_root: Path | None = None,
    metadata_dir: Path | None = None,
    remove_local_source: bool = False,
) -> dict[str, Any]:
    safe_author = sanitize_filename(author_folder_name, fallback="未分类作者", max_len=60)
    safe_work = sanitize_filename(work_folder_name, fallback=source_entry.stem, max_len=90)
    final_dir = library_root / safe_author / safe_work

    library_root.mkdir(parents=True, exist_ok=True)
    # Default staging to SSD staging_root (/vol2 -> /data/tmp_extract) when provided
    tmp_parent = staging_root if staging_root is not None else (library_root / ".tmp_extract")
    tmp_parent.mkdir(parents=True, exist_ok=True)
    staging_dir = Path(tempfile.mkdtemp(prefix="eh_", dir=str(tmp_parent)))

    try:
        if source_entry.is_file() and source_entry.suffix.lower() in ARCHIVE_EXTS:
            _stage_and_extract_single_archive(source_entry, staging_dir, tmp_parent)
        elif source_entry.is_dir():
            # 115 offline wraps single-file .zip torrents inside a directory named xxx.zip/xxx.zip
            inner_files = [p for p in sorted(source_entry.rglob("*")) if p.is_file() and not p.name.startswith(".")]
            for fpath in inner_files:
                if fpath.suffix.lower() in ARCHIVE_EXTS:
                    sub_dest = staging_dir / fpath.stem if len(inner_files) > 1 else staging_dir
                    _stage_and_extract_single_archive(fpath, sub_dest, tmp_parent)
                else:
                    rel = fpath.relative_to(source_entry)
                    dst = staging_dir / rel
                    dst.parent.mkdir(parents=True, exist_ok=True)
                    shutil.copy2(fpath, dst)
        else:
            raise RuntimeError(f"暂不支持归档的文件类型: {source_entry.name}")

        # Handle nested archives inside an outer archive (up to 1 level)
        nested_archives = [
            p for p in list(staging_dir.rglob("*")) if p.is_file() and p.suffix.lower() in ARCHIVE_EXTS
        ]
        for narc in nested_archives:
            sub_out = narc.parent / f"_{narc.stem}"
            extract_archive_to_dir(narc, sub_out)
            narc.unlink(missing_ok=True)

        _flatten_extracted_dir(staging_dir)
        img_count = count_images_in_dir(staging_dir)
        if img_count == 0:
            raise RuntimeError(f"解压后未发现图片文件: {source_entry.name}")

        # Copy metadata.json, ComicInfo.xml, cover.jpg into the archived folder
        if metadata_dir and metadata_dir.is_dir():
            for fname in ("metadata.json", "ComicInfo.xml", "cover.jpg"):
                mfile = metadata_dir / fname
                if mfile.is_file() and not (staging_dir / fname).exists():
                    shutil.copy2(mfile, staging_dir / fname)

        final_dir.parent.mkdir(parents=True, exist_ok=True)
        if final_dir.exists():
            shutil.rmtree(final_dir)
        shutil.move(str(staging_dir), str(final_dir))
    finally:
        if staging_dir.exists():
            shutil.rmtree(staging_dir, ignore_errors=True)

    if remove_local_source:
        try:
            if source_entry.is_dir():
                shutil.rmtree(source_entry, ignore_errors=True)
            elif source_entry.exists():
                source_entry.unlink(missing_ok=True)
        except Exception as exc:
            logger.warning("清理暂存源文件失败 (%s): %s", source_entry, exc)

    return {
        "local_path": str(final_dir),
        "image_count": img_count,
    }
