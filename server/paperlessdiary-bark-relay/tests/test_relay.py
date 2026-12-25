#!/usr/bin/env python3
"""Comprehensive unit tests for PaperlessDiary Bark Relay v2."""

from __future__ import annotations

import base64
import json
import sys
import tempfile
import time
import unittest
from datetime import date, datetime
from pathlib import Path
from unittest.mock import patch

import requests

sys.path.insert(0, str(Path(__file__).resolve().parents[1]))
import relay  # noqa: E402


def make_jwt(exp: int, sub: str = "student") -> str:
    hdr = base64.urlsafe_b64encode(json.dumps({"alg": "HS256", "typ": "JWT"}).encode()).decode().rstrip("=")
    body = base64.urlsafe_b64encode(json.dumps({"sub": sub, "exp": exp}).encode()).decode().rstrip("=")
    return f"{hdr}.{body}.sig"


def make_cfg(**overrides) -> relay.Config:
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
        education_id=617101,
        group_id=920689,
        reg_id="test-reg-id",
        grade_cutoff=0.60,
        use_weights=True,
        low_balance_rub=200,
        notify_grades=True,
        notify_gateway=True,
        notify_low_balance=True,
        notify_homework=True,
        homework_days_ahead=10,
        poll_school_sec=60,
        poll_offhours_sec=300,
        direct_connect_timeout=5.0,
        direct_read_timeout=15.0,
        relay_timeout=18.0,
        state_path=Path(tempfile.gettempdir()) / "relay_test_state.json",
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
) -> dict:
    return {
        "id": mid,
        "estimate_value_code": str(val),
        "estimate_value_name": str(val),
        "subject_name": subject,
        "estimate_type_name": work_type,
        "estimate_type_code": code,
        "estimate_comment": comment,
        "date": "25.12.2026",
    }


