#!/usr/bin/env python3
"""Comprehensive unit & async API tests for PaperlessDiary Sync Hub v3."""

from __future__ import annotations

import asyncio
import base64
import gzip
import json
import socket
import sqlite3
import sys
import tempfile
import time
import unittest
from datetime import date, datetime
from pathlib import Path
from unittest.mock import AsyncMock, patch

import aiohttp
from aiohttp.test_utils import TestClient, TestServer

sys.path.insert(0, str(Path(__file__).resolve().parents[1]))
import relay  # noqa: E402


def make_jwt(exp: int, sub: str = "student") -> str:
    hdr = base64.urlsafe_b64encode(json.dumps({"alg": "HS256", "typ": "JWT"}).encode()).decode().rstrip("=")
    body = base64.urlsafe_b64encode(json.dumps({"sub": sub, "exp": exp}).encode()).decode().rstrip("=")
    return f"{hdr}.{body}.sig"


def make_cfg(tmp_dir: Path, **overrides) -> relay.Config:
    base = dict(
        bark_server="https://api.day.app",
        bark_key="TEST_KEY",
        bark_level="timeSensitive",
        bark_group="Дневник",
        bark_icon="",
        bark_sound="",
        email="",
        password="",
        jwt_token="",
        sso_key="",
        esa_session="",
        dnevnik_cookies_env={},
        esa_cookies_env={},
        diary_transport="auto",
        diary_proxy="",
        diary_relay_url="https://functions.yandexcloud.net/test-fn",
        diary_relay_secret="test-secret",
        diary_shared_sqlite="",
        education_id=10001,
        group_id=20002,
        reg_id="test-reg-id",
        grade_cutoff=0.60,
        use_weights=True,
        low_balance_rub=200,
        notify_grades=True,
        notify_gateway=True,
        notify_low_balance=True,
        notify_homework=True,
        homework_days_ahead=21,
        poll_school_sec=45,
        poll_evening_sec=120,
        poll_offhours_sec=300,
        slow_poll_every=5,
        direct_connect_timeout=5.0,
        direct_read_timeout=15.0,
        relay_timeout=18.0,
        state_path=tmp_dir / "state.json",
        hub_db_path=tmp_dir / "hub.db",
        sync_api_enabled=True,
        sync_api_host="127.0.0.1",
        sync_api_port=8443,
        sync_api_token="super-secret-test-token",
        tls_cert_path="",
        tls_key_path="",
    )
    base.update(overrides)
    return relay.Config(**base)


def mark(
    mid: int,
    val: int,
    subject: str = "Физика",
    work_type: str = "Работа на уроке",
    comment: str = "",
    code: str = "100",
    lesson_date: str = "25.12.2026",
) -> dict:
    return {
        "id": mid,
        "estimate_value_code": str(val),
        "estimate_value_name": str(val),
        "subject_name": subject,
        "estimate_type_name": work_type,
        "estimate_type_code": code,
        "estimate_comment": comment,
        "date": lesson_date,
    }


