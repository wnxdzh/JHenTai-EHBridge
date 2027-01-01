from __future__ import annotations

import json
import sys
import tempfile
import unittest
import zipfile
from pathlib import Path
from unittest.mock import AsyncMock, patch

from fastapi.testclient import TestClient

sys.path.insert(0, str(Path(__file__).resolve().parents[1]))

from app.archiver import archive_entry_to_library
from app.config import Settings
from app.work_organizer import organize_author_series, organize_author_works
from app.ehentai import (
    build_category_subdir,
    detect_uncensored_type,
    extract_candidate_authors,
    extract_gallery_id_token,
    extract_jp_creator_alias,
    is_chinese_gallery,
    parse_tags,
)
from app.main import create_app


def _make_settings(tmpdir: Path, cache_dir: Path, lib_dir: Path) -> Settings:
    return Settings(
        api_token="secret123",
        proxy_url=None,
        eh_domain_fronting=True,
        eh_tracker_url=None,
        qb_url=None,
        qb_user="",
        qb_pass="",
        qb_save_root="/vol1/1000/漫画",
        data_dir=tmpdir,
        cache_115_dir=str(cache_dir),
        library_dir=str(lib_dir),
        auto_archive=True,
        delete_after_archive=True,
        cloud115_cookie="UID=12345_R1_1; CID=abc; SEID=def",
        cloud115_target_cid="999888",
        cloud115_folder_name="漫画",
        host_refresh_url=None,
        host_refresh_token="",
        rclone_rc_url=None,
        ai_base_url="",
        ai_api_key="",
        ai_model="",
        tg_bot_token=None,
        tg_allowed_user_ids=frozenset(),
    )