class TestJwtAndQuirks(unittest.TestCase):
    def test_jwt_exp_and_strict_adoption(self):
        old_tok = make_jwt(1_700_000_100)
        same_tok = make_jwt(1_700_000_100, sub="other")
        new_tok = make_jwt(1_700_000_900)
        self.assertEqual(relay.jwt_exp_ts(old_tok), 1_700_000_100)
        self.assertTrue(relay.should_adopt_jwt(new_tok, old_tok))
        self.assertFalse(relay.should_adopt_jwt(old_tok, new_tok))
        self.assertFalse(relay.should_adopt_jwt(same_tok, old_tok))
        self.assertTrue(relay.should_adopt_jwt(old_tok, ""))

    def test_http_500_expired_jwt_detection(self):
        expired_500 = relay.PortalResponse(
            status_code=500,
            headers={"Content-Type": "application/json"},
            set_cookies=[],
            text='{"data":null,"validations":[],"messages":[{"type":0,"text":""}]}',
        )
        normal_500_html = relay.PortalResponse(
            status_code=500,
            headers={"Content-Type": "text/html"},
            set_cookies=[],
            text="<html>500 Internal Server Error</html>",
        )
        ok_200 = relay.PortalResponse(
            status_code=200,
            headers={"Content-Type": "application/json"},
            set_cookies=[],
            text='{"data":{"items":[]}}',
        )
        self.assertTrue(relay.is_expired_jwt_response(expired_500))
        self.assertFalse(relay.is_expired_jwt_response(normal_500_html))
        self.assertFalse(relay.is_expired_jwt_response(ok_200))

    def test_sso_refresh_strict_cookie_isolation_and_exp_check(self):
        old_jwt = make_jwt(int(time.time()) - 100)
        fresh_jwt = make_jwt(int(time.time()) + 3600)
        stale_jwt = make_jwt(int(time.time()) - 500)

        cfg = make_cfg(diary_transport="direct", diary_relay_url="")
        state = {
            "auth": {
                "dnevnik_cookies": {"X-JWT-Token": old_jwt, "old_dnev": "STALE"},
                "esa_cookies": {"session": "ESA_SECRET_SESSION"},
            }
        }
        client = relay.DiaryPortalClient(cfg, state)
        recorded_calls: list[tuple[str, dict | None, dict | None]] = []

        def fake_send_raw(method, url, *, params=None, headers=None, cookies=None, **kwargs):
            recorded_calls.append((url, dict(cookies) if cookies is not None else None, dict(headers or {})))
            if "/api/journal/esa/sso-key-url" in url:
                return relay.PortalResponse(
                    200,
                    {"Content-Type": "application/json"},
                    [],
                    json.dumps({"data": {"url": "https://esa.petersburgedu.ru/auth?next=1"}}),
                )
            if "esa.petersburgedu.ru/auth" in url:
                return relay.PortalResponse(
                    302,
                    {"Location": "https://dnevnik2.petersburgedu.ru/sso/callback?code=abc"},
                    ["session=ESA_ROTATED; Path=/; HttpOnly"],
                    "",
                )
            if "dnevnik2.petersburgedu.ru/sso/callback" in url:
                return relay.PortalResponse(
                    302,
                    {"Location": "https://dnevnik2.petersburgedu.ru/sso/finish"},
                    ["sso-key=FRESH_SSO_KEY; Path=/", f"X-JWT-Token={stale_jwt}; Path=/"],
                    "",
                )
            if "dnevnik2.petersburgedu.ru/sso/finish" in url:
                return relay.PortalResponse(
                    200,
                    {"Content-Type": "text/html"},
                    [f"X-JWT-Token={fresh_jwt}; Path=/"],
                    "ok",
                )
            raise AssertionError(f"Unexpected URL: {url}")

        with patch.object(client, "_send_raw", side_effect=fake_send_raw):
            ok = client.refresh_sso(failed_jwt=old_jwt)

        self.assertTrue(ok)
        self.assertEqual(client.jwt_token, fresh_jwt)
        self.assertEqual(client.esa_cookies["session"], "ESA_ROTATED")
        # 1. sso-key-url MUST receive empty cookies and no X-JWT-Token header
        self.assertEqual(recorded_calls[0][1], {})
        self.assertNotIn("X-JWT-Token", recorded_calls[0][2])
        # 2. esa.petersburgedu.ru MUST receive ONLY esa_cookies
        self.assertEqual(recorded_calls[1][1], {"session": "ESA_SECRET_SESSION"})
        # 3. first dnevnik2 hop MUST receive EMPTY fresh_dnev (NOT old_dnev, NOT esa session)
        self.assertEqual(recorded_calls[2][1], {})
        # 4. second dnevnik2 hop MUST receive ONLY fresh_dnev cookies from hop 3
        self.assertEqual(recorded_calls[3][1], {"sso-key": "FRESH_SSO_KEY", "X-JWT-Token": stale_jwt})
        client.close()

    def test_api_request_triggers_sso_refresh_on_http_500_null_data(self):
        valid_exp = int(time.time()) + 1800
        tok1 = make_jwt(valid_exp)
        tok2 = make_jwt(valid_exp + 3600)
        cfg = make_cfg(diary_transport="direct", diary_relay_url="")
        client = relay.DiaryPortalClient(
            cfg,
            {"auth": {"dnevnik_cookies": {"X-JWT-Token": tok1}, "esa_cookies": {"session": "S"}}},
        )
        calls = {"count": 0}

        def fake_send_raw(method, url, **kwargs):
            calls["count"] += 1
            if calls["count"] == 1:
                return relay.PortalResponse(
                    500,
                    {"Content-Type": "application/json"},
                    [],
                    '{"data":null,"validations":[],"messages":[{"type":0,"text":""}]}',
                )
            return relay.PortalResponse(
                200,
                {"Content-Type": "application/json"},
                [],
                '{"data":{"items":[{"id":1}]}}',
            )

        def fake_refresh(failed_jwt=None):
            client.dnevnik_cookies["X-JWT-Token"] = tok2
            return True

        with patch.object(client, "_send_raw", side_effect=fake_send_raw), patch.object(
            client, "refresh_sso", side_effect=fake_refresh
        ) as m_ref:
            body = client.api_get("/api/journal/acs/list")

        self.assertEqual(m_ref.call_count, 1)
        self.assertEqual(body["data"]["items"][0]["id"], 1)
        client.close()

    def test_shared_sqlite_sync_respects_jwt_exp(self):
        import sqlite3

        old_tok = make_jwt(int(time.time()) + 500)
        newer_tok = make_jwt(int(time.time()) + 3600)
        stale_tok = make_jwt(int(time.time()) + 100)

        with tempfile.TemporaryDirectory() as td:
            db = Path(td) / "storage.db"
            con = sqlite3.connect(db)
            con.execute("CREATE TABLE EdiaryState (k TEXT PRIMARY KEY, v TEXT)")
            con.execute(
                "INSERT INTO EdiaryState (k, v) VALUES ('auth', ?)",
                (
                    json.dumps(
                        {
                            "dnevnik_cookies": {"X-JWT-Token": newer_tok, "sso-key": "SSO_DB"},
                            "esa_cookies": {"session": "ESA_DB"},
                        }
                    ),
                ),
            )
            con.commit()
            con.close()

            cfg = make_cfg(diary_shared_sqlite=str(db))
            client = relay.DiaryPortalClient(cfg, {"auth": {"dnevnik_cookies": {"X-JWT-Token": old_tok}}})
            self.assertEqual(client.jwt_token, newer_tok)
            self.assertEqual(client.esa_cookies.get("session"), "ESA_DB")

            # Downgrading token in DB must NOT overwrite fresher token in memory
            con = sqlite3.connect(db)
            con.execute(
                "UPDATE EdiaryState SET v=? WHERE k='auth'",
                (json.dumps({"dnevnik_cookies": {"X-JWT-Token": stale_tok}}),),
            )
            con.commit()
            con.close()

            client.sync_from_shared_sqlite()
            self.assertEqual(client.jwt_token, newer_tok)
            client.close()