class TestCoreLogicAndSummaryMarks(unittest.TestCase):
    def test_ipv4_connector_pinned_and_cached(self):
        async def _check():
            conn = relay.make_ipv4_connector(limit=32, keepalive_timeout=120.0)
            try:
                self.assertEqual(conn._family, socket.AF_INET)
                self.assertEqual(conn._limit, 32)
            finally:
                await conn.close()

        asyncio.run(_check())

    def test_is_period_summary_mark_codes_and_guards(self):
        self.assertTrue(relay.is_period_summary_mark(mark(1, 5, "Физика", "Оценка", code="23")))
        self.assertTrue(relay.is_period_summary_mark(mark(2, 5, "Физика", "Оценка", code="35")))
        self.assertTrue(relay.is_period_summary_mark(mark(3, 5, "Физика", "Четвертная", code="3002")))
        for label in ("2 четв.", "1 полуг.", "Промежуточная аттестация", "год", "итог", "за год"):
            self.assertTrue(relay.is_period_summary_mark(mark(4, 5, "Физика", label, code="100")), label)

        # Weighted works and normal names MUST NOT be filtered
        for label in (
            "Итоговая контрольная работа",
            "Четвертной контрольный диктант",
            "Годовая проверочная работа",
            "Погода и климат",
            "Зачёт",
            "Тест",
        ):
            self.assertFalse(relay.is_period_summary_mark(mark(5, 5, "Физика", label, code="100")), label)

    def test_zero_batching_and_grade_change_events(self):
        with tempfile.TemporaryDirectory() as td:
            cfg = make_cfg(Path(td), grade_cutoff=0.60, use_weights=True)
            stu_state: dict = {}
            seed = [
                mark(10, 5, "Физика", "Работа на уроке"),
                mark(11, 5, "Физика", "Домашнее задание"),
                mark(12, 4, "Алгебра", "Проверочная работа"),
            ]
            pushes0, events0 = relay.evaluate_marks_with_events(cfg, stu_state, 7, seed)
            self.assertEqual((pushes0, events0), ([], []))

            # Simultaneously: add 4 (x1.5) to Физика, remove 4 (x1.3) from Алгебра, add 5 to Химия
            next_marks = [
                mark(10, 5, "Физика", "Работа на уроке"),
                mark(11, 5, "Физика", "Домашнее задание"),
                mark(13, 4, "Физика", "Контрольная работа"),
                mark(14, 5, "Химия", "Самостоятельная работа"),
            ]
            pushes, events = relay.evaluate_marks_with_events(
                cfg, stu_state, 7, next_marks, now_iso="2026-12-25T15:00:00Z"
            )
            self.assertEqual(len(pushes), 3)
            self.assertEqual(len(events), 3)
            by_kind = {e["kind"]: e for e in events}
            self.assertIn("removed", by_kind)
            self.assertEqual(by_kind["removed"]["subject_name"], "Алгебра")
            self.assertEqual(by_kind["removed"]["weight_coefficient"], 1.3)
            phys_ev = [e for e in events if e["subject_name"] == "Физика"][0]
            self.assertEqual(phys_ev["weight_coefficient"], 1.5)
            self.assertEqual(phys_ev["rounded_before"], 5)
            self.assertEqual(phys_ev["rounded_after"], 4)

    def test_false_removal_guard(self):
        with tempfile.TemporaryDirectory() as td:
            cfg = make_cfg(Path(td))
            stu_state: dict = {}
            seed = [mark(i, 5, "Физика") for i in range(1, 9)]
            relay.evaluate_marks_with_events(cfg, stu_state, 10, seed)
            p_empty, e_empty = relay.evaluate_marks_with_events(cfg, stu_state, 10, [])
            self.assertEqual((p_empty, e_empty), ([], []))
            p_drop, e_drop = relay.evaluate_marks_with_events(cfg, stu_state, 10, seed[:2])
            self.assertEqual((p_drop, e_drop), ([], []))
            self.assertEqual(len(stu_state["period_marks"]["p_10"]), 8)

    def test_adaptive_poll_schedule(self):
        with tempfile.TemporaryDirectory() as td:
            cfg = make_cfg(Path(td), poll_school_sec=45, poll_evening_sec=120, poll_offhours_sec=300)
            mon_morning = datetime(2026, 12, 21, 10, 0, tzinfo=relay.MOSCOW_TZ)
            mon_evening = datetime(2026, 12, 21, 19, 0, tzinfo=relay.MOSCOW_TZ)
            mon_night = datetime(2026, 12, 21, 23, 30, tzinfo=relay.MOSCOW_TZ)
            sun_day = datetime(2026, 12, 27, 12, 0, tzinfo=relay.MOSCOW_TZ)
            self.assertEqual(relay.next_sleep_seconds(cfg, mon_morning), 45)
            self.assertEqual(relay.next_sleep_seconds(cfg, mon_evening), 120)
            self.assertEqual(relay.next_sleep_seconds(cfg, mon_night), 300)
            self.assertEqual(relay.next_sleep_seconds(cfg, sun_day), 300)