class TestEhAuthorLibrary(unittest.TestCase):
    def test_extract_and_tags_helpers(self) -> None:
        gid, token = extract_gallery_id_token("分享给你 [Coser] 测试本子 https://exhentai.org/g/123456/a1b2c3d4e5/ 快看")
        self.assertEqual(gid, 123456)
        self.assertEqual(token, "a1b2c3d4e5")

        parsed = parse_tags(["cosplayer:yuzu", "character:rem", "artist:foo", "language:chinese", "unknown_tag"])
        self.assertEqual(parsed["cosplayer"], ["yuzu"])
        self.assertTrue(is_chinese_gallery(parsed, "", ""))

        alias = extract_jp_creator_alias("[しのクマ商店街 (しのくまスケ太郎)] えるメロッ!2 [中国翻訳]", ns="artist")
        self.assertEqual(alias, "しのくまスケ太郎")

        cands = extract_candidate_authors(parsed, "[社团A (画师B)] 作品")
        self.assertTrue(any(c["id"] == "artist:foo" for c in cands))

        subdir, creator = build_category_subdir("Cosplay", parsed)
        self.assertEqual(creator, "yuzu")
        self.assertEqual(subdir, "Cosplay/yuzu")

        unc_tags = parse_tags(["other:uncensored"])
        self.assertEqual(detect_uncensored_type(unc_tags, "", ""), "uncensored")
        self.assertEqual(detect_uncensored_type(parsed, "", "[無修正] テスト"), "uncensored")
        self.assertEqual(detect_uncensored_type(parsed, "", "普通作品"), "")

    def test_work_dedup_and_priority_ranking(self) -> None:
        gals = [
            {
                "gid": 1001,
                "title": "[Sinokuma Syoutengai (Sinokuma Suketarou)] Erumero! 2 [Digital]",
                "title_jpn": "[しのクマ商店街 (しのくまスケ太郎)] えるメロッ!2 [DL版]",
                "tags": {"artist": ["sinokuma suketarou"]},
                "is_chinese": False,
                "effective_uncensored": False,
                "torrent_hash": "aaa",
                "torrent_fsize": 300_000_000,
                "torrent_size": "286.1 MB",
                "cache_state": "uncached",
                "posted": 100,
            },
            {
                "gid": 1002,
                "title": "[Sinokuma Syoutengai (Sinokuma Suketarou)] Erumero! 2 | 醉于精灵 2 [Chinese] [B_Meow] [Digital]",
                "title_jpn": "[しのクマ商店街 (しのくまスケ太郎)] えるメロッ!2 [中国翻訳] [DL版]",
                "tags": {"artist": ["sinokuma suketarou"], "language": ["chinese", "translated"]},
                "is_chinese": True,
                "effective_uncensored": False,
                "torrent_hash": "bbb",
                "torrent_fsize": 150_000_000,
                "torrent_size": "143.1 MB",
                "cache_state": "uncached",
                "posted": 200,
            },
            {
                "gid": 1003,
                "title": "[Sinokuma Syoutengai (Sinokuma Suketarou)] Erumero! 2 | 精灵老师2 [Chinese] [Decensored]",
                "title_jpn": "[しのクマ商店街 (しのくまスケ太郎)] えるメロッ!2 [中国翻訳] [無修正]",
                "tags": {"artist": ["sinokuma suketarou"], "language": ["chinese", "translated"], "misc": ["other:uncensored"]},
                "is_chinese": True,
                "effective_uncensored": True,
                "uncensored_type": "uncensored",
                "torrent_hash": "ccc",
                "torrent_fsize": 120_000_000,
                "torrent_size": "114.4 MB",
                "cache_state": "uncached",
                "posted": 250,
            },
            {
                "gid": 1004,
                "title": "[Sinokuma Syoutengai (Sinokuma Suketarou)] Erumero! 2 | 精灵老师2 高清 [Chinese] [Uncensored]",
                "title_jpn": "[しのクマ商店街 (しのくまスケ太郎)] えるメロッ!2 [中国翻訳] [無修正] [高清]",
                "tags": {"artist": ["sinokuma suketarou"], "language": ["chinese", "translated"], "misc": ["other:uncensored"]},
                "is_chinese": True,
                "effective_uncensored": True,
                "uncensored_type": "uncensored",
                "torrent_hash": "ddd",
                "torrent_fsize": 450_000_000,
                "torrent_size": "429.2 MB",
                "cache_state": "uncached",
                "posted": 240,
            },
            {
                "gid": 2001,
                "title": "[Sinokuma Syoutengai (Sinokuma Suketarou)] Erumero! 1 [Chinese] [Digital]",
                "title_jpn": "[しのクマ商店街 (しのくまスケ太郎)] えるメロッ!1 [中国翻訳] [DL版]",
                "tags": {"artist": ["sinokuma suketarou"], "language": ["chinese", "translated"]},
                "is_chinese": True,
                "effective_uncensored": False,
                "torrent_hash": "eee",
                "torrent_fsize": 100_000_000,
                "torrent_size": "95.4 MB",
                "cache_state": "uncached",
                "posted": 50,
            },
        ]
        works = organize_author_works(gals)
        # Erumero! 2 (4 variants) and Erumero! 1 (1 variant) must stay 2 distinct works!
        self.assertEqual(len(works), 2)
        w2 = next(w for w in works if w["variant_count"] == 4)
        # Priority: 无修正 + 中文 + 体积大 -> 1004 (450MB) beats 1003 (120MB) beats 1002 (censored zh) beats 1001 (raw)
        self.assertEqual(w2["best_variant"]["gid"], 1004)
        self.assertEqual(w2["recommended_cache_variant"]["gid"], 1004)
        self.assertEqual([v["gid"] for v in w2["variants"]], [1004, 1003, 1002, 1001])

    def test_zip_archive_flattening(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            zpath = root / "test_manga.zip"
            with zipfile.ZipFile(zpath, "w") as zf:
                zf.writestr("nested_folder/002.jpg", b"FAKEJPG2")
                zf.writestr("nested_folder/001.jpg", b"FAKEJPG1")
                zf.writestr("__MACOSX/._001.jpg", b"JUNK")

            lib_dir = root / "library"
            res = archive_entry_to_library(
                source_entry=zpath,
                library_root=lib_dir,
                author_folder_name="しのくまスケ太郎",
                work_folder_name="测试漫画 [999]",
                remove_local_source=True,
            )
            self.assertEqual(res["image_count"], 2)
            self.assertFalse(zpath.exists())
            final_dir = Path(res["local_path"])
            self.assertTrue((final_dir / "001.jpg").is_file())
            self.assertTrue((final_dir / "002.jpg").is_file())

    def test_author_sync_115_archive_and_reader(self) -> None:
        with tempfile.TemporaryDirectory() as tmpdir:
            base = Path(tmpdir)
            cache_dir = base / "cache115"
            lib_dir = base / "library"
            cache_dir.mkdir()
            lib_dir.mkdir()

            settings = _make_settings(base / "data", cache_dir, lib_dir)
            app = create_app(settings)
            client = TestClient(app)

            fake_gdata_zh = {
                "gid": 999,
                "token": "deadbeef00",
                "title": "[Group (Alice)] Test Work [Chinese]",
                "title_jpn": "[テスト社 (アリス)] テスト作品 [中国翻訳]",
                "category": "Doujinshi",
                "rating": "4.90",
                "filecount": "12",
                "uploader": "tester",
                "posted": "1700000200",
                "thumb": "https://ehgt.org/test.jpg",
                "tags": ["artist:alice", "group:test_grp", "language:chinese", "female:elf"],
                "torrents": [
                    {"hash": "2222222222222222222222222222222222222222", "added": "200", "fsize": "2097152", "name": "alice_work.zip"},
                ],
            }
            fake_gdata_jp = {
                "gid": 998,
                "token": "deadbeef01",
                "title": "[Group (Alice)] Raw Work",
                "title_jpn": "[テスト社 (アリス)] 生肉作品",
                "category": "Doujinshi",
                "rating": "4.50",
                "filecount": "10",
                "uploader": "tester",
                "posted": "1700000100",
                "thumb": "https://ehgt.org/test2.jpg",
                "tags": ["artist:alice"],
                "torrents": [],
            }

            # Prepare simulated 115 directory-wrapped zip (xxx.zip/xxx.zip)
            wrap_dir = cache_dir / "alice_work.zip"
            wrap_dir.mkdir()
            with zipfile.ZipFile(wrap_dir / "alice_work.zip", "w") as zf:
                zf.writestr("inner/01.jpg", b"IMG1")
                zf.writestr("inner/02.jpg", b"IMG2")

            with (
                patch("app.service.search_author_gid_tokens", AsyncMock(return_value=[(999, "deadbeef00"), (998, "deadbeef01")])),
                patch("app.service.fetch_galleries_batch", AsyncMock(return_value=[fake_gdata_zh, fake_gdata_jp])),
                patch("app.service.download_cover_bytes", AsyncMock(return_value=b"JPEGDATA")),
                patch("app.service.ensure_target_folder", AsyncMock(return_value="999888")),
                patch(
                    "app.service.add_offline_magnet",
                    AsyncMock(
                        return_value={
                            "ok": True,
                            "info_hash": "2222222222222222222222222222222222222222",
                            "task": {"status": 2, "display_status": "finished", "display_percent": 100, "file_id": "fid1", "name": "alice_work.zip"},
                        }
                    ),
                ),
                patch(
                    "app.service.fetch_offline_tasks_by_hash",
                    AsyncMock(
                        return_value={
                            "2222222222222222222222222222222222222222": {
                                "status": 2,
                                "display_status": "finished",
                                "display_percent": 100,
                                "file_id": "fid1",
                                "name": "alice_work.zip",
                            }
                        }
                    ),
                ),
                patch("app.service.delete_115_file", AsyncMock(return_value=True)),
            ):
                # 1. Favorite author and sync catalog
                fav = client.post(
                    "/api/authors",
                    headers={"X-API-Key": "secret123"},
                    json={"ns": "artist", "name": "alice"},
                )
                self.assertEqual(fav.status_code, 200)
                self.assertEqual(fav.json()["synced_count"], 2)
                self.assertEqual(fav.json()["author"]["alias"], "アリス")

                # 2. Push work 999 to 115 & trigger archive
                c115 = client.post("/api/galleries/999/cache115", headers={"X-API-Key": "secret123"})
                self.assertEqual(c115.status_code, 200)

                arc = client.post("/api/galleries/999/archive", headers={"X-API-Key": "secret123"})
                self.assertEqual(arc.status_code, 200)
                self.assertEqual(arc.json()["data"]["cache_state"], "cached")

                # 3. Verify reader pages endpoint (with mtime cache-buster)
                pages = client.get("/api/galleries/999/pages", headers={"X-API-Key": "secret123"})
                self.assertEqual(pages.status_code, 200)
                self.assertEqual(pages.json()["page_count"], 2)
                self.assertIn("&v=", pages.json()["pages"][0]["url"])

                # 4. Verify custom AI-decensored tag editing & persistence across re-sync
                ct = client.post(
                    "/api/galleries/999/custom-tags",
                    headers={"X-API-Key": "secret123"},
                    json={"custom_uncensored": "ai_decensored", "custom_tags": ["AI重绘去码", "精修"]},
                )
                self.assertEqual(ct.status_code, 200)
                ct_data = ct.json()["data"]
                self.assertFalse(ct_data["is_uncensored"])  # Original E-Hentai tag was NOT uncensored
                self.assertTrue(ct_data["effective_uncensored"])  # Custom AI-decensored makes effective_uncensored True!
                self.assertEqual(ct_data["custom_tags"], ["AI重绘去码", "精修"])
                self.assertTrue((Path(ct_data["local_path"]) / "user_custom.json").is_file())

                # Re-sync author from E-Hentai and confirm custom tags are NOT overwritten
                resync = client.post("/api/authors/artist:alice/sync", headers={"X-API-Key": "secret123"})
                self.assertEqual(resync.status_code, 200)
                works_payload = client.get("/api/authors/artist:alice/works", headers={"X-API-Key": "secret123"}).json()
                works = works_payload["items"]
                w999 = next(w for w in works if w["gid"] == 999)
                self.assertEqual(w999["custom_uncensored"], "ai_decensored")
                self.assertEqual(w999["custom_tags"], ["AI重绘去码", "精修"])
                self.assertTrue(w999["effective_uncensored"])

                # 5. Verify official_info (team/circle extraction, store searches & custom official links)
                official = works_payload["official_info"]
                self.assertTrue(any(rc["id"] == "group:test_grp" for rc in official["related_creators"]))
                self.assertTrue(any("DLsite" in s["label"] for s in official["store_searches"]))

                save_links = client.post(
                    "/api/authors/artist:alice/links",
                    headers={"X-API-Key": "secret123"},
                    json={
                        "links": [
                            "https://www.dlsite.com/maniax/circle/profile/=/maker_id/RG01018452.html",
                            "https://x.com/ONMO37",
                        ]
                    },
                )
                self.assertEqual(save_links.status_code, 200)
                saved_official = save_links.json()["official_info"]["official_links"]
                platforms = {x["platform"] for x in saved_official}
                self.assertIn("DLsite", platforms)
                self.assertIn("X", platforms)

                authors_wall = client.get("/api/authors", headers={"X-API-Key": "secret123"}).json()["items"]
                alice_card = next(a for a in authors_wall if a["id"] == "artist:alice")
                self.assertGreaterEqual(alice_card["official_link_count"], 2)
                self.assertEqual(alice_card["primary_circle"], "test_grp")

                # 6. Verify reverse local library folder scan (/api/library/scan)
                existing_work_dir = lib_dir / "アリス" / "生肉作品 [998]"
                existing_work_dir.mkdir(parents=True)
                (existing_work_dir / "001.jpg").write_bytes(b"RAWIMG1")
                scan_res = client.post("/api/library/scan", headers={"X-API-Key": "secret123"})
                self.assertEqual(scan_res.status_code, 200)
                self.assertEqual(scan_res.json()["linked"], 1)
                w998 = next(
                    w
                    for w in client.get("/api/authors/artist:alice/works", headers={"X-API-Key": "secret123"}).json()["items"]
                    if w["gid"] == 998
                )
                self.assertEqual(w998["cache_state"], "cached")

    def test_tokenless_lan_direct_access(self) -> None:
        with tempfile.TemporaryDirectory() as tmpdir:
            base = Path(tmpdir)
            base_settings = _make_settings(base / "data", base / "cache", base / "lib")
            no_token_settings = Settings(**{**base_settings.__dict__, "api_token": ""})
            client = TestClient(create_app(no_token_settings))
            health = client.get("/api/health").json()
            self.assertFalse(health["auth_required"])
            authors_resp = client.get("/api/authors")
            self.assertEqual(authors_resp.status_code, 200)

    def test_batch_zh_uncensored_largest_and_page_deletion(self) -> None:
        with tempfile.TemporaryDirectory() as tmpdir:
            base = Path(tmpdir)
            cache_dir = base / "cache115"
            lib_dir = base / "library"
            cache_dir.mkdir()
            lib_dir.mkdir()

            settings = _make_settings(base / "data", cache_dir, lib_dir)
            app = create_app(settings)
            client = TestClient(app)

            # Duplicate work A: small zh+uncensored (5001) vs large zh+uncensored (5002); plus censored (5003) & non-zh uncensored (5004)
            g5001 = {
                "gid": 5001,
                "token": "t5001",
                "title": "[Circle (Bob)] Comic A [Chinese] [Uncensored]",
                "title_jpn": "[社团 (ボブ)] 作品A [中国翻訳] [無修正]",
                "category": "Doujinshi",
                "rating": "4.8",
                "filecount": "20",
                "uploader": "u",
                "posted": "1700000001",
                "thumb": "https://ehgt.org/1.jpg",
                "tags": ["artist:bob", "language:chinese", "other:uncensored"],
                "torrents": [{"hash": "1111111111111111111111111111111111111111", "added": "1", "fsize": str(100 * 1024 * 1024), "name": "a_small.zip"}],
            }
            g5002 = {
                "gid": 5002,
                "token": "t5002",
                "title": "[Circle (Bob)] Comic A HD [Chinese] [Decensored]",
                "title_jpn": "[社团 (ボブ)] 作品A [中国翻訳] [無修正] [高清]",
                "category": "Doujinshi",
                "rating": "4.9",
                "filecount": "20",
                "uploader": "u",
                "posted": "1700000002",
                "thumb": "https://ehgt.org/2.jpg",
                "tags": ["artist:bob", "language:chinese", "other:uncensored"],
                "torrents": [{"hash": "2222222222222222222222222222222222222222", "added": "2", "fsize": str(450 * 1024 * 1024), "name": "a_large.zip"}],
            }
            g5003 = {
                "gid": 5003,
                "token": "t5003",
                "title": "[Circle (Bob)] Comic B [Chinese]",
                "title_jpn": "[社团 (ボブ)] 作品B [中国翻訳]",
                "category": "Doujinshi",
                "rating": "4.5",
                "filecount": "15",
                "uploader": "u",
                "posted": "1700000003",
                "thumb": "https://ehgt.org/3.jpg",
                "tags": ["artist:bob", "language:chinese"],
                "torrents": [{"hash": "3333333333333333333333333333333333333333", "added": "3", "fsize": str(200 * 1024 * 1024), "name": "b.zip"}],
            }
            g5004 = {
                "gid": 5004,
                "token": "t5004",
                "title": "[Circle (Bob)] Comic C [Uncensored]",
                "title_jpn": "[社团 (ボブ)] 作品C [無修正]",
                "category": "Doujinshi",
                "rating": "4.7",
                "filecount": "18",
                "uploader": "u",
                "posted": "1700000004",
                "thumb": "https://ehgt.org/4.jpg",
                "tags": ["artist:bob", "other:uncensored"],
                "torrents": [{"hash": "4444444444444444444444444444444444444444", "added": "4", "fsize": str(250 * 1024 * 1024), "name": "c.zip"}],
            }

            pushed_hashes: list[str] = []

            async def _fake_add_offline(_cookie: str, *, torrent_hash: str, target_cid: str):
                pushed_hashes.append(torrent_hash)
                return {
                    "ok": True,
                    "info_hash": torrent_hash,
                    "task": {"status": 1, "display_status": "downloading", "display_percent": 10, "file_id": "", "name": "x.zip"},
                }

            with (
                patch("app.service.search_author_gid_tokens", AsyncMock(return_value=[(5001, "t5001"), (5002, "t5002"), (5003, "t5003"), (5004, "t5004")])),
                patch("app.service.fetch_galleries_batch", AsyncMock(return_value=[g5001, g5002, g5003, g5004])),
                patch("app.service.download_cover_bytes", AsyncMock(return_value=b"IMG")),
                patch("app.service.ensure_target_folder", AsyncMock(return_value="999888")),
                patch("app.service.add_offline_magnet", side_effect=_fake_add_offline),
            ):
                client.post("/api/authors", headers={"X-API-Key": "secret123"}, json={"ns": "artist", "name": "bob"})

                res = client.post("/api/authors/artist:bob/cache-zh-uncensored", headers={"X-API-Key": "secret123"})
                self.assertEqual(res.status_code, 200)
                body = res.json()
                # Only 1 canonical zh+uncensored work (Comic A), and ONLY the 450MB (5002) variant pushed!
                self.assertEqual(body["matched_works_count"], 1)
                self.assertEqual(body["pushed_count"], 1)
                self.assertEqual(body["pushed_items"][0]["gid"], 5002)
                self.assertEqual(pushed_hashes, ["2222222222222222222222222222222222222222"])

                # Also verify deleting cached pages removes ad page physically & updates DB count
                local_work = lib_dir / "ボブ" / "作品B [5003]"
                local_work.mkdir(parents=True)
                (local_work / "001_ad.jpg").write_bytes(b"AD")
                (local_work / "002.jpg").write_bytes(b"PAGE2")
                (local_work / "003.jpg").write_bytes(b"PAGE3")
                client.post("/api/library/scan", headers={"X-API-Key": "secret123"})

                del_res = client.post(
                    "/api/galleries/5003/pages/delete",
                    headers={"X-API-Key": "secret123"},
                    json={"names": ["001_ad.jpg"]},
                )
                self.assertEqual(del_res.status_code, 200)
                del_json = del_res.json()
                self.assertEqual(del_json["deleted_count"], 1)
                self.assertEqual(del_json["page_count"], 2)
                self.assertFalse((local_work / "001_ad.jpg").exists())
                self.assertTrue((local_work / "002.jpg").is_file())

                # Verify thumbnail resizing endpoint (?w=200) and Author Rating + Whole Work Delete
                from io import BytesIO
                from PIL import Image

                buf = BytesIO()
                Image.new("RGB", (600, 900), color=(220, 120, 80)).save(buf, format="JPEG")
                (local_work / "002.jpg").write_bytes(buf.getvalue())

                thumb_resp = client.get("/api/galleries/5003/page/0?w=200", headers={"X-API-Key": "secret123"})
                self.assertEqual(thumb_resp.status_code, 200)
                with Image.open(BytesIO(thumb_resp.content)) as t_img:
                    self.assertEqual(t_img.width, 200)

                rate_resp = client.post(
                    "/api/authors/artist:bob/rating",
                    headers={"X-API-Key": "secret123"},
                    json={"rating": 5},
                )
                self.assertEqual(rate_resp.status_code, 200)
                self.assertEqual(rate_resp.json()["rating"], 5)

                del_gal = client.delete(
                    "/api/galleries/5003?delete_files=true",
                    headers={"X-API-Key": "secret123"},
                )
                self.assertEqual(del_gal.status_code, 200)
                self.assertFalse(local_work.exists())
                remaining_ids = {
                    x["gid"]
                    for x in client.get("/api/authors/artist:bob/works", headers={"X-API-Key": "secret123"}).json()["items"]
                }
                self.assertNotIn(5003, remaining_ids)

    def test_phash_dedup_sequel_guard_and_cache_matcher(self) -> None:
        from io import BytesIO
        from PIL import Image
        from app.archiver import compute_image_dhash, find_matching_cache_entry
        from app.ehentai import has_valid_ex_cookie

        # 1. Anti-collision cache matcher: Episode 5 must NOT match Episode 6!
        with tempfile.TemporaryDirectory() as tmp:
            cache_dir = Path(tmp)
            ep6 = cache_dir / "[とろとろ夢ばなな (夢木ばなな)] あなたが望むなら 6 前編.zip"
            ep6.mkdir()
            matched = find_matching_cache_entry(
                cache_dir,
                torrent_name="[とろとろ夢ばなな (夢木ばなな)] あなたが望むなら 5 [中国翻訳].zip",
                title_jpn="[とろとろ夢ばなな (夢木ばなな)] あなたが望むなら 5 ～温泉旅行～ [中国翻訳]",
                title="[Torotoro Yume Banana (Yumeki Banana)] Anata ga Nozomu nara 5",
                gid=4173396,
            )
            self.assertIsNone(matched)

        # 2. Cover dHash + page-count proximity merges completely renamed re-uploads, but NOT Ep.5 vs Ep.6
        img_a = Image.new("L", (90, 90))
        for y in range(90):
            for x in range(90):
                img_a.putpixel((x, y), int((x * 2 + y) % 256))
        buf = BytesIO()
        img_a.save(buf, format="JPEG")
        dh = compute_image_dhash(buf.getvalue())
        self.assertEqual(len(dh), 16)

        works = organize_author_works(
            [
                {
                    "gid": 6001,
                    "title": "Totally Different English Reupload",
                    "title_jpn": "秘密の夏休み",
                    "tags": {},
                    "filecount": 32,
                    "cover_dhash": dh,
                    "is_chinese": False,
                    "effective_uncensored": False,
                    "torrent_hash": "aaa",
                    "torrent_fsize": 100,
                    "cache_state": "uncached",
                    "posted": 10,
                },
                {
                    "gid": 6002,
                    "title": "完全不同的个人翻译改名版",
                    "title_jpn": "",
                    "tags": {},
                    "filecount": 34,
                    "cover_dhash": dh,
                    "is_chinese": True,
                    "effective_uncensored": True,
                    "torrent_hash": "bbb",
                    "torrent_fsize": 200,
                    "cache_state": "uncached",
                    "posted": 20,
                },
                {
                    "gid": 6003,
                    "title": "Anata ga Nozomu nara 5",
                    "title_jpn": "あなたが望むなら 5",
                    "tags": {},
                    "filecount": 95,
                    "cover_dhash": dh,
                    "is_chinese": True,
                    "effective_uncensored": True,
                    "torrent_hash": "ccc",
                    "torrent_fsize": 300,
                    "cache_state": "uncached",
                    "posted": 30,
                },
                {
                    "gid": 6004,
                    "title": "Anata ga Nozomu nara 6 前編",
                    "title_jpn": "あなたが望むなら 6 前編",
                    "tags": {},
                    "filecount": 95,
                    "cover_dhash": dh,
                    "is_chinese": True,
                    "effective_uncensored": True,
                    "torrent_hash": "ddd",
                    "torrent_fsize": 300,
                    "cache_state": "uncached",
                    "posted": 40,
                },
            ]
        )
        # 6001 & 6002 merge via phash+pages (32 vs 34 pages, no conflicting ep#); 6003 (Ep.5) & 6004 (Ep.6) stay separate!
        self.assertEqual(len(works), 3)
        merged = next(w for w in works if w["variant_count"] == 2)
        self.assertEqual({v["gid"] for v in merged["variants"]}, {6001, 6002})
        self.assertEqual(merged["grouping_basis"], "phash+pages")

        self.assertTrue(has_valid_ex_cookie("ipb_member_id=123; ipb_pass_hash=abc; igneous=xyz"))
        self.assertFalse(has_valid_ex_cookie("ipb_member_id=123; ipb_pass_hash=abc; igneous=mystery"))

    def test_series_grouping_rules_and_ai_series(self) -> None:
        canonical = organize_author_works(
            [
                {
                    "gid": 4275436,
                    "title": "[Master of Tea & Chaos Studio (Sencha Bashira)] Yosei Shoukan 3-goushitsu Lacy 1 [Chinese] [Decensored]",
                    "title_jpn": "[茶の魔王 (煎茶柱、麥茶柱)] 妖精娼館 3号室レイシー 〜褐色肌エルフを指名した童貞オーク〜 1 [中国翻訳] [無修正]",
                    "tags": {"artist": ["sencha bashira"]},
                    "filecount": 55,
                    "is_chinese": True,
                    "effective_uncensored": True,
                    "cache_state": "cached",
                    "torrent_hash": "a1",
                    "torrent_fsize": 100,
                    "posted": 10,
                },
                {
                    "gid": 4198074,
                    "title": "[Master of Tea & Chaos Studio (Sencha Bashira)] Yosei Shoukan 3-goushitsu Lacy 2 [Chinese] [Decensored] [Digital]",
                    "title_jpn": "[茶の魔王 (煎茶柱、麥茶柱)] 妖精娼館 3号室レイシー 〜褐色肌エルフを指名した童貞オーク〜 2 [中国翻訳] [無修正] [DL版]",
                    "tags": {"artist": ["sencha bashira"]},
                    "filecount": 51,
                    "is_chinese": True,
                    "effective_uncensored": True,
                    "cache_state": "cached",
                    "torrent_hash": "a2",
                    "torrent_fsize": 110,
                    "posted": 20,
                },
                {
                    "gid": 7001,
                    "title": "[Yumeki] Anata ga Nozomu nara 5",
                    "title_jpn": "[夢木ばなな] あなたが望むなら 5 ～恥辱のアナル開発温泉旅行～ [中国翻訳] [無修正]",
                    "tags": {"artist": ["yumeki banana"]},
                    "filecount": 131,
                    "is_chinese": True,
                    "effective_uncensored": True,
                    "cache_state": "cached",
                    "torrent_hash": "b1",
                    "torrent_fsize": 100,
                    "posted": 30,
                },
                {
                    "gid": 7002,
                    "title": "[Yumeki] Anata ga Nozomu nara 6 Zenpen",
                    "title_jpn": "[夢木ばなな] あなたが望むなら 6 前編 先輩の嫁とあまあま浮気童貞筆下ろし編 [中国翻訳] [無修正]",
                    "tags": {"artist": ["yumeki banana"]},
                    "filecount": 95,
                    "is_chinese": True,
                    "effective_uncensored": True,
                    "cache_state": "cached",
                    "torrent_hash": "b2",
                    "torrent_fsize": 100,
                    "posted": 40,
                },
                {
                    "gid": 7003,
                    "title": "[Yumeki] Anata ga Nozomu nara 6 Kouhen",
                    "title_jpn": "[夢木ばなな] あなたが望むなら6~玩具絶頂露出壁尻編~後編 [中国翻訳] [無修正]",
                    "tags": {"artist": ["yumeki banana"]},
                    "filecount": 63,
                    "is_chinese": True,
                    "effective_uncensored": True,
                    "cache_state": "uncached",
                    "torrent_hash": "b3",
                    "torrent_fsize": 100,
                    "posted": 50,
                },
                {
                    "gid": 8001,
                    "title": "Totally Different Unrelated Work A",
                    "title_jpn": "秘密の別タイトル外伝",
                    "tags": {},
                    "filecount": 20,
                    "is_chinese": True,
                    "effective_uncensored": True,
                    "cache_state": "uncached",
                    "torrent_hash": "c1",
                    "torrent_fsize": 100,
                    "posted": 60,
                },
                {
                    "gid": 8002,
                    "title": "Totally Different Unrelated Work B",
                    "title_jpn": "真・別タイトル本編",
                    "tags": {},
                    "filecount": 30,
                    "is_chinese": True,
                    "effective_uncensored": True,
                    "cache_state": "cached",
                    "torrent_hash": "c2",
                    "torrent_fsize": 100,
                    "posted": 70,
                },
            ]
        )
        # No false duplicate merges across 1 & 2 or 5 & 6
        self.assertEqual(len(canonical), 7)

        series_stacks = organize_author_series(
            canonical,
            ai_series_groups=[
                {"series_title": "別タイトル系列", "parts": [{"gid": 8002, "label": "本篇"}, {"gid": 8001, "label": "外传"}]}
            ],
        )
        # Should group into 3 stacks: Sencha (1+2), Yumeki (5+6前+6後), AI-paired (本篇+外传)
        self.assertEqual(len(series_stacks), 3)
        sencha = next(s for s in series_stacks if "妖精娼館" in s["series_title"])
        self.assertTrue(sencha["is_series"])
        self.assertEqual(sencha["series_badge"], "1+2")
        self.assertEqual([p["part_label"] for p in sencha["parts"]], ["1", "2"])

        yumeki = next(s for s in series_stacks if "あなたが望むなら" in s["series_title"])
        self.assertEqual(yumeki["series_badge"], "5+6前+6後")
        self.assertEqual(yumeki["recommended_uncached_gids"], [7003])

        ai_s = next(s for s in series_stacks if s["series_title"] == "別タイトル系列")
        self.assertEqual(ai_s["grouping_basis"], "ai-series")
        self.assertEqual(ai_s["part_count"], 2)

        # Also test real NAS multi-pattern sequels: 射目, Roman II/III, (けいおん!), C106のおまけ, ~tilde~, 06-07, ?(1-12续), unbracketed author prefix
        extra_works = organize_author_works(
            [
                {"gid": 8101, "title": "", "title_jpn": "みおぼん! (けいおん!)", "tags": {}, "filecount": 20, "is_chinese": True, "effective_uncensored": True, "torrent_hash": "1", "torrent_fsize": 10, "posted": 1},
                {"gid": 8102, "title": "", "title_jpn": "みおぼん!2 (けいおん!)", "tags": {}, "filecount": 22, "is_chinese": True, "effective_uncensored": True, "torrent_hash": "2", "torrent_fsize": 10, "posted": 2},
                {"gid": 8103, "title": "", "title_jpn": "異世界来たので魔法をスケベな事に利用しようと思うII", "tags": {}, "filecount": 24, "is_chinese": True, "effective_uncensored": True, "torrent_hash": "3", "torrent_fsize": 10, "posted": 3},
                {"gid": 8104, "title": "", "title_jpn": "異世界来たので魔法をスケベな事に利用しようと思うIII", "tags": {}, "filecount": 26, "is_chinese": True, "effective_uncensored": True, "torrent_hash": "4", "torrent_fsize": 10, "posted": 4},
                {"gid": 8105, "title": "", "title_jpn": "異世界来たのでスケベスキルで全力謳歌しようと思う 22射目 (コミック エグゼ 72)", "tags": {}, "filecount": 24, "is_chinese": True, "effective_uncensored": True, "torrent_hash": "5", "torrent_fsize": 10, "posted": 5},
                {"gid": 8106, "title": "", "title_jpn": "異世界来たのでスケベスキルで全力謳歌しようと思う 23射目 (コミック エグゼ 77)", "tags": {}, "filecount": 24, "is_chinese": True, "effective_uncensored": True, "torrent_hash": "6", "torrent_fsize": 10, "posted": 6},
                {"gid": 8107, "title": "", "title_jpn": "ほろ宵いと夏のせい", "tags": {}, "filecount": 24, "is_chinese": True, "effective_uncensored": True, "torrent_hash": "7", "torrent_fsize": 10, "posted": 7},
                {"gid": 8108, "title": "", "title_jpn": "ほろ宵いと夏のせい ~sunset~(COMIC 快楽天 2025年11月号)", "tags": {}, "filecount": 24, "is_chinese": True, "effective_uncensored": True, "torrent_hash": "8", "torrent_fsize": 10, "posted": 8},
                {"gid": 8109, "title": "千娇百媚06 [complete]", "title_jpn": "", "tags": {}, "filecount": 20, "is_chinese": True, "effective_uncensored": True, "torrent_hash": "9", "torrent_fsize": 10, "posted": 9},
                {"gid": 8110, "title": "千娇百媚06-07", "title_jpn": "", "tags": {}, "filecount": 40, "is_chinese": True, "effective_uncensored": True, "torrent_hash": "10", "torrent_fsize": 10, "posted": 10},
                {"gid": 8111, "title": "vchan 千娇百媚 10A", "title_jpn": "", "tags": {}, "filecount": 20, "is_chinese": True, "effective_uncensored": True, "torrent_hash": "11", "torrent_fsize": 10, "posted": 11},
                {"gid": 8112, "title": "幼馴染のHなお姉さんは好きですか?", "title_jpn": "", "tags": {}, "filecount": 20, "is_chinese": True, "effective_uncensored": True, "torrent_hash": "12", "torrent_fsize": 10, "posted": 12},
                {"gid": 8113, "title": "幼馴染のHなお姉さんは好きですか? + C106のおまけ", "title_jpn": "", "tags": {}, "filecount": 28, "is_chinese": True, "effective_uncensored": True, "torrent_hash": "13", "torrent_fsize": 10, "posted": 13},
            ]
        )
        extra_series = organize_author_series(extra_works, author_prefixes=("vchan",))
        self.assertEqual(len(extra_series), 6)
        self.assertEqual(next(s for s in extra_series if "みおぼん" in s["series_title"])["series_badge"], "1+2")
        self.assertEqual(next(s for s in extra_series if "魔法をスケベ" in s["series_title"])["series_badge"], "2+3")
        self.assertEqual(next(s for s in extra_series if "全力謳歌" in s["series_title"])["series_badge"], "22+23")
        self.assertEqual(next(s for s in extra_series if "ほろ宵" in s["series_title"])["part_count"], 2)
        self.assertEqual(next(s for s in extra_series if "千娇百媚" in s["series_title"])["part_count"], 3)
        self.assertEqual(next(s for s in extra_series if "幼馴染" in s["series_title"])["series_badge"], "1+番外")

    def test_interior_page_hash_matching_and_ai_visual_payload(self) -> None:
        from PIL import Image, ImageDraw
        from app.archiver import sample_gallery_page_hashes
        from app.work_organizer import compute_visual_similarity_candidates

        def _make_page(path: Path, seed: int, *, blank: bool = False) -> None:
            img = Image.new("L", (120, 160), 245 if blank else (20 + (seed * 37) % 180))
            if not blank:
                draw = ImageDraw.Draw(img)
                draw.rectangle([(10 + seed * 5) % 80, 20, 105, 60 + (seed * 9) % 70], fill=30)
                draw.line([(0, (seed * 19) % 160), (120, (seed * 29) % 160)], fill=230, width=4)
            img.save(path, format="JPEG")

        with tempfile.TemporaryDirectory() as tmp:
            tmp_path = Path(tmp)
            d1 = tmp_path / "ep5"
            d2 = tmp_path / "ep5_repack"
            d3 = tmp_path / "ep6"
            for d in (d1, d2, d3):
                d.mkdir(parents=True)

            # d1 and d2 share first 6 patterned pages (even with slightly different title) + 1 blank page
            _make_page(d1 / "001.jpg", 0, blank=True)
            _make_page(d2 / "001.jpg", 0, blank=True)
            _make_page(d3 / "001.jpg", 0, blank=True)
            for idx in range(1, 7):
                _make_page(d1 / f"{idx+1:03d}.jpg", idx * 3 + 1)
                _make_page(d2 / f"{idx+1:03d}.jpg", idx * 3 + 1)
                _make_page(d3 / f"{idx+1:03d}.jpg", idx * 11 + 50)

            ph1 = sample_gallery_page_hashes(d1)
            ph2 = sample_gallery_page_hashes(d2)
            ph3 = sample_gallery_page_hashes(d3)

            self.assertEqual(ph1["total_pages"], 7)
            self.assertTrue(ph1["samples"][0]["blank"])

            gals = [
                {
                    "gid": 9101,
                    "title": "Episode 5",
                    "title_jpn": "望むなら 5",
                    "tags": {},
                    "filecount": 7,
                    "cover_dhash": "aaaaaaaaaaaaaaaa",
                    "page_hashes": ph1,
                    "is_chinese": True,
                    "effective_uncensored": True,
                    "torrent_hash": "11",
                    "torrent_fsize": 100,
                    "cache_state": "cached",
                    "posted": 10,
                },
                {
                    "gid": 9102,
                    "title": "Completely Renamed Mistaken Repack 6",
                    "title_jpn": "望むなら 6 前編",
                    "tags": {},
                    "filecount": 7,
                    "cover_dhash": "0f0f0f0f0f0f0f0f",
                    "page_hashes": ph2,
                    "is_chinese": True,
                    "effective_uncensored": True,
                    "torrent_hash": "22",
                    "torrent_fsize": 200,
                    "cache_state": "cached",
                    "posted": 20,
                },
                {
                    "gid": 9103,
                    "title": "Real Episode 6",
                    "title_jpn": "望むなら 6 前編 (Real)",
                    "tags": {},
                    "filecount": 7,
                    "cover_dhash": "5555555555555555",
                    "page_hashes": ph3,
                    "is_chinese": True,
                    "effective_uncensored": True,
                    "torrent_hash": "33",
                    "torrent_fsize": 300,
                    "cache_state": "cached",
                    "posted": 30,
                },
            ]

            cands = compute_visual_similarity_candidates(gals)
            # Only (9101, 9102) matches (6 patterned pages); blank page 1 in 9103 must NOT falsely match!
            self.assertEqual(len(cands), 1)
            self.assertEqual({cands[0]["gid_a"], cands[0]["gid_b"]}, {9101, 9102})
            self.assertEqual(cands[0]["front_pages_matched"], 6)
            self.assertEqual(cands[0]["hint"], "high_page_overlap")

            works = organize_author_works(gals)
            self.assertEqual(len(works), 2)
            dup_work = next(w for w in works if w["variant_count"] == 2)
            self.assertEqual(dup_work["grouping_basis"], "page-phash")

    def test_reader_catalog_ai_chase_and_ai_official_search(self) -> None:
        from unittest.mock import AsyncMock, patch
        from fastapi.testclient import TestClient
        from app.config import Settings
        from app.main import create_app

        with tempfile.TemporaryDirectory() as tmp:
            tmp_path = Path(tmp)
            lib_dir = tmp_path / "library"
            w1_dir = lib_dir / "作者A" / "系列作品 1 [9201]"
            w2_dir = lib_dir / "作者A" / "系列作品 2 [9202]"
            w3_dir = lib_dir / "作者B" / "单本 [9203]"
            for d in (w1_dir, w2_dir, w3_dir):
                d.mkdir(parents=True)
                (d / "001.jpg").write_bytes(b"JPG")

            base_s = _make_settings(tmp_path / "data", tmp_path / "cache115", lib_dir)
            cfg = Settings(
                **{
                    **base_s.__dict__,
                    "cloud115_cookie": "UID=1; CID=2; SEID=3",
                    "ai_base_url": "http://127.0.0.1:9999/v1",
                    "ai_model": "mock-model",
                }
            )
            app = create_app(cfg)
            client = TestClient(app)

            def _gal(gid: int, artist: str, title: str, *, zh: bool = True, unc: bool = True, posted: int = 100):
                tags = [f"artist:{artist}"]
                if zh:
                    tags.append("language:chinese")
                if unc:
                    tags.append("other:uncensored")
                return {
                    "gid": gid,
                    "token": f"t{gid}",
                    "title": title,
                    "title_jpn": title,
                    "category": "Doujinshi",
                    "rating": "4.6",
                    "filecount": "24",
                    "uploader": "u",
                    "posted": str(posted),
                    "thumb": f"https://ehgt.org/{gid}.jpg",
                    "tags": tags,
                    "torrents": [{"hash": f"{gid}" * 10, "added": "1", "fsize": "1048576", "name": f"{gid}.zip"}],
                }

            g1 = _gal(9201, "alpha", "Lacy 1", posted=10)
            g2 = _gal(9202, "alpha", "Lacy 2", posted=20)
            g4 = _gal(9204, "alpha", "Lacy 3 [Uncensored]", zh=True, unc=True, posted=30)
            g5 = _gal(9205, "alpha", "Censored Work", zh=True, unc=False, posted=40)
            g3 = _gal(9203, "beta", "Other Author Comic", posted=50)

            with (
                patch("app.service.search_author_gid_tokens", AsyncMock(side_effect=[[(9201, "t9201"), (9202, "t9202"), (9204, "t9204"), (9205, "t9205")], [(9203, "t9203")]])),
                patch("app.service.fetch_galleries_batch", AsyncMock(side_effect=[[g1, g2, g4, g5], [g3]])),
                patch("app.service.download_cover_bytes", AsyncMock(return_value=b"IMG")),
            ):
                client.post("/api/authors", headers={"X-API-Key": "secret123"}, json={"ns": "artist", "name": "alpha", "alias": "作者A"})
                client.post("/api/authors", headers={"X-API-Key": "secret123"}, json={"ns": "artist", "name": "beta", "alias": "作者B"})
                client.post("/api/library/scan", headers={"X-API-Key": "secret123"})

                # 1. Cross-author cached reader catalog preserves series 1 -> 2 and cross-author order
                cat_resp = client.get("/api/reader/catalog", headers={"X-API-Key": "secret123"})
                self.assertEqual(cat_resp.status_code, 200)
                cat = cat_resp.json()
                self.assertEqual(cat["total_cached"], 3)
                self.assertEqual(len(cat["authors"]), 2)
                alpha_items = next(a["items"] for a in cat["authors"] if a["author_id"] == "artist:alpha")
                self.assertEqual([it["gid"] for it in alpha_items], [9201, 9202])

                # 2. AI chase settings persistence & auto-push strict filter
                s_resp = client.post(
                    "/api/settings",
                    headers={"X-API-Key": "secret123"},
                    json={"ai_chase_require_chinese": True, "ai_chase_require_uncensored": True, "ai_chase_auto_push_115": True, "ai_chase_sync_before_check": False},
                )
                self.assertEqual(s_resp.status_code, 200)
                self.assertTrue(s_resp.json()["settings"]["ai_chase_auto_push_115"])

                pushed_gids: list[int] = []

                async def _fake_add_offline(_cookie: str, *, torrent_hash: str, target_cid: str):
                    pushed_gids.append(int(torrent_hash[:4]))
                    return {"ok": True, "info_hash": torrent_hash, "task": {"status": 1, "display_status": "downloading", "display_percent": 5, "file_id": "", "name": "x.zip"}}

                mock_report = {
                    "summary": "推荐 9204，跳过有码 9205",
                    "recommend_cache": [
                        {"gid": 9204, "work_title": "Lacy 3", "reason": "中文无修正"},
                        {"gid": 9205, "work_title": "Censored Work", "reason": "无修正标签缺失，应被后端强校验过滤"},
                    ],
                    "missing_chinese": [],
                    "duplicate_variants": [],
                }
                with (
                    patch("app.service.analyze_author_catalog_with_ai", AsyncMock(return_value=mock_report)),
                    patch("app.service.ensure_target_folder", AsyncMock(return_value="111")),
                    patch("app.service.add_offline_magnet", side_effect=_fake_add_offline),
                ):
                    chase_resp = client.post("/api/authors/artist:alpha/ai-check", headers={"X-API-Key": "secret123"}, json={})
                    self.assertEqual(chase_resp.status_code, 200)
                    cbody = chase_resp.json()
                    self.assertEqual(cbody["pushed_count"], 1)
                    self.assertEqual(pushed_gids, [9204])

                # 3. AI official link search
                with (
                    patch("app.service.probe_dlsite_official_links", AsyncMock(return_value=[])),
                    patch("app.service.discover_official_links_with_ai", AsyncMock(return_value={"summary": "发现 X 主页", "links": [{"platform": "X", "label": "X (@alpha)", "url": "https://x.com/alpha"}]})),
                ):
                    off_resp = client.post("/api/authors/artist:alpha/ai-official-search", headers={"X-API-Key": "secret123"})
                    self.assertEqual(off_resp.status_code, 200)
                    self.assertEqual(off_resp.json()["added_count"], 1)
                    urls = [x["url"] for x in off_resp.json()["official_info"]["official_links"]]
                    self.assertIn("https://x.com/alpha", urls)

                # 4. AI interactive library chat executes preferences & star rating safely, holds delete_gallery as pending
                mock_chat_res = {
                    "reply": "已为你将作者 alpha 评为 5 星，并将追更设置调整为不限修正状态，如需删除 9205 请确认。",
                    "actions": [
                        {"type": "set_rating", "author_id": "artist:alpha", "rating": 5},
                        {"type": "update_ai_chase_settings", "require_chinese": True, "require_uncensored": False},
                        {"type": "delete_gallery", "gid": 9205, "title": "Censored Work"},
                    ],
                }
                with patch("app.service.chat_with_library_ai", AsyncMock(return_value=mock_chat_res)):
                    chat_resp = client.post(
                        "/api/ai/chat",
                        headers={"X-API-Key": "secret123"},
                        json={
                            "messages": [{"role": "user", "content": "把 alpha 评成 5 星，追更取消必须无修正限制"}],
                            "auto_execute": True,
                        },
                    )
                    self.assertEqual(chat_resp.status_code, 200)
                    cb = chat_resp.json()
                    self.assertEqual(cb["focused_author_id"], "artist:alpha")
                    self.assertEqual(len(cb["executed"]), 2)
                    self.assertEqual(len(cb["pending_actions"]), 1)
                    self.assertEqual(cb["pending_actions"][0]["type"], "delete_gallery")
                    authors_now = client.get("/api/authors", headers={"X-API-Key": "secret123"}).json()["items"]
                    alpha_now = next(a for a in authors_now if a["id"] == "artist:alpha")
                    self.assertEqual(alpha_now["rating"], 5)


if __name__ == "__main__":
    unittest.main()