class TestDualTransportAndCircuitBreaker(unittest.TestCase):
    def test_auto_direct_success_uses_direct(self):
        cfg = make_cfg(diary_transport="auto")
        client = relay.DiaryPortalClient(cfg, {})
        dir_resp = relay.PortalResponse(200, {}, [], '{"ok":true}', via="direct")
        with patch.object(client, "_send_via_direct", return_value=dir_resp) as m_dir, patch.object(
            client, "_send_via_relay"
        ) as m_rel:
            r = client._send_raw("GET", "https://dnevnik2.petersburgedu.ru/test")
        self.assertEqual(r.via, "direct")
        self.assertEqual(m_dir.call_count, 1)
        self.assertEqual(m_rel.call_count, 0)
        client.close()

    def test_auto_fallback_to_relay_and_circuit_breaker_opens(self):
        cfg = make_cfg(diary_transport="auto")
        client = relay.DiaryPortalClient(cfg, {})
        rel_resp = relay.PortalResponse(200, {}, [], '{"ok":true}', via="relay")

        with patch.object(
            client, "_send_via_direct", side_effect=requests.ConnectTimeout("geo-timeout")
        ) as m_dir, patch.object(client, "_send_via_relay", return_value=rel_resp) as m_rel:
            # Failure 1 -> falls back to relay
            r1 = client._send_raw("GET", "https://dnevnik2.petersburgedu.ru/p1")
            # Failure 2 -> falls back to relay AND opens circuit breaker
            r2 = client._send_raw("GET", "https://dnevnik2.petersburgedu.ru/p2")
            # Call 3 -> circuit breaker is open, direct MUST NOT even be attempted
            r3 = client._send_raw("GET", "https://dnevnik2.petersburgedu.ru/p3")

        self.assertEqual((r1.via, r2.via, r3.via), ("relay", "relay", "relay"))
        self.assertEqual(m_dir.call_count, 2)
        self.assertEqual(m_rel.call_count, 3)
        self.assertTrue(client._is_direct_circuit_open())
        client.close()

    def test_auto_geoblock_403_html_triggers_fallback(self):
        cfg = make_cfg(diary_transport="auto")
        client = relay.DiaryPortalClient(cfg, {})
        geo_403 = relay.PortalResponse(403, {"Content-Type": "text/html"}, [], "<h1>Access Denied</h1>", via="direct")
        rel_resp = relay.PortalResponse(200, {"Content-Type": "application/json"}, [], '{"ok":true}', via="relay")

        with patch.object(client, "_send_via_direct", return_value=geo_403), patch.object(
            client, "_send_via_relay", return_value=rel_resp
        ) as m_rel:
            r = client._send_raw("GET", "https://dnevnik2.petersburgedu.ru/api/test")
        self.assertEqual(r.via, "relay")
        self.assertEqual(m_rel.call_count, 1)
        client.close()