class TestSQLiteWalStore(unittest.TestCase):
    def test_wal_migration_snapshot_etag_and_grade_changes(self):
        with tempfile.TemporaryDirectory() as td:
            td_p = Path(td)
            legacy = td_p / "state.json"
            legacy.write_text(
                json.dumps({"students": {"10001": {"mark_baselines": {"p_30003": [1, 2]}}}}),
                encoding="utf-8",
            )
            store = relay.HubStore(td_p / "hub.db", legacy_state_path=legacy)
            try:
                self.assertEqual(store.journal_mode(), "wal")
                st = store.load_state()
                self.assertEqual(st["students"]["10001"]["mark_baselines"]["p_30003"], [1, 2])

                ev = {
                    "id": "srv-p_1-removed-99-2026-12-25T15:00:00Z",
                    "timestamp": "2026-12-25T15:00:00Z",
                    "period_key": "p_1",
                    "subject_name": "Физика",
                    "kind": "removed",
                    "mark_id": "99",
                    "mark_value": "4",
                    "previous_mark_value": None,
                    "work_type": "Контрольная работа",
                    "weight_coefficient": 1.5,
                    "lesson_date": "18.12.2026",
                    "average_before": 4.71,
                    "average_after": 4.50,
                    "rounded_before": 5,
                    "rounded_after": 4,
                }
                self.assertEqual(store.record_grade_changes([ev]), 1)
                self.assertEqual(store.record_grade_changes([ev]), 0)  # dedup
                self.assertEqual(store.count_grade_changes(), 1)
                self.assertEqual(store.list_grade_changes(10)[0]["subject_name"], "Физика")

                snap1 = {"schema_version": 1, "generated_at": "2026-12-25T15:00:00Z", "poll_latency_ms": 300, "marks": [1]}
                snap2 = {"schema_version": 1, "generated_at": "2026-12-25T15:01:00Z", "poll_latency_ms": 350, "marks": [1]}
                etag1, _ = store.save_snapshot(snap1)
                etag2, _ = store.save_snapshot(snap2)
                # ETag ignores volatile generated_at/poll_latency_ms
                self.assertEqual(etag1, etag2)
            finally:
                store.close()


class TestAsyncSSOAndTransport(unittest.IsolatedAsyncioTestCase):
    async def test_sso_refresh_strict_cookie_isolation_and_http_500_retry(self):
        with tempfile.TemporaryDirectory() as td:
            old_jwt = make_jwt(int(time.time()) - 100)
            fresh_jwt = make_jwt(int(time.time()) + 3600)
            cfg = make_cfg(Path(td), diary_transport="direct", diary_relay_url="")
            client = relay.AsyncDiaryPortalClient(
                cfg,
                {
                    "auth": {
                        "dnevnik_cookies": {"X-JWT-Token": old_jwt, "old": "STALE"},
                        "esa_cookies": {"session": "ESA_SECRET"},
                    }
                },
            )
            calls: list[tuple[str, dict | None, dict | None]] = []

            async def fake_send_raw(method, url, *, params=None, headers=None, cookies=None, **kwargs):
                calls.append((url, dict(cookies) if cookies is not None else None, dict(headers or {})))
                if "/sso-key-url" in url:
                    return relay.PortalResponse(
                        200,
                        {"Content-Type": "application/json"},
                        [],
                        json.dumps({"data": {"url": "https://esa.petersburgedu.ru/auth"}}).encode(),
                    )
                if "esa.petersburgedu.ru" in url:
                    return relay.PortalResponse(
                        302,
                        {"Location": "https://dnevnik2.petersburgedu.ru/callback"},
                        ["session=ESA_NEW; Path=/"],
                        b"",
                    )
                if "/callback" in url:
                    return relay.PortalResponse(
                        200,
                        {"Content-Type": "text/html"},
                        [f"X-JWT-Token={fresh_jwt}; Path=/"],
                        b"ok",
                    )
                raise AssertionError(url)

            with patch.object(client, "_send_raw", side_effect=fake_send_raw):
                ok = await client.refresh_sso(failed_jwt=old_jwt)

            self.assertTrue(ok)
            self.assertEqual(client.jwt_token, fresh_jwt)
            self.assertEqual(calls[0][1], {})
            self.assertNotIn("X-JWT-Token", calls[0][2])
            self.assertEqual(calls[1][1], {"session": "ESA_SECRET"})
            self.assertEqual(calls[2][1], {})
            await client.close()

    async def test_proxy_host_allowlist_and_body_forwarding(self):
        with tempfile.TemporaryDirectory() as td:
            tok = make_jwt(int(time.time()) + 3600)
            cfg = make_cfg(Path(td), diary_transport="direct", diary_relay_url="")
            client = relay.AsyncDiaryPortalClient(cfg, {"auth": {"dnevnik_cookies": {"X-JWT-Token": tok}}})
            with self.assertRaises(ValueError):
                await client.proxy_request("GET", "https://evil.example.com/steal")

            fake_resp = relay.PortalResponse(200, {"Content-Type": "application/json"}, [], b'{"ok":true}')
            with patch.object(client, "_send_raw", new=AsyncMock(return_value=fake_resp)) as m_send:
                r = await client.proxy_request(
                    "GET",
                    "https://dnevnik2.petersburgedu.ru/api/journal/acs/list",
                    use_server_session=True,
                )
            self.assertEqual(r.status_code, 200)
            self.assertEqual(r.body_bytes, b'{"ok":true}')
            self.assertEqual(m_send.await_args.kwargs["headers"]["X-JWT-Token"], tok)
            await client.close()