class TestGradeNotificationsZeroBatching(unittest.TestCase):
    def test_zero_batching_four_simultaneous_grades_produce_four_pushes(self):
        cfg = make_cfg(grade_cutoff=0.60)
        stu_state: dict = {}
        # Silent seed with 1 mark
        seed = [mark(1, 5, "Физика", "Работа на уроке")]
        self.assertEqual(relay.evaluate_marks(cfg, stu_state, 42, seed), [])

        # Add 4 grades simultaneously (2 same subject + 2 other subjects)
        updated = seed + [
            mark(2, 4, "Физика", "Контрольная работа"),
            mark(3, 5, "Физика", "Самостоятельная работа"),
            mark(4, 5, "Алгебра", "Проверочная работа"),
            mark(5, 4, "Химия", "Домашнее задание"),
        ]
        pushes = relay.evaluate_marks(cfg, stu_state, 42, updated)
        self.assertEqual(len(pushes), 4)
        for p in pushes:
            self.assertTrue(p["group"].startswith("Оценки · "))
            self.assertIn("×", p["body"])
            self.assertIn("Средний:", p["body"])
            self.assertIn("paperlessdiary://grades?period=42&mark=", p["url"])

    def test_weighted_average_delta_and_threshold_crossing_at_4_6(self):
        cfg = make_cfg(grade_cutoff=0.60, use_weights=True)
        stu_state: dict = {}
        # Start with two 5s (x1.0 each) -> avg = 5.00 (rounded 5)
        seed = [
            mark(10, 5, "Физика", "Работа на уроке"),
            mark(11, 5, "Физика", "Домашнее задание"),
        ]
        relay.evaluate_marks(cfg, stu_state, 7, seed)

        # Add a 4 on Контрольная работа (x1.5):
        # before = 10.0 / 2.0 = 5.00 (5)
        # after = (10.0 + 4*1.5) / (2.0 + 1.5) = 16.0 / 3.5 = 4.5714 -> 4,57 (4, since < 4.60!)
        after_drop = seed + [mark(12, 4, "Физика", "Контрольная работа")]
        pushes = relay.evaluate_marks(cfg, stu_state, 7, after_drop)
        self.assertEqual(len(pushes), 1)
        p = pushes[0]
        self.assertEqual(p["group"], "Оценки · Физика")
        self.assertIn("×1,5", p["subtitle"])
        self.assertIn("Контрольная работа", p["body"])
        self.assertIn("5,00 → 4,57", p["body"])
        self.assertIn("снизился до «4»", p["body"])
        self.assertEqual(p["url"], "paperlessdiary://grades?period=7&mark=12")

        # Now correct mark 12 from 4 -> 5:
        # before = 4.57 (4) -> after = 5.00 (5) -> вышел на «5»
        corrected = seed + [mark(12, 5, "Физика", "Контрольная работа")]
        pushes2 = relay.evaluate_marks(cfg, stu_state, 7, corrected)
        self.assertEqual(len(pushes2), 1)
        p2 = pushes2[0]
        self.assertIn("4 → 5", p2["title"])
        self.assertIn("4,57 → 5,00", p2["body"])
        self.assertIn("вышел на «5»", p2["body"])
        self.assertEqual(p2["url"], "paperlessdiary://grades?period=7&mark=12")

    def test_removed_grade_notification_and_deep_link(self):
        cfg = make_cfg(grade_cutoff=0.60, use_weights=True)
        stu_state: dict = {}
        # 5 (x1.0) and 4 (x1.3) -> avg = (5 + 5.2) / 2.3 = 4.4348 (4)
        seed = [
            mark(100, 5, "Алгебра", "Работа на уроке"),
            mark(101, 4, "Алгебра", "Проверочная работа"),
        ]
        relay.evaluate_marks(cfg, stu_state, 9, seed)

        # Remove mark 101 -> remaining is [5 (x1.0)] -> avg = 5.00 (5)
        pushes = relay.evaluate_marks(cfg, stu_state, 9, [seed[0]])
        self.assertEqual(len(pushes), 1)
        p = pushes[0]
        self.assertIn("Убрали оценку 4", p["title"])
        self.assertIn("Проверочная работа", p["subtitle"])
        self.assertIn("×1,3", p["body"])
        self.assertIn("4,43 → 5,00", p["body"])
        self.assertIn("вышел на «5»", p["body"])
        self.assertEqual(p["group"], "Оценки · Алгебра")
        self.assertEqual(p["url"], "paperlessdiary://grades?period=9&subject=%D0%90%D0%BB%D0%B3%D0%B5%D0%B1%D1%80%D0%B0")

    def test_false_removal_guard_on_empty_untrusted_or_mass_drop(self):
        cfg = make_cfg()
        stu_state: dict = {}
        seed = [mark(i, 5, "Физика", "Работа на уроке") for i in range(1, 9)]
        relay.evaluate_marks(cfg, stu_state, 10, seed)

        # Empty payload -> 0 pushes, state preserved
        self.assertEqual(relay.evaluate_marks(cfg, stu_state, 10, []), [])
        self.assertEqual(len(stu_state["period_marks"]["p_10"]), 8)

        # Untrusted payload -> 0 pushes, state preserved
        self.assertEqual(relay.evaluate_marks(cfg, stu_state, 10, seed[:7], fetch_trusted=False), [])
        self.assertEqual(len(stu_state["period_marks"]["p_10"]), 8)

        # Sudden >50% mass drop (8 -> 2 marks) -> suppressed, state preserved
        self.assertEqual(relay.evaluate_marks(cfg, stu_state, 10, seed[:2]), [])
        self.assertEqual(len(stu_state["period_marks"]["p_10"]), 8)

    def test_v1_state_migration_no_re_notification(self):
        cfg = make_cfg()
        v1_state = {
            "mark_baselines": {"p_5": [1, 2]},
            "mark_values": {"p_5": {"1": 5, "2": 4}},
        }
        # Same marks as v1 -> zero pushes, hydrated to v2
        live = [mark(1, 5, "История", "Работа на уроке"), mark(2, 4, "История", "Тест")]
        self.assertEqual(relay.evaluate_marks(cfg, v1_state, 5, live), [])
        self.assertIn("p_5", v1_state["period_marks"])
        self.assertEqual(len(v1_state["period_marks"]["p_5"]), 2)

    def test_final_control_work_not_dropped_as_summary_and_plus_minus_marks(self):
        final_ctrl = mark(201, 5, "Физика", "Итоговая контрольная работа", code="100")
        quarter_dict = mark(202, 4, "Русский язык", "Четвертной контрольный диктант", code="100")
        yearly_check = mark(205, 5, "Алгебра", "Годовая проверочная работа", code="100")
        weather_topic = mark(206, 5, "География", "Погода и климат", code="100")
        real_summary_3002 = mark(203, 5, "Физика", "Четвертная оценка", code="3002")
        summary_code_23 = mark(207, 4, "Физика", "Оценка", code="23")
        summary_code_35 = mark(208, 5, "Физика", "Оценка", code="35")
        short_markers = [
            mark(209, 5, "Физика", "2 четв.", code="100"),
            mark(210, 5, "Физика", "1 полуг.", code="100"),
            mark(211, 5, "Физика", "Промежуточная аттестация", code="100"),
            mark(212, 5, "Физика", "год", code="100"),
            mark(213, 5, "Физика", "итог", code="100"),
            mark(214, 5, "Физика", "за год", code="100"),
        ]
        plus_mark = {
            "id": 204,
            "estimate_value_code": "5+",
            "estimate_value_name": "5+",
            "subject_name": "Алгебра",
            "estimate_type_name": "Самостоятельная работа",
            "estimate_type_code": "100",
        }
        self.assertFalse(relay.is_period_summary_mark(final_ctrl))
        self.assertFalse(relay.is_period_summary_mark(quarter_dict))
        self.assertFalse(relay.is_period_summary_mark(yearly_check))
        self.assertFalse(relay.is_period_summary_mark(weather_topic))
        self.assertTrue(relay.is_period_summary_mark(real_summary_3002))
        self.assertTrue(relay.is_period_summary_mark(summary_code_23))
        self.assertTrue(relay.is_period_summary_mark(summary_code_35))
        for sm in short_markers:
            self.assertTrue(relay.is_period_summary_mark(sm), f"Expected summary for {sm['estimate_type_name']}")
        self.assertEqual(relay.parse_numeric_mark(plus_mark), 5)
        self.assertEqual(relay.weight_for_type(final_ctrl["estimate_type_name"]), 1.5)


class TestHomeworkGatewayFood(unittest.TestCase):
    def test_homework_silent_seed_then_new_and_updated(self):
        stu_state: dict = {}
        today = date(2026, 12, 25)
        lessons_seed = [
            {
                "datetime_from": "26.12.2026 09:00:00",
                "subject_id": 168562,
                "subject_name": "Алгебра",
                "number": 1,
                "tasks": [{"task_kind_code": "homework", "task_name": "№ 123, 124"}],
            },
            {
                "datetime_from": "26.12.2026 10:00:00",
                "subject_id": 168581,
                "subject_name": "Физика",
                "number": 2,
                "tasks": [{"task_kind_code": "homework", "task_name": "не задано"}],
            },
        ]
        # First seed -> 0 pushes
        self.assertEqual(relay.evaluate_homework(stu_state, lessons_seed, today), [])
        self.assertTrue(stu_state["has_homework_baseline"])

        # Same lessons -> 0 pushes
        self.assertEqual(relay.evaluate_homework(stu_state, lessons_seed, today), [])

        # Update Алгебра + add new Физика with file
        lessons_next = [
            {
                "datetime_from": "26.12.2026 09:00:00",
                "subject_id": 168562,
                "subject_name": "Алгебра",
                "number": 1,
                "tasks": [{"task_kind_code": "homework", "task_name": "№ 123, 124, 125"}],
            },
            {
                "datetime_from": "26.12.2026 10:00:00",
                "subject_id": 168581,
                "subject_name": "Физика",
                "number": 2,
                "tasks": [
                    {
                        "task_kind_code": "homework",
                        "task_name": "Параграф 18",
                        "files": [{"file_name": "lab18.pdf"}],
                    }
                ],
            },
        ]
        pushes = relay.evaluate_homework(stu_state, lessons_next, today)
        self.assertEqual(len(pushes), 2)
        by_title = {p["title"]: p for p in pushes}
        self.assertIn("Обновлено ДЗ: Алгебра", by_title)
        self.assertIn("Новое ДЗ: Физика", by_title)
        self.assertEqual(by_title["Новое ДЗ: Физика"]["url"], "paperlessdiary://diary?date=2026-12-26")
        self.assertIn("lab18.pdf", by_title["Новое ДЗ: Физика"]["body"])

    def test_gateway_and_low_balance_pushes(self):
        cfg = make_cfg(low_balance_rub=200)
        stu_state: dict = {}
        today = date(2026, 12, 25)

        # Turnstile seed -> 0 pushes
        ev1 = [{"datetime": "25.12.2026 08:15:00", "direction": "in"}]
        self.assertEqual(relay.evaluate_gateway(stu_state, ev1, today, "Лицей №1"), [])

        # New exit event today -> 1 push
        ev2 = ev1 + [{"datetime": "25.12.2026 14:30:00", "direction": "out"}]
        gw_pushes = relay.evaluate_gateway(stu_state, ev2, today, "Лицей №1")
        self.assertEqual(len(gw_pushes), 1)
        self.assertIn("Вышел из школы · 14:30", gw_pushes[0]["title"])
        self.assertEqual(gw_pushes[0]["url"], "paperlessdiary://gateway")

        # Low balance -> 1 push once per day
        food_pushes = relay.evaluate_low_balance(cfg, stu_state, [{"sum": "145,50"}], today)
        self.assertEqual(len(food_pushes), 1)
        self.assertIn("145,50 ₽", food_pushes[0]["body"])
        self.assertEqual(food_pushes[0]["url"], "paperlessdiary://food")
        # Same day -> deduplicated
        self.assertEqual(relay.evaluate_low_balance(cfg, stu_state, [{"sum": "120"}], today), [])