class TestSyncHubHTTPAPI(unittest.IsolatedAsyncioTestCase):
    async def test_auth_stealth_etag_gzip_refresh_changes_and_proxy(self):
        with tempfile.TemporaryDirectory() as td:
            td_p = Path(td)
            tok = make_jwt(int(time.time()) + 3600)
            cfg = make_cfg(td_p, diary_transport="relay", sync_api_token="TOKEN_XYZ_123")
            store = relay.HubStore(td_p / "hub.db")
            portal = relay.AsyncDiaryPortalClient(cfg, {"auth": {"dnevnik_cookies": {"X-JWT-Token": tok}}})
            bark = relay.AsyncBarkClient(cfg)
            engine = relay.SyncHubEngine(cfg, store, portal, bark)

            # Seed one mark + grade change in SQLite
            store.record_grade_changes(
                [
                    {
                        "id": "ev-1",
                        "timestamp": "2026-12-25T16:00:00Z",
                        "period_key": "p_30003",
                        "subject_name": "Физика",
                        "kind": "added",
                        "mark_id": "555",
                        "mark_value": "5",
                        "previous_mark_value": None,
                        "work_type": "Контрольная работа",
                        "weight_coefficient": 1.5,
                        "lesson_date": "25.12.2026",
                        "average_before": 4.5,
                        "average_after": 4.7,
                        "rounded_before": 4,
                        "rounded_after": 5,
                    }
                ]
            )

            # Patch portal methods for poll_once
            portal.ensure_session = AsyncMock()
            portal.fetch_students = AsyncMock(
                return_value=[{"education_id": 10001, "group_id": 20002, "institution_name": "Школа", "reg_id": "r1"}]
            )
            portal.fetch_periods = AsyncMock(
                return_value=[
                    {"identity": {"id": 30003}, "name": "2 четверть", "date_from": "01.11.2026", "date_to": "31.12.2026"}
                ]
            )
            portal.fetch_period_marks = AsyncMock(
                return_value=[mark(i, 5, "Физика", "Контрольная работа") for i in range(1, 20)]
            )
            portal.fetch_gateway_events = AsyncMock(return_value=[])
            portal.fetch_lessons_range = AsyncMock(return_value=[])
            portal.fetch_food_accounts = AsyncMock(return_value=[{"sum": "500"}])
            portal.fetch_timetable = AsyncMock(return_value=[])
            portal.fetch_studied_subjects = AsyncMock(return_value=[])
            portal.fetch_final_grades = AsyncMock(return_value=[])
            portal.fetch_food_sales = AsyncMock(return_value=[])
            bark.send = AsyncMock()

            app = relay.create_web_app(engine)
            async with TestClient(TestServer(app)) as cli:
                # 1. Root & unknown paths -> 404 stealth (even without auth)
                r_root = await cli.get("/")
                self.assertEqual(r_root.status, 404)
                r_rand = await cli.get("/admin")
                self.assertEqual(r_rand.status, 404)

                # 2. Missing / wrong Bearer on /v1/* -> 401
                r_unauth = await cli.get("/v1/health")
                self.assertEqual(r_unauth.status, 401)
                r_wrong = await cli.get("/v1/health", headers={"Authorization": "Bearer wrong"})
                self.assertEqual(r_wrong.status, 401)

                auth_h = {"Authorization": "Bearer TOKEN_XYZ_123"}

                # 3. GET /v1/snapshot populates warm snapshot & returns gzip + ETag
                r_snap = await cli.get("/v1/snapshot", headers={**auth_h, "Accept-Encoding": "gzip"})
                self.assertEqual(r_snap.status, 200)
                self.assertEqual(r_snap.headers.get("Content-Encoding"), "gzip")
                etag = r_snap.headers.get("ETag")
                self.assertTrue(etag)
                snap_json = await r_snap.json()
                self.assertEqual(snap_json["schema_version"], 1)
                self.assertEqual(snap_json["education_id"], 10001)
                self.assertEqual(len(snap_json["marks"]), 19)
                self.assertEqual(len(snap_json["grade_changes"]), 1)

                # 4. If-None-Match -> 304 Not Modified
                r_304 = await cli.get("/v1/snapshot", headers={**auth_h, "If-None-Match": etag})
                self.assertEqual(r_304.status, 304)

                # 5. GET /v1/health
                r_health = await cli.get("/v1/health", headers=auth_h)
                self.assertEqual(r_health.status, 200)
                hj = await r_health.json()
                self.assertTrue(hj["ok"])
                self.assertEqual(hj["version"], "3.0.0")
                self.assertEqual(hj["marks_count"], 19)
                self.assertEqual(hj["changes_count"], 1)

                # 6. GET /v1/changes
                r_chg = await cli.get("/v1/changes?limit=10", headers=auth_h)
                self.assertEqual(r_chg.status, 200)
                self.assertEqual(len((await r_chg.json())["grade_changes"]), 1)

                # 7. POST /v1/refresh
                r_ref = await cli.post("/v1/refresh", headers=auth_h)
                self.assertEqual(r_ref.status, 200)
                self.assertEqual((await r_ref.json())["marks_period_id"], 30003)

                # 8. POST /v1/proxy disallowed host -> 403
                r_bad_proxy = await cli.post(
                    "/v1/proxy",
                    headers=auth_h,
                    json={"method": "GET", "url": "https://example.org/x"},
                )
                self.assertEqual(r_bad_proxy.status, 403)

                # 9. POST /v1/proxy allowed host -> 200 + body_base64
                with patch.object(
                    portal,
                    "proxy_request",
                    new=AsyncMock(
                        return_value=relay.PortalResponse(200, {"Content-Type": "application/json"}, [], b'{"a":1}')
                    ),
                ):
                    r_ok_proxy = await cli.post(
                        "/v1/proxy",
                        headers=auth_h,
                        json={
                            "method": "GET",
                            "url": "https://dnevnik2.petersburgedu.ru/api/journal/acs/list",
                            "use_server_session": True,
                        },
                    )
                    self.assertEqual(r_ok_proxy.status, 200)
                    pj = await r_ok_proxy.json()
                    self.assertEqual(pj["status"], 200)
                    self.assertEqual(base64.b64decode(pj["body_base64"]), b'{"a":1}')

            await portal.close()
            await bark.close()
            store.close()

    async def test_single_flight_refresh_coalescing_and_cancelled_homework_skip(self):
        with tempfile.TemporaryDirectory() as td:
            td_p = Path(td)
            tok = make_jwt(int(time.time()) + 3600)
            cfg = make_cfg(td_p, diary_transport="relay", sync_api_token="T1")
            store = relay.HubStore(td_p / "hub.db")
            portal = relay.AsyncDiaryPortalClient(cfg, {"auth": {"dnevnik_cookies": {"X-JWT-Token": tok}}})
            bark = relay.AsyncBarkClient(cfg)
            engine = relay.SyncHubEngine(cfg, store, portal, bark)

            # Cancelled lessons must be ignored in homework extraction
            cancelled_lesson = {
                "datetime_from": "26.12.2026 09:00:00",
                "subject_id": 1,
                "subject_name": "Физика",
                "number": 1,
                "is_cancelled": True,
                "tasks": [{"task_kind_code": "homework", "task_name": "Параграф 10"}],
            }
            self.assertIsNone(relay._extract_lesson_homework(cancelled_lesson))

            # Single-flight coalescing: 3 concurrent poll_once calls invoke _run_poll_cycle only ONCE
            calls = {"n": 0}

            async def slow_poll(force_all: bool = False):
                calls["n"] += 1
                await asyncio.sleep(0.05)
                return {"ok": True, "pushes": 0, "errors": [], "elapsed_ms": 50}

            with patch.object(engine, "_run_poll_cycle", side_effect=slow_poll):
                results = await asyncio.gather(
                    engine.poll_once(force_all=True),
                    engine.poll_once(force_all=True),
                    engine.poll_once(force_all=True),
                )
            self.assertEqual(calls["n"], 1)
            self.assertEqual(len(results), 3)

            await portal.close()
            await bark.close()
            store.close()

    async def test_circuit_breaker_direct_to_relay_fallback(self):
        with tempfile.TemporaryDirectory() as td:
            cfg = make_cfg(Path(td), diary_transport="auto")
            client = relay.AsyncDiaryPortalClient(cfg, {})
            rel_resp = relay.PortalResponse(200, {}, [], b'{"ok":true}', via="relay")
            with patch.object(
                client, "_send_via_direct", side_effect=asyncio.TimeoutError()
            ) as m_dir, patch.object(client, "_send_via_relay", new=AsyncMock(return_value=rel_resp)) as m_rel:
                r1 = await client._send_raw("GET", "https://dnevnik2.petersburgedu.ru/1")
                r2 = await client._send_raw("GET", "https://dnevnik2.petersburgedu.ru/2")
                r3 = await client._send_raw("GET", "https://dnevnik2.petersburgedu.ru/3")
            self.assertEqual((r1.via, r2.via, r3.via), ("relay", "relay", "relay"))
            self.assertEqual(m_dir.call_count, 2)
            self.assertEqual(m_rel.call_count, 3)
            self.assertTrue(client._is_direct_circuit_open())
            await client.close()

    def test_shared_sqlite_sync_monotonic_jwt(self):
        with tempfile.TemporaryDirectory() as td:
            td_p = Path(td)
            old_tok = make_jwt(int(time.time()) + 400)
            new_tok = make_jwt(int(time.time()) + 3600)
            db = td_p / "storage.db"
            con = sqlite3.connect(db)
            con.execute("CREATE TABLE EdiaryState (k TEXT PRIMARY KEY, v TEXT)")
            con.execute(
                "INSERT INTO EdiaryState (k, v) VALUES ('auth', ?)",
                (json.dumps({"dnevnik_cookies": {"X-JWT-Token": new_tok}, "esa_cookies": {"session": "ESA1"}}),),
            )
            con.commit()
            con.close()

            cfg = make_cfg(td_p, diary_shared_sqlite=str(db))
            client = relay.AsyncDiaryPortalClient(cfg, {"auth": {"dnevnik_cookies": {"X-JWT-Token": old_tok}}})
            self.assertEqual(client.jwt_token, new_tok)
            self.assertEqual(client.esa_cookies["session"], "ESA1")


if __name__ == "__main__":
    unittest.main()