class TestEdgeCasesAndCycle(unittest.TestCase):
    def test_rounding_threshold_4_5_and_boundary_formatting(self):
        cfg_45 = make_cfg(grade_cutoff=0.50)
        self.assertEqual(cfg_45.rounded_grade(4.50), 5)
        self.assertEqual(cfg_45.rounded_grade(4.499), 4)

        cfg_46 = make_cfg(grade_cutoff=0.60)
        self.assertEqual(cfg_46.rounded_grade(4.60), 5)
        self.assertEqual(cfg_46.rounded_grade(4.596), 4)
        # Must not misleadingly display "4,60" when grade is still 4
        self.assertNotEqual(cfg_46.format_average_safe(4.596), "4,60")
        self.assertEqual(cfg_46.format_average_safe(4.596), "4,596")

    def test_circuit_breaker_half_open_recovery(self):
        cfg = make_cfg(diary_transport="auto")
        client = relay.DiaryPortalClient(cfg, {})
        client._record_direct_failure("Timeout", now=100.0)
        client._record_direct_failure("Timeout", now=101.0)
        self.assertTrue(client._is_direct_circuit_open(now=130.0))
        # After 60s cooldown -> half-open (not open)
        self.assertFalse(client._is_direct_circuit_open(now=165.0))
        # Direct succeeds -> resets failures
        client._record_direct_success()
        self.assertEqual(client._direct_failures, 0)
        self.assertEqual(client._direct_backoff_step, 0)
        client.close()

    def test_atomic_save_and_load_state(self):
        with tempfile.TemporaryDirectory() as td:
            p = Path(td) / "state.json"
            payload = {"students": {"617101": {"has_gateway_baseline": True}}, "auth": {"jwt_exp": 12345}}
            relay.save_state(p, payload)
            loaded = relay.load_state(p)
            self.assertEqual(loaded, payload)
            self.assertFalse(p.with_suffix(".json.tmp").exists())

    def test_run_cycle_concurrent_fetches_and_bark_delivery(self):
        with tempfile.TemporaryDirectory() as td:
            state_file = Path(td) / "state.json"
            cfg = make_cfg(state_path=state_file, diary_transport="direct", diary_relay_url="")
            state = {
                "students": {
                    "617101": {
                        "period_marks": {
                            "p_1": {
                                "1": {
                                    "id": 1,
                                    "val": 5,
                                    "subject": "Физика",
                                    "work_type": "Работа на уроке",
                                    "weight": 1.0,
                                    "comment": "",
                                    "date": "20.12.2026",
                                }
                            }
                        },
                        "has_gateway_baseline": True,
                        "seen_gateway_ids": [],
                        "has_homework_baseline": True,
                        "homework_seen": {},
                    }
                }
            }
            portal = relay.DiaryPortalClient(cfg, state)
            bark = relay.BarkClient(cfg)
            sent: list[dict] = []

            def fake_bark_send(**kwargs):
                sent.append(kwargs)

            today_str = datetime.now(relay.MOSCOW_TZ).strftime("%d.%m.%Y")
            with patch.object(portal, "ensure_session"), patch.object(
                portal,
                "fetch_students",
                return_value=[
                    {
                        "education_id": 617101,
                        "group_id": 920689,
                        "institution_name": "Школа",
                        "reg_id": "reg1",
                    }
                ],
            ), patch.object(
                portal,
                "fetch_periods",
                return_value=[{"identity": {"id": 1}, "name": "2 четверть", "date_from": "01.11.2026", "date_to": "31.12.2026"}],
            ), patch.object(
                portal,
                "fetch_period_marks",
                return_value=[
                    mark(1, 5, "Физика", "Работа на уроке"),
                    mark(2, 4, "Физика", "Контрольная работа"),
                ],
            ), patch.object(
                portal,
                "fetch_gateway_events",
                return_value=[{"datetime": f"{today_str} 08:30:00", "direction": "in"}],
            ), patch.object(
                portal,
                "fetch_food_accounts",
                return_value=[{"sum": "150"}],
            ), patch.object(
                portal,
                "fetch_upcoming_lessons",
                return_value=[
                    {
                        "datetime_from": f"{today_str} 12:00:00",
                        "subject_id": 168562,
                        "subject_name": "Алгебра",
                        "number": 3,
                        "tasks": [{"task_kind_code": "homework", "task_name": "№ 500"}],
                    }
                ],
            ), patch.object(bark, "send", side_effect=fake_bark_send):
                res = relay.run_cycle(cfg, portal, bark, state)

            self.assertTrue(res["ok"])
            self.assertEqual(res["pushes"], 4)  # 1 grade + 1 gateway + 1 food + 1 homework
            self.assertEqual(len(sent), 4)
            groups = {m["group"] for m in sent}
            self.assertEqual(groups, {"Оценки · Физика", "Проходная", "Питание", "Домашние задания"})
            portal.close()
            bark.close()


if __name__ == "__main__":
    unittest.main()
