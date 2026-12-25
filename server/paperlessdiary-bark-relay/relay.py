#!/usr/bin/env python3
"""
PaperlessDiary Sync Hub v3 + Bark 24/7 Push Relay for Linux VPS.

True async (`asyncio` + `aiohttp`) server & polling engine featuring:
- IPv4-pinned keep-alive HTTP pools (`AF_INET`, `ttl_dns_cache=300`) eliminating IPv6 DNS 5s spikes
- Smart Dual Transport (`auto` / `direct` / `relay` / `proxy`) with circuit-breaker fallback
- Strict cookie isolation for silent ESA/SSO refresh + HTTP 500 expired-JWT detection
- SQLite WAL storage (`hub.db`) for persistent KV state, warm snapshot + ETag, and 24/7 grade change journal
- Adaptive polling (45s school / 120s evening / 300s off-hours) with fast warm cycles (~300-450ms)
- Zero batching (1 event = 1 separate Bark push) for added/corrected/removed grades, turnstile, food, homework
- Authenticated HTTPS API on `0.0.0.0:443` (`/v1/health`, `/v1/snapshot`, `/v1/refresh`, `/v1/changes`, `/v1/proxy`)
  with ETag `304`, gzip, Bearer auth, `404` stealth, and `SIGHUP` hot TLS cert reload.
"""

from __future__ import annotations

import argparse
import asyncio
import base64
import gzip
import hashlib
import hmac
import json
import logging
import os
import re
import signal
import socket
import sqlite3
import ssl
import subprocess
import sys
import time
from dataclasses import dataclass
from datetime import date, datetime, timedelta, timezone
from decimal import Decimal, InvalidOperation
from http.cookies import SimpleCookie
from pathlib import Path
from typing import Any
from urllib.parse import quote, urlencode, urljoin, urlparse

import aiohttp
from aiohttp import web

try:
    from dotenv import load_dotenv
except ImportError:

    def load_dotenv(path: str | Path = ".env") -> bool:  # type: ignore[misc]
        p = Path(path)
        if not p.exists():
            return False
        for raw_line in p.read_text(encoding="utf-8").splitlines():
            line = raw_line.strip()
            if not line or line.startswith("#") or "=" not in line:
                continue
            k, v = line.split("=", 1)
            k = k.strip()
            v = v.strip().strip('"').strip("'")
            if k and k not in os.environ:
                os.environ[k] = v
        return True


try:
    from zoneinfo import ZoneInfo

    MOSCOW_TZ = ZoneInfo("Europe/Moscow")
except Exception:
    MOSCOW_TZ = timezone(timedelta(hours=3))

HUB_VERSION = "3.0.0"
SCHEMA_VERSION = 1

PORTAL_BASE = "https://dnevnik2.petersburgedu.ru"
ESA_HOST = "esa.petersburgedu.ru"
DNEVNIK_HOST = "dnevnik2.petersburgedu.ru"
PROXY_ALLOWED_HOSTS = frozenset({DNEVNIK_HOST, ESA_HOST})

USER_AGENT = (
    "Mozilla/5.0 (iPhone; CPU iPhone OS 18_7 like Mac OS X) "
    "AppleWebKit/605.1.15 (KHTML, like Gecko) Version/18.7 Mobile/15E148 Safari/604.1"
)
DEFAULT_ICON_URL = (
    "https://raw.githubusercontent.com/klanva/PaperlessDiary-iOS/diary/ios-2.4-bark/"
    "App/Assets.xcassets/AppIcon.appiconset/AppIcon-1024.png"
)

WORK_WEIGHTS: dict[str, float] = {
    "работа на уроке": 1.0,
    "домашнее задание": 1.0,
    "тест": 1.0,
    "чтение наизусть": 1.0,
    "ведение тетради": 1.0,
    "дистанционное занятие": 1.0,
    "электронное обучение": 1.0,
    "самостоятельная работа": 1.2,
    "практическая работа": 1.3,
    "лабораторная работа": 1.3,
    "проверочная работа": 1.3,
    "срезовая работа": 1.3,
    "словарный диктант": 1.4,
    "домашнее сочинение": 1.4,
    "аудирование": 1.4,
    "изложение": 1.4,
    "контрольная работа": 1.5,
    "контрольная практическая работа": 1.5,
    "административная контрольная работа": 1.5,
    "классное сочинение": 1.5,
    "контрольный диктант": 1.5,
    "зачёт": 1.5,
    "зачет": 1.5,
}

SUMMARY_MARKERS = ("четв", "полуг", "годов", "итогов", "триместр", "экзамен", "аттестац")
SUMMARY_EXACT_RE = re.compile(r"(?:^|\s)(?:за\s+год|итог|год)(?:$|\s|[.,])", re.IGNORECASE)
WORK_TYPE_WORD_RE = re.compile(r"(?:^|[\s\-/(])(?:тест|зачет|зачёт)", re.IGNORECASE)
WORK_TYPE_GUARD_MARKERS = (
    "контрольн",
    "диктант",
    "сочинени",
    "изложени",
    "аудировани",
    "проверочн",
    "лабораторн",
    "практическ",
    "самостоятельн",
    "срезов",
    "работа",
)
FINAL_ESTIMATE_TYPES = (34, 35, 23, 24, 25, 26, 27, 28, 29, 30, 31, 32, 33)

WEEKDAYS_RU = ("Пн", "Вт", "Ср", "Чт", "Пт", "Сб", "Вс")
NONE_HW_RE = re.compile(
    r"^(?:-|—|–|\.|нет|не\s*задано|без\s*дз|без\s*домашнего\s*задания|отсутствует|нет\s*дз)\.?$",
    re.IGNORECASE,
)

DIRECT_BACKOFF_SCHEDULE = (60, 180, 600, 1800)

logging.basicConfig(
    level=logging.INFO,
    format="%(asctime)s [%(levelname)s] %(message)s",
    datefmt="%Y-%m-%d %H:%M:%S",
)
log = logging.getLogger("paperlessdiary-hub")


def utc_now_iso() -> str:
    return datetime.now(timezone.utc).strftime("%Y-%m-%dT%H:%M:%SZ")


def env_bool(name: str, default: bool) -> bool:
    raw = os.getenv(name)
    if raw is None or not raw.strip():
        return default
    return raw.strip().lower() in {"1", "true", "yes", "on", "y"}


def env_int(name: str, default: int, minimum: int = 1) -> int:
    raw = os.getenv(name)
    if raw is None or not raw.strip():
        return default
    try:
        return max(minimum, int(raw.strip()))
    except ValueError:
        return default


def env_float(name: str, default: float) -> float:
    raw = os.getenv(name)
    if raw is None or not raw.strip():
        return default
    try:
        return float(raw.strip().replace(",", "."))
    except ValueError:
        return default


def parse_json_dict_env(name: str) -> dict[str, str]:
    raw = (os.getenv(name) or "").strip()
    if not raw:
        return {}
    try:
        obj = json.loads(raw)
        if isinstance(obj, dict):
            return {str(k).strip(): str(v).strip() for k, v in obj.items() if str(k).strip() and str(v).strip()}
    except Exception:
        log.warning("Invalid JSON in %s; ignoring.", name)
    return {}


def parse_bark_destination(server_raw: str, key_raw: str) -> tuple[str, str]:
    server = (server_raw or "https://api.day.app").strip().rstrip("/")
    key = (key_raw or "").strip().strip("/")
    if "://" in key:
        parsed = urlparse(key)
        if parsed.scheme in {"http", "https"} and parsed.netloc:
            server = f"{parsed.scheme}://{parsed.netloc}"
            parts = [p for p in parsed.path.split("/") if p]
            key = parts[0] if parts and parts[0].lower() != "push" else ""
    if "://" not in server:
        server = "https://" + server
    if server.lower().endswith("/push"):
        server = server[:-5].rstrip("/")
    return server, key


def weight_for_type(work_type: str | None) -> float:
    if not work_type:
        return 1.0
    low = work_type.strip().lower()
    if low in WORK_WEIGHTS:
        return WORK_WEIGHTS[low]
    if "контрольн" in low or "сочинени" in low or "зачет" in low or "зачёт" in low:
        return 1.5
    if "диктант" in low or "изложени" in low or "аудировани" in low:
        return 1.4
    if "проверочн" in low or "лабораторн" in low or "практическ" in low or "срезов" in low:
        return 1.3
    if "самостоятельн" in low:
        return 1.2
    return 1.0


def fmt_avg(val: float) -> str:
    return f"{val:.2f}".replace(".", ",")


def fmt_coef(val: float) -> str:
    return f"{val:.1f}".replace(".", ",")


def fmt_rub(val: Decimal) -> str:
    q = val.quantize(Decimal("0.01"))
    if q == q.to_integral_value():
        return f"{int(q)} ₽"
    return f"{q:.2f}".replace(".", ",") + " ₽"


def parse_numeric_mark(item: dict[str, Any]) -> int | None:
    for field in ("estimate_value_code", "estimate_value_name"):
        raw = item.get(field)
        if raw is None:
            continue
        text = str(raw).strip()
        if not text:
            continue
        if "/" in text:
            text = text.split("/", 1)[0].strip()
        text = text.rstrip("+-−").strip()
        if text.isdigit():
            val = int(text)
            if 1 <= val <= 5:
                return val
    return None


def is_period_summary_mark(item: dict[str, Any]) -> bool:
    code = str(item.get("estimate_type_code") or "").strip()
    if code.isdigit():
        num = int(code)
        if (23 <= num <= 35) or (3002 <= num <= 3013):
            return True
    name = str(item.get("estimate_type_name") or "").strip().lower().replace("ё", "е")
    if not name:
        return False
    if any(w in name for w in WORK_TYPE_GUARD_MARKERS) or WORK_TYPE_WORD_RE.search(name):
        return False
    if any(marker in name for marker in SUMMARY_MARKERS):
        return True
    return bool(SUMMARY_EXACT_RE.search(name))


def parse_ru_date(raw: str | None) -> date | None:
    if not raw:
        return None
    text = raw.strip()
    for fmt in ("%d.%m.%Y", "%Y-%m-%d"):
        try:
            return datetime.strptime(text[:10], fmt).date()
        except ValueError:
            pass
    return None


def parse_moscow_datetime(raw: str | None) -> datetime | None:
    if not raw:
        return None
    text = raw.strip()
    if "T" in text:
        iso = text[:-1] + "+00:00" if text.endswith("Z") else text
        try:
            dt = datetime.fromisoformat(iso)
            if dt.tzinfo is None:
                return dt.replace(tzinfo=MOSCOW_TZ)
            return dt.astimezone(MOSCOW_TZ)
        except ValueError:
            pass
    for fmt in ("%d.%m.%Y %H:%M:%S", "%d.%m.%Y %H:%M", "%Y-%m-%d %H:%M:%S", "%Y-%m-%d %H:%M"):
        try:
            return datetime.strptime(text[:19], fmt).replace(tzinfo=MOSCOW_TZ)
        except ValueError:
            pass
    return None


def normalize_gateway_direction(raw: str | None) -> str | None:
    low = (raw or "").strip().lower()
    if low in {"in", "entry", "enter", "вход"} or "вход" in low:
        return "in"
    if low in {"out", "exit", "выход"} or "выход" in low:
        return "out"
    return None


def academic_year_bounds(today: date) -> tuple[str, str]:
    start_year = today.year if today.month >= 8 else today.year - 1
    return f"01.09.{start_year}", f"31.08.{start_year + 1}"


def monday_of_week(d: date) -> date:
    return d - timedelta(days=d.weekday())


def jwt_exp_ts(token: str | None) -> int:
    tok = (token or "").strip()
    parts = tok.split(".")
    if len(parts) != 3:
        return 0
    payload = parts[1].replace("-", "+").replace("_", "/")
    payload += "=" * ((4 - len(payload) % 4) % 4)
    try:
        claims = json.loads(base64.b64decode(payload).decode("utf-8"))
        exp = claims.get("exp")
        if isinstance(exp, (int, float)) and exp > 0:
            return int(exp)
        if isinstance(exp, str) and exp.strip().isdigit():
            return int(exp.strip())
    except Exception:
        return 0
    return 0


def jwt_is_expired(token: str | None, leeway_seconds: int = 300, now_ts: float | None = None) -> bool:
    exp = jwt_exp_ts(token)
    if exp <= 0:
        return False
    now = time.time() if now_ts is None else now_ts
    return now + leeway_seconds >= float(exp)


def should_adopt_jwt(new_jwt: str | None, current_jwt: str | None) -> bool:
    cand = (new_jwt or "").strip()
    cur = (current_jwt or "").strip()
    if not cand:
        return False
    if not cur:
        return True
    if cand == cur:
        return False
    return jwt_exp_ts(cand) > jwt_exp_ts(cur)


def _extract_set_cookie_kv(raw_header: str) -> tuple[str, str] | None:
    head = (raw_header or "").split(";", 1)[0].strip()
    if "=" in head:
        k, v = head.split("=", 1)
        k = k.strip()
        v = v.strip()
        if k:
            return k, v
    jar = SimpleCookie()
    try:
        jar.load(raw_header)
        for name, morsel in jar.items():
            return name.strip(), morsel.value.strip()
    except Exception:
        pass
    return None


def _normalize_dnevnik_cookies(raw: dict[str, str]) -> dict[str, str]:
    out: dict[str, str] = {}
    for k, v in (raw or {}).items():
        ks = str(k or "").strip()
        vs = str(v or "").strip()
        if not ks or not vs:
            continue
        if ks.lower() in {"x-jwt-token", "jwt-token"}:
            out["X-JWT-Token"] = vs
        elif ks.lower() == "sso-key":
            out["sso-key"] = vs
        else:
            out[ks] = vs
    return out


def make_ipv4_connector(limit: int = 32, keepalive_timeout: float = 120.0) -> aiohttp.TCPConnector:
    """Create IPv4-pinned connector with local DNS cache to eliminate IPv6 5s fallback spikes."""
    return aiohttp.TCPConnector(
        family=socket.AF_INET,
        ttl_dns_cache=300,
        limit=limit,
        keepalive_timeout=keepalive_timeout,
    )


def read_cert_expiry_iso(cert_path: str) -> str | None:
    """Parse PEM certificate NotAfter expiry into ISO-8601 UTC string."""
    if not cert_path or not Path(cert_path).exists():
        return None
    try:
        from cryptography import x509  # type: ignore[import-not-found]

        cert = x509.load_pem_x509_certificate(Path(cert_path).read_bytes())
        dt = getattr(cert, "not_valid_after_utc", None) or cert.not_valid_after.replace(tzinfo=timezone.utc)
        return dt.astimezone(timezone.utc).strftime("%Y-%m-%dT%H:%M:%SZ")
    except Exception:
        pass
    try:
        out = subprocess.check_output(
            ["openssl", "x509", "-in", cert_path, "-noout", "-enddate"],
            stderr=subprocess.DEVNULL,
            text=True,
            timeout=3,
        ).strip()
        if "=" in out:
            raw_dt = out.split("=", 1)[1].strip()
            dt = datetime.strptime(raw_dt, "%b %d %H:%M:%S %Y %Z").replace(tzinfo=timezone.utc)
            return dt.strftime("%Y-%m-%dT%H:%M:%SZ")
    except Exception:
        pass
    return None


@dataclass
class Config:
    bark_server: str
    bark_key: str
    bark_level: str
    bark_group: str
    bark_icon: str
    bark_sound: str
    email: str
    password: str
    jwt_token: str
    sso_key: str
    esa_session: str
    dnevnik_cookies_env: dict[str, str]
    esa_cookies_env: dict[str, str]
    diary_transport: str
    diary_proxy: str
    diary_relay_url: str
    diary_relay_secret: str
    diary_shared_sqlite: str
    education_id: int | None
    group_id: int | None
    reg_id: str
    grade_cutoff: float
    use_weights: bool
    low_balance_rub: int
    notify_grades: bool
    notify_gateway: bool
    notify_low_balance: bool
    notify_homework: bool
    homework_days_ahead: int
    poll_school_sec: int
    poll_evening_sec: int
    poll_offhours_sec: int
    slow_poll_every: int
    direct_connect_timeout: float
    direct_read_timeout: float
    relay_timeout: float
    state_path: Path
    hub_db_path: Path
    sync_api_enabled: bool
    sync_api_host: str
    sync_api_port: int
    sync_api_token: str
    tls_cert_path: str
    tls_key_path: str

    @classmethod
    def from_env(cls) -> "Config":
        server, key = parse_bark_destination(
            os.getenv("BARK_SERVER_URL", "https://api.day.app"),
            os.getenv("BARK_DEVICE_KEY", ""),
        )
        raw_edu = (os.getenv("DIARY_EDUCATION_ID") or "").strip()
        edu_id = int(raw_edu) if raw_edu.isdigit() and int(raw_edu) > 0 else None
        raw_grp = (os.getenv("DIARY_GROUP_ID") or "").strip()
        grp_id = int(raw_grp) if raw_grp.isdigit() and int(raw_grp) > 0 else None
        reg_id = (os.getenv("DIARY_REG_ID") or "").strip()

        raw_thresh = (os.getenv("DIARY_ROUNDING_THRESHOLD") or "").strip()
        cutoff = env_float("DIARY_ROUNDING_THRESHOLD", 4.6) if raw_thresh else env_float("GRADE_CUTOFF", 0.60)
        if cutoff >= 4.0:
            cutoff -= 4.0
        elif cutoff >= 3.0:
            cutoff -= 3.0
        elif cutoff >= 2.0:
            cutoff -= 2.0
        cutoff = max(0.50, min(0.90, round(cutoff, 4)))

        transport = (os.getenv("DIARY_TRANSPORT") or "auto").strip().lower()
        if transport not in {"auto", "direct", "relay", "proxy"}:
            transport = "auto"

        state_p = Path(os.getenv("STATE_FILE", "state.json")).resolve()
        hub_db_raw = (os.getenv("HUB_DB_FILE") or "").strip()
        hub_db_p = Path(hub_db_raw).resolve() if hub_db_raw else state_p.with_name("hub.db")

        return cls(
            bark_server=server,
            bark_key=key,
            bark_level=(os.getenv("BARK_LEVEL") or "timeSensitive").strip(),
            bark_group=(os.getenv("BARK_GROUP") or "Дневник").strip(),
            bark_icon=(os.getenv("BARK_ICON_URL") or DEFAULT_ICON_URL).strip(),
            bark_sound=(os.getenv("BARK_SOUND") or "").strip(),
            email=(os.getenv("DIARY_EMAIL") or "").strip(),
            password=(os.getenv("DIARY_PASSWORD") or "").strip(),
            jwt_token=(os.getenv("DIARY_JWT_TOKEN") or "").strip(),
            sso_key=(os.getenv("DIARY_SSO_KEY") or "").strip(),
            esa_session=(os.getenv("DIARY_ESA_SESSION") or "").strip(),
            dnevnik_cookies_env=_normalize_dnevnik_cookies(parse_json_dict_env("DIARY_DNEVNIK_COOKIES_JSON")),
            esa_cookies_env=parse_json_dict_env("DIARY_ESA_COOKIES_JSON"),
            diary_transport=transport,
            diary_proxy=(os.getenv("DIARY_PROXY") or "").strip(),
            diary_relay_url=(os.getenv("DIARY_RELAY_URL") or "").strip(),
            diary_relay_secret=(os.getenv("DIARY_RELAY_SECRET") or "").strip(),
            diary_shared_sqlite=(os.getenv("DIARY_SHARED_SQLITE") or "").strip(),
            education_id=edu_id,
            group_id=grp_id,
            reg_id=reg_id,
            grade_cutoff=cutoff,
            use_weights=env_bool("USE_WEIGHTS", True),
            low_balance_rub=env_int("LOW_BALANCE_RUB", 200, minimum=1),
            notify_grades=env_bool("NOTIFY_GRADES", True),
            notify_gateway=env_bool("NOTIFY_GATEWAY", True),
            notify_low_balance=env_bool("NOTIFY_LOW_BALANCE", True),
            notify_homework=env_bool("NOTIFY_HOMEWORK", True),
            homework_days_ahead=env_int("HOMEWORK_DAYS_AHEAD", 21, minimum=1),
            poll_school_sec=env_int("POLL_SCHOOL_SECONDS", 45, minimum=20),
            poll_evening_sec=env_int("POLL_EVENING_SECONDS", 120, minimum=30),
            poll_offhours_sec=env_int("POLL_OFFHOURS_SECONDS", 300, minimum=60),
            slow_poll_every=env_int("SLOW_POLL_EVERY", 5, minimum=1),
            direct_connect_timeout=max(2.0, env_float("DIRECT_CONNECT_TIMEOUT", 5.0)),
            direct_read_timeout=max(4.0, env_float("DIRECT_READ_TIMEOUT", 15.0)),
            relay_timeout=max(5.0, min(25.0, env_float("RELAY_TIMEOUT", 18.0))),
            state_path=state_p,
            hub_db_path=hub_db_p,
            sync_api_enabled=env_bool("SYNC_API_ENABLED", True),
            sync_api_host=(os.getenv("SYNC_API_HOST") or "0.0.0.0").strip(),
            sync_api_port=env_int("SYNC_API_PORT", 443, minimum=1),
            sync_api_token=(os.getenv("SYNC_API_TOKEN") or "").strip(),
            tls_cert_path=(os.getenv("TLS_CERT_PATH") or "").strip(),
            tls_key_path=(os.getenv("TLS_KEY_PATH") or "").strip(),
        )

    def rounded_grade(self, avg: float) -> int:
        if avg + 1e-6 >= 4.0 + self.grade_cutoff:
            return 5
        if avg + 1e-6 >= 3.0 + self.grade_cutoff:
            return 4
        if avg + 1e-6 >= 2.0 + self.grade_cutoff:
            return 3
        return 2

    def format_average_safe(self, avg: float) -> str:
        formatted = fmt_avg(avg)
        actual = self.rounded_grade(avg)
        if actual < 5:
            boundary = float(actual) + self.grade_cutoff
            if formatted == fmt_avg(boundary) and avg + 1e-6 < boundary:
                if round(avg, 3) < boundary - 1e-6:
                    return f"{avg:.3f}".replace(".", ",")
                return f"<{formatted}"
        return formatted


# ---------------------------------------------------------------------------
# SQLite WAL Store (KV state + Warm Snapshot + Permanent Grade Change Journal)
# ---------------------------------------------------------------------------


class HubStore:
    """Atomic SQLite WAL store for Sync Hub v3."""

    def __init__(self, db_path: Path, legacy_state_path: Path | None = None) -> None:
        self.db_path = db_path
        self.db_path.parent.mkdir(parents=True, exist_ok=True)
        self._conn = sqlite3.connect(str(self.db_path), timeout=10.0, check_same_thread=False)
        self._conn.row_factory = sqlite3.Row
        self._init_schema()
        if legacy_state_path is not None:
            self._migrate_legacy_state_json(legacy_state_path)

    def _init_schema(self) -> None:
        with self._conn:
            self._conn.execute("PRAGMA journal_mode=WAL")
            self._conn.execute("PRAGMA synchronous=NORMAL")
            self._conn.execute("PRAGMA busy_timeout=5000")
            self._conn.execute(
                """
                CREATE TABLE IF NOT EXISTS kv (
                    k TEXT PRIMARY KEY,
                    v TEXT NOT NULL,
                    updated_at TEXT NOT NULL
                )
                """
            )
            self._conn.execute(
                """
                CREATE TABLE IF NOT EXISTS snapshots (
                    id INTEGER PRIMARY KEY CHECK (id = 1),
                    etag TEXT NOT NULL,
                    generated_at TEXT NOT NULL,
                    poll_latency_ms INTEGER NOT NULL,
                    transport TEXT NOT NULL,
                    payload_json TEXT NOT NULL
                )
                """
            )
            self._conn.execute(
                """
                CREATE TABLE IF NOT EXISTS grade_changes (
                    id TEXT PRIMARY KEY,
                    timestamp TEXT NOT NULL,
                    period_key TEXT NOT NULL,
                    subject_name TEXT NOT NULL,
                    kind TEXT NOT NULL,
                    mark_id TEXT NOT NULL,
                    mark_value TEXT NOT NULL,
                    previous_mark_value TEXT,
                    work_type TEXT,
                    weight_coefficient REAL NOT NULL,
                    lesson_date TEXT,
                    average_before REAL,
                    average_after REAL,
                    rounded_before INTEGER,
                    rounded_after INTEGER
                )
                """
            )
            self._conn.execute(
                "CREATE INDEX IF NOT EXISTS idx_grade_changes_ts ON grade_changes (timestamp DESC)"
            )

    def close(self) -> None:
        try:
            self._conn.close()
        except Exception:
            pass

    def journal_mode(self) -> str:
        row = self._conn.execute("PRAGMA journal_mode").fetchone()
        return str(row[0]).lower() if row else ""

    def get_kv(self, key: str, default: Any = None) -> Any:
        row = self._conn.execute("SELECT v FROM kv WHERE k = ?", (key,)).fetchone()
        if not row:
            return default
        try:
            return json.loads(row[0])
        except Exception:
            return default

    def set_kv(self, key: str, value: Any) -> None:
        now_iso = utc_now_iso()
        payload = json.dumps(value, ensure_ascii=False)
        with self._conn:
            self._conn.execute(
                """
                INSERT INTO kv (k, v, updated_at) VALUES (?, ?, ?)
                ON CONFLICT(k) DO UPDATE SET v = excluded.v, updated_at = excluded.updated_at
                """,
                (key, payload, now_iso),
            )

    def load_state(self) -> dict[str, Any]:
        st = self.get_kv("relay_state")
        if isinstance(st, dict):
            st.setdefault("students", {})
            return st
        return {"students": {}}

    def save_state(self, state: dict[str, Any]) -> None:
        self.set_kv("relay_state", state)

    def _migrate_legacy_state_json(self, legacy_path: Path) -> None:
        if self.get_kv("relay_state") is not None:
            return
        if not legacy_path.exists():
            return
        try:
            raw = json.loads(legacy_path.read_text(encoding="utf-8"))
            if isinstance(raw, dict):
                raw.setdefault("students", {})
                self.save_state(raw)
                log.info("Migrated legacy %s into SQLite WAL store %s.", legacy_path, self.db_path)
        except Exception as exc:
            log.warning("Could not migrate legacy state %s: %s", legacy_path, exc)

    def record_grade_changes(self, events: list[dict[str, Any]], max_rows: int = 1000) -> int:
        if not events:
            return 0
        inserted = 0
        with self._conn:
            for ev in events:
                cur = self._conn.execute(
                    """
                    INSERT OR IGNORE INTO grade_changes (
                        id, timestamp, period_key, subject_name, kind, mark_id,
                        mark_value, previous_mark_value, work_type, weight_coefficient,
                        lesson_date, average_before, average_after, rounded_before, rounded_after
                    ) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
                    """,
                    (
                        str(ev["id"]),
                        str(ev["timestamp"]),
                        str(ev["period_key"]),
                        str(ev["subject_name"]),
                        str(ev["kind"]),
                        str(ev["mark_id"]),
                        str(ev["mark_value"]),
                        ev.get("previous_mark_value"),
                        ev.get("work_type"),
                        float(ev.get("weight_coefficient") or 1.0),
                        ev.get("lesson_date"),
                        ev.get("average_before"),
                        ev.get("average_after"),
                        ev.get("rounded_before"),
                        ev.get("rounded_after"),
                    ),
                )
                if cur.rowcount > 0:
                    inserted += 1
            if max_rows > 0:
                self._conn.execute(
                    """
                    DELETE FROM grade_changes
                    WHERE id NOT IN (
                        SELECT id FROM grade_changes ORDER BY timestamp DESC, rowid DESC LIMIT ?
                    )
                    """,
                    (max_rows,),
                )
        return inserted

    def list_grade_changes(self, limit: int = 200) -> list[dict[str, Any]]:
        lim = max(1, min(int(limit), 1000))
        rows = self._conn.execute(
            """
            SELECT id, timestamp, period_key, subject_name, kind, mark_id,
                   mark_value, previous_mark_value, work_type, weight_coefficient,
                   lesson_date, average_before, average_after, rounded_before, rounded_after
            FROM grade_changes
            ORDER BY timestamp DESC, rowid DESC
            LIMIT ?
            """,
            (lim,),
        ).fetchall()
        return [dict(r) for r in rows]

    def count_grade_changes(self) -> int:
        row = self._conn.execute("SELECT COUNT(*) FROM grade_changes").fetchone()
        return int(row[0]) if row else 0

    def save_snapshot(self, snapshot: dict[str, Any]) -> tuple[str, bytes]:
        # Compute stable content ETag ignoring volatile `generated_at` / `poll_latency_ms`
        etag_basis = dict(snapshot)
        etag_basis.pop("generated_at", None)
        etag_basis.pop("poll_latency_ms", None)
        canonical = json.dumps(etag_basis, ensure_ascii=False, sort_keys=True, separators=(",", ":")).encode("utf-8")
        etag = f'"{hashlib.sha256(canonical).hexdigest()[:24]}"'

        payload_text = json.dumps(snapshot, ensure_ascii=False, separators=(",", ":"))
        payload_bytes = payload_text.encode("utf-8")
        with self._conn:
            self._conn.execute(
                """
                INSERT INTO snapshots (id, etag, generated_at, poll_latency_ms, transport, payload_json)
                VALUES (1, ?, ?, ?, ?, ?)
                ON CONFLICT(id) DO UPDATE SET
                    etag = excluded.etag,
                    generated_at = excluded.generated_at,
                    poll_latency_ms = excluded.poll_latency_ms,
                    transport = excluded.transport,
                    payload_json = excluded.payload_json
                """,
                (
                    etag,
                    str(snapshot.get("generated_at") or utc_now_iso()),
                    int(snapshot.get("poll_latency_ms") or 0),
                    str(snapshot.get("transport") or "unknown"),
                    payload_text,
                ),
            )
        return etag, payload_bytes

    def load_snapshot_raw(self) -> tuple[str, bytes, dict[str, Any]] | None:
        row = self._conn.execute(
            "SELECT etag, generated_at, poll_latency_ms, transport, payload_json FROM snapshots WHERE id = 1"
        ).fetchone()
        if not row:
            return None
        payload_text = str(row["payload_json"])
        meta = {
            "etag": str(row["etag"]),
            "generated_at": str(row["generated_at"]),
            "poll_latency_ms": int(row["poll_latency_ms"]),
            "transport": str(row["transport"]),
        }
        return str(row["etag"]), payload_text.encode("utf-8"), meta


# ---------------------------------------------------------------------------
# Async Bark APNs Push Client (IPv4-pinned keep-alive pool)
# ---------------------------------------------------------------------------


class AsyncBarkClient:
    def __init__(self, cfg: Config) -> None:
        self.cfg = cfg
        self._session: aiohttp.ClientSession | None = None

    async def start(self) -> None:
        if self._session is None or self._session.closed:
            self._session = aiohttp.ClientSession(
                connector=make_ipv4_connector(limit=8, keepalive_timeout=120.0),
                timeout=aiohttp.ClientTimeout(total=18.0, connect=5.0),
                headers={"User-Agent": USER_AGENT},
            )

    async def close(self) -> None:
        if self._session is not None and not self._session.closed:
            await self._session.close()
        self._session = None

    async def ping(self) -> tuple[int, str, int]:
        await self.start()
        assert self._session is not None
        t0 = time.monotonic()
        async with self._session.get(f"{self.cfg.bark_server}/ping") as resp:
            text = await resp.text()
            return resp.status, text.strip(), int((time.monotonic() - t0) * 1000)

    async def send(
        self,
        title: str,
        body: str,
        deep_link: str,
        subtitle: str | None = None,
        level: str | None = None,
        group: str | None = None,
    ) -> None:
        if not self.cfg.bark_key:
            raise RuntimeError("BARK_DEVICE_KEY is empty")
        await self.start()
        assert self._session is not None

        payload: dict[str, Any] = {
            "device_key": self.cfg.bark_key,
            "title": title,
            "body": body,
            "url": deep_link,
            "level": level or self.cfg.bark_level,
            "group": group or self.cfg.bark_group,
            "isArchive": 1,
        }
        if subtitle:
            payload["subtitle"] = subtitle
        if self.cfg.bark_icon:
            payload["icon"] = self.cfg.bark_icon
        if self.cfg.bark_sound:
            payload["sound"] = self.cfg.bark_sound

        endpoint = f"{self.cfg.bark_server}/push"
        last_exc: Exception | None = None
        for attempt in range(3):
            try:
                async with self._session.post(endpoint, json=payload) as resp:
                    text = await resp.text()
                    if resp.status in (429, 502, 503, 504) and attempt < 2:
                        await asyncio.sleep(0.8 * (attempt + 1))
                        continue
                    try:
                        data = json.loads(text)
                    except Exception:
                        data = {}
                    if resp.status >= 300 or (isinstance(data, dict) and data.get("code") not in (None, 200)):
                        raise RuntimeError(f"Bark push failed ({resp.status}): {data or text[:200]}")
                    log.info("Bark push delivered [%s]: %s -> %s", payload["group"], title, deep_link)
                    return
            except aiohttp.ClientError as exc:
                last_exc = exc
                if attempt < 2:
                    await self.close()
                    await self.start()
                    await asyncio.sleep(0.8 * (attempt + 1))
                    continue
                raise
        raise last_exc or RuntimeError("Bark push failed")


# ---------------------------------------------------------------------------
# Async Portal Client (IPv4-pinned pools, dual transport, strict SSO refresh)
# ---------------------------------------------------------------------------


@dataclass
class PortalResponse:
    status_code: int
    headers: dict[str, str]
    set_cookies: list[str]
    body_bytes: bytes
    via: str = "direct"

    @property
    def text(self) -> str:
        return self.body_bytes.decode("utf-8", errors="replace")

    def header(self, name: str) -> str | None:
        low = name.lower()
        for k, v in self.headers.items():
            if k.lower() == low:
                return v
        return None

    def json(self) -> Any:
        return json.loads(self.text)

    def raise_for_status(self) -> None:
        if self.status_code >= 400:
            raise RuntimeError(f"HTTP {self.status_code}: {self.text[:200]}")


def is_expired_jwt_response(resp: PortalResponse) -> bool:
    if resp.status_code == 401:
        return True
    if resp.status_code == 403:
        try:
            return isinstance(resp.json(), dict)
        except Exception:
            return False
    if resp.status_code == 500:
        try:
            body = resp.json()
        except Exception:
            return False
        if isinstance(body, dict) and body.get("data") is None:
            if "messages" in body or "validations" in body:
                return True
    return False


def is_geo_block_or_gateway_response(resp: PortalResponse) -> bool:
    if resp.status_code in (502, 503, 504):
        return True
    if resp.status_code in (403, 451):
        ctype = (resp.header("Content-Type") or "").lower()
        if "json" not in ctype:
            try:
                resp.json()
                return False
            except Exception:
                return True
    return False


class AsyncDiaryPortalClient:
    """Async portal client with IPv4 keep-alive pools, circuit-breaker, and single-flight SSO."""

    def __init__(self, cfg: Config, state: dict[str, Any]) -> None:
        self.cfg = cfg
        self._direct_session: aiohttp.ClientSession | None = None
        self._relay_session: aiohttp.ClientSession | None = None
        self._refresh_lock = asyncio.Lock()

        # Direct transport circuit-breaker state (used in `auto` mode)
        self._direct_failures = 0
        self._direct_backoff_step = 0
        self._direct_open_until = 0.0
        self.last_transport_used = cfg.diary_transport

        # In-memory short-TTL caches
        self._students_cache: list[dict[str, Any]] | None = None
        self._students_cache_ts: float = 0.0
        self._periods_cache: dict[int, tuple[date, float, list[dict[str, Any]]]] = {}

        # Auth state (supports v1/v2/v3 state formats)
        self.dnevnik_cookies: dict[str, str] = {}
        self.esa_cookies: dict[str, str] = {}
        self.auth_changed = False
        self._load_initial_auth(state)
        self.sync_from_shared_sqlite()

    async def start(self) -> None:
        if self._direct_session is None or self._direct_session.closed:
            self._direct_session = aiohttp.ClientSession(
                connector=make_ipv4_connector(limit=32, keepalive_timeout=120.0),
                cookie_jar=aiohttp.DummyCookieJar(),
                auto_decompress=True,
                headers={"User-Agent": USER_AGENT},
            )
        if self._relay_session is None or self._relay_session.closed:
            self._relay_session = aiohttp.ClientSession(
                connector=make_ipv4_connector(limit=32, keepalive_timeout=120.0),
                cookie_jar=aiohttp.DummyCookieJar(),
                auto_decompress=True,
                headers={"User-Agent": USER_AGENT},
            )

    async def close(self) -> None:
        for attr in ("_direct_session", "_relay_session"):
            sess = getattr(self, attr, None)
            if sess is not None and not sess.closed:
                await sess.close()
            setattr(self, attr, None)

    def _load_initial_auth(self, state: dict[str, Any]) -> None:
        saved_auth = state.get("auth") or {}
        dnev: dict[str, str] = {}
        esa: dict[str, str] = {}

        dnev.update(self.cfg.dnevnik_cookies_env)
        if self.cfg.sso_key:
            dnev.setdefault("sso-key", self.cfg.sso_key)
        if self.cfg.jwt_token and should_adopt_jwt(self.cfg.jwt_token, dnev.get("X-JWT-Token")):
            dnev["X-JWT-Token"] = self.cfg.jwt_token

        esa.update(self.cfg.esa_cookies_env)
        if self.cfg.esa_session:
            esa.setdefault("session", self.cfg.esa_session)

        if isinstance(saved_auth.get("extra_cookies"), dict):
            for k, v in saved_auth["extra_cookies"].items():
                if k and v:
                    dnev[str(k)] = str(v)
        if saved_auth.get("sso_key"):
            dnev["sso-key"] = str(saved_auth["sso_key"])
        if isinstance(saved_auth.get("dnevnik_cookies"), dict):
            for k, v in _normalize_dnevnik_cookies(saved_auth["dnevnik_cookies"]).items():
                if k == "X-JWT-Token":
                    if should_adopt_jwt(v, dnev.get("X-JWT-Token")):
                        dnev["X-JWT-Token"] = v
                else:
                    dnev[k] = v
        if saved_auth.get("jwt_token") and should_adopt_jwt(str(saved_auth["jwt_token"]), dnev.get("X-JWT-Token")):
            dnev["X-JWT-Token"] = str(saved_auth["jwt_token"]).strip()

        if isinstance(saved_auth.get("esa_cookies"), dict):
            for k, v in saved_auth["esa_cookies"].items():
                if k and v:
                    esa[str(k)] = str(v)

        self.dnevnik_cookies = dnev
        self.esa_cookies = esa

    @property
    def jwt_token(self) -> str:
        return self.dnevnik_cookies.get("X-JWT-Token", "")

    def _adopt_jwt(self, candidate: str | None) -> bool:
        cur = self.dnevnik_cookies.get("X-JWT-Token", "")
        if should_adopt_jwt(candidate, cur):
            self.dnevnik_cookies["X-JWT-Token"] = (candidate or "").strip()
            self.auth_changed = True
            return True
        return False

    def sync_from_shared_sqlite(self) -> bool:
        db_path = self.cfg.diary_shared_sqlite
        if not db_path or not Path(db_path).exists():
            return False
        try:
            con = sqlite3.connect(f"file:{db_path}?mode=ro", uri=True, timeout=3.0)
            try:
                row = con.execute("SELECT v FROM EdiaryState WHERE k='auth'").fetchone()
            finally:
                con.close()
            if not row or not row[0]:
                return False
            auth = json.loads(row[0])
            if not isinstance(auth, dict):
                return False
            dnev = _normalize_dnevnik_cookies(auth.get("dnevnik_cookies") or {})
            esa = {str(k).strip(): str(v).strip() for k, v in (auth.get("esa_cookies") or {}).items() if k and v}
            updated = False
            for k, v in dnev.items():
                if k == "X-JWT-Token":
                    if self._adopt_jwt(v):
                        updated = True
                elif self.dnevnik_cookies.get(k) != v:
                    self.dnevnik_cookies[k] = v
                    self.auth_changed = True
                    updated = True
            for k, v in esa.items():
                if self.esa_cookies.get(k) != v:
                    self.esa_cookies[k] = v
                    self.auth_changed = True
                    updated = True
            return updated
        except Exception as exc:
            log.warning("Could not read shared SQLite session (%s): %s", db_path, exc)
            return False

    def export_auth(self) -> dict[str, Any]:
        dnev = dict(self.dnevnik_cookies)
        esa = dict(self.esa_cookies)
        tok = dnev.get("X-JWT-Token", "")
        extra = {k: v for k, v in dnev.items() if k not in {"X-JWT-Token", "sso-key"}}
        return {
            "dnevnik_cookies": dnev,
            "esa_cookies": esa,
            "jwt_token": tok,
            "sso_key": dnev.get("sso-key", ""),
            "extra_cookies": extra,
            "jwt_exp": jwt_exp_ts(tok),
        }

    @staticmethod
    def _safe_cookie(val: str) -> str:
        val = val.strip()
        if "%" in val:
            return val
        return quote(val, safe="-._~!$&'()*+/:@?")

    @classmethod
    def _format_cookie_header(cls, cookies: dict[str, str]) -> str:
        pairs: list[str] = []
        for k, v in sorted(cookies.items()):
            if not k or not v:
                continue
            pairs.append(f"{k}={cls._safe_cookie(v)}")
        return "; ".join(pairs)

    def _absorb_cookies_for_host(self, host: str, resp: PortalResponse) -> bool:
        host_low = host.lower()
        changed = False
        if host_low == ESA_HOST:
            for raw_c in resp.set_cookies:
                kv = _extract_set_cookie_kv(raw_c)
                if not kv or not kv[1]:
                    continue
                k, v = kv
                if self.esa_cookies.get(k) != v:
                    self.esa_cookies[k] = v
                    self.auth_changed = True
                    changed = True
        elif host_low == DNEVNIK_HOST:
            for raw_c in resp.set_cookies:
                kv = _extract_set_cookie_kv(raw_c)
                if not kv or not kv[1]:
                    continue
                k, v = kv
                if k.lower() in {"x-jwt-token", "jwt-token"}:
                    if self._adopt_jwt(v):
                        changed = True
                elif k.lower() == "sso-key":
                    if self.dnevnik_cookies.get("sso-key") != v:
                        self.dnevnik_cookies["sso-key"] = v
                        self.auth_changed = True
                        changed = True
                elif self.dnevnik_cookies.get(k) != v:
                    self.dnevnik_cookies[k] = v
                    self.auth_changed = True
                    changed = True
            hdr_jwt = resp.header("X-JWT-Token")
            if hdr_jwt and hdr_jwt.strip().startswith("eyJ"):
                if self._adopt_jwt(hdr_jwt.strip()):
                    changed = True
        return changed

    def _is_direct_circuit_open(self, now: float | None = None) -> bool:
        t = time.monotonic() if now is None else now
        return t < self._direct_open_until

    def _record_direct_success(self) -> None:
        if self._direct_failures > 0 or self._direct_backoff_step > 0:
            log.info("Direct transport recovered; closing circuit breaker.")
        self._direct_failures = 0
        self._direct_backoff_step = 0
        self._direct_open_until = 0.0

    def _record_direct_failure(self, reason: str, now: float | None = None) -> None:
        t = time.monotonic() if now is None else now
        self._direct_failures += 1
        if self._direct_failures >= 2:
            idx = min(self._direct_backoff_step, len(DIRECT_BACKOFF_SCHEDULE) - 1)
            cooldown = DIRECT_BACKOFF_SCHEDULE[idx]
            self._direct_open_until = t + cooldown
            self._direct_backoff_step = min(self._direct_backoff_step + 1, len(DIRECT_BACKOFF_SCHEDULE) - 1)
            log.warning(
                "Direct transport failed (%s); circuit breaker open for %ds -> using Yandex relay.",
                reason,
                cooldown,
            )
        else:
            log.warning("Direct transport transient failure (%s); falling back to Yandex relay.", reason)

    async def _reset_relay_session(self) -> None:
        if self._relay_session is not None and not self._relay_session.closed:
            await self._relay_session.close()
        self._relay_session = aiohttp.ClientSession(
            connector=make_ipv4_connector(limit=32, keepalive_timeout=120.0),
            cookie_jar=aiohttp.DummyCookieJar(),
            auto_decompress=True,
            headers={"User-Agent": USER_AGENT},
        )

    async def _send_via_direct(
        self,
        method: str,
        full_url: str,
        req_headers: dict[str, str],
        body_bytes: bytes | None,
        timeout_override: float | None = None,
        allow_redirects: bool = False,
    ) -> PortalResponse:
        await self.start()
        assert self._direct_session is not None
        conn_to = self.cfg.direct_connect_timeout
        read_to = timeout_override if timeout_override is not None else self.cfg.direct_read_timeout
        proxy = self.cfg.diary_proxy if (self.cfg.diary_proxy and self.cfg.diary_transport in {"proxy", "direct"}) else None
        timeout = aiohttp.ClientTimeout(total=conn_to + read_to, sock_connect=conn_to, sock_read=read_to)
        async with self._direct_session.request(
            method.upper(),
            full_url,
            headers=req_headers,
            data=body_bytes,
            allow_redirects=allow_redirects,
            proxy=proxy,
            timeout=timeout,
        ) as resp:
            raw = await resp.read()
            set_cookies = resp.headers.getall("Set-Cookie", [])
            headers = {k: v for k, v in resp.headers.items() if k.lower() != "set-cookie"}
            return PortalResponse(
                status_code=resp.status,
                headers=headers,
                set_cookies=list(set_cookies),
                body_bytes=raw,
                via="direct",
            )

    async def _send_via_relay(
        self,
        method: str,
        full_url: str,
        req_headers: dict[str, str],
        body_bytes: bytes | None,
        timeout_override: float | None = None,
        binary: bool = False,
    ) -> PortalResponse:
        if not self.cfg.diary_relay_url:
            raise RuntimeError("DIARY_RELAY_URL is not configured")
        await self.start()
        req_timeout = min(max(float(timeout_override or self.cfg.relay_timeout), 5.0), 25.0)
        relay_payload: dict[str, Any] = {
            "method": method.upper(),
            "url": full_url,
            "headers": req_headers,
            "timeout": req_timeout,
            "binary": binary,
        }
        if body_bytes is not None:
            try:
                relay_payload["body"] = body_bytes.decode("utf-8")
            except UnicodeDecodeError:
                relay_payload["body"] = base64.b64encode(body_bytes).decode("ascii")
                relay_payload["body_is_base64"] = True

        relay_headers = {"Content-Type": "application/json; charset=utf-8"}
        if self.cfg.diary_relay_secret:
            relay_headers["X-Relay-Secret"] = self.cfg.diary_relay_secret

        timeout = aiohttp.ClientTimeout(total=req_timeout + 8.0, sock_connect=5.0, sock_read=req_timeout + 6.0)
        last_exc: Exception | None = None
        for attempt in range(3):
            try:
                assert self._relay_session is not None
                async with self._relay_session.post(
                    self.cfg.diary_relay_url,
                    json=relay_payload,
                    headers=relay_headers,
                    timeout=timeout,
                ) as rr:
                    raw_text = await rr.text()
                    if rr.status in (429, 502, 503, 504) and attempt < 2:
                        await self._reset_relay_session()
                        await asyncio.sleep(0.8 * (attempt + 1))
                        continue
                    if rr.status >= 400:
                        raise RuntimeError(f"Relay HTTP {rr.status}: {raw_text[:200]}")
                    env = json.loads(raw_text)
                    if "error" in env and "status" not in env:
                        raise RuntimeError(f"Relay error: {env['error']}")
                    raw_body = env.get("body") or ""
                    if env.get("is_base64"):
                        b_out = base64.b64decode(raw_body)
                    else:
                        b_out = str(raw_body).encode("utf-8")
                    return PortalResponse(
                        status_code=int(env.get("status") or 0),
                        headers={str(k): str(v) for k, v in (env.get("headers") or {}).items()},
                        set_cookies=[str(c) for c in (env.get("set_cookies") or [])],
                        body_bytes=b_out,
                        via="relay",
                    )
            except Exception as exc:
                last_exc = exc
                if attempt < 2:
                    await self._reset_relay_session()
                    await asyncio.sleep(0.8 * (attempt + 1))
                    continue
                raise
        raise last_exc or RuntimeError("Relay request failed")

    async def _send_raw(
        self,
        method: str,
        url: str,
        *,
        params: dict[str, Any] | list[tuple[str, Any]] | None = None,
        headers: dict[str, str] | None = None,
        cookies: dict[str, str] | None = None,
        json_body: dict[str, Any] | None = None,
        form_data: dict[str, Any] | None = None,
        raw_body: bytes | None = None,
        timeout: float | None = None,
        allow_redirects: bool = False,
        force_via: str | None = None,
        binary: bool = False,
    ) -> PortalResponse:
        full_url = url
        if params:
            sep = "&" if "?" in full_url else "?"
            full_url = f"{full_url}{sep}{urlencode(params, doseq=True)}"

        req_headers = {"User-Agent": USER_AGENT, **(headers or {})}
        if cookies is not None:
            for k in list(req_headers.keys()):
                if k.lower() == "cookie":
                    del req_headers[k]
            if cookies:
                req_headers["Cookie"] = self._format_cookie_header(cookies)

        body_bytes: bytes | None = raw_body
        if json_body is not None:
            body_bytes = json.dumps(json_body, ensure_ascii=False).encode("utf-8")
            req_headers.setdefault("Content-Type", "application/json; charset=utf-8")
        elif form_data is not None:
            body_bytes = urlencode(form_data, doseq=True).encode("utf-8")
            req_headers.setdefault("Content-Type", "application/x-www-form-urlencoded; charset=utf-8")

        mode = force_via or self.cfg.diary_transport
        has_relay = bool(self.cfg.diary_relay_url)

        if mode == "relay":
            resp = await self._send_via_relay(
                method, full_url, req_headers, body_bytes, timeout_override=timeout, binary=binary
            )
            self.last_transport_used = "relay"
            return resp

        if mode in {"direct", "proxy"} or not has_relay:
            resp = await self._send_via_direct(
                method, full_url, req_headers, body_bytes, timeout_override=timeout, allow_redirects=allow_redirects
            )
            self.last_transport_used = mode
            return resp

        if self._is_direct_circuit_open():
            resp = await self._send_via_relay(
                method, full_url, req_headers, body_bytes, timeout_override=timeout, binary=binary
            )
            self.last_transport_used = "relay"
            return resp

        try:
            resp = await self._send_via_direct(
                method, full_url, req_headers, body_bytes, timeout_override=timeout, allow_redirects=allow_redirects
            )
            if is_geo_block_or_gateway_response(resp):
                self._record_direct_failure(f"HTTP {resp.status_code}")
                resp_fb = await self._send_via_relay(
                    method, full_url, req_headers, body_bytes, timeout_override=timeout, binary=binary
                )
                self.last_transport_used = "relay"
                return resp_fb
            self._record_direct_success()
            self.last_transport_used = "direct"
            return resp
        except (aiohttp.ClientError, asyncio.TimeoutError, OSError) as exc:
            self._record_direct_failure(type(exc).__name__)
            resp_fb = await self._send_via_relay(
                method, full_url, req_headers, body_bytes, timeout_override=timeout, binary=binary
            )
            self.last_transport_used = "relay"
            return resp_fb

    async def login_with_email(self) -> bool:
        if not self.cfg.email or not self.cfg.password:
            return False
        async with self._refresh_lock:
            log.info("Logging into dnevnik2.petersburgedu.ru via email/password...")
            resp = await self._send_raw(
                "POST",
                f"{PORTAL_BASE}/api/user/auth/login",
                cookies={},
                json_body={
                    "type": "email",
                    "login": self.cfg.email,
                    "activation_code": None,
                    "password": self.cfg.password,
                    "_isEmpty": False,
                },
                headers={
                    "Accept": "application/json, text/plain, */*",
                    "X-Requested-With": "XMLHttpRequest",
                },
                timeout=20.0,
            )
            self._absorb_cookies_for_host(DNEVNIK_HOST, resp)
            try:
                body = resp.json()
                data = body.get("data") if isinstance(body, dict) else None
                if isinstance(data, dict):
                    tok = data.get("token") or data.get("jwt")
                    if isinstance(tok, str) and tok.strip():
                        self._adopt_jwt(tok.strip())
            except Exception:
                pass
            return resp.status_code == 200 and bool(self.jwt_token)

    async def refresh_sso(self, failed_jwt: str | None = None) -> bool:
        """
        Single-flight silent SSO refresh:
        1. Empty cookies & no X-JWT-Token to /api/journal/esa/sso-key-url
        2. esa_cookies ONLY to esa.petersburgedu.ru
        3. Only fresh_dnev cookies back to dnevnik2.petersburgedu.ru
        4. Adopt new JWT strictly when jwt_exp_ts(new) > jwt_exp_ts(current)
        """
        async with self._refresh_lock:
            current_jwt = self.dnevnik_cookies.get("X-JWT-Token", "")
            if (
                failed_jwt
                and current_jwt
                and current_jwt != failed_jwt
                and not jwt_is_expired(current_jwt, leeway_seconds=60)
            ):
                return True
            if not self.esa_cookies:
                log.warning("Cannot run silent SSO refresh: esa_cookies is empty.")
                return False

            old_jwt = current_jwt
            old_exp = jwt_exp_ts(old_jwt)
            esa_working = dict(self.esa_cookies)
            log.info("Attempting silent SSO token refresh (current exp=%s)...", old_exp or "none")

            resp = await self._send_raw(
                "GET",
                f"{PORTAL_BASE}/api/journal/esa/sso-key-url",
                params={"p_redirect_url": PORTAL_BASE},
                cookies={},
                headers={
                    "Accept": "application/json, text/plain, */*",
                    "X-Requested-With": "XMLHttpRequest",
                },
                allow_redirects=False,
                timeout=20.0,
            )
            next_url: str | None = None
            try:
                data = resp.json()
                if isinstance(data, dict):
                    next_url = str((data.get("data") or {}).get("url") or "").strip() or None
            except Exception:
                m = re.search(r'"url"\s*:\s*"([^"]+)"', resp.text)
                if m:
                    next_url = m.group(1).replace("\\/", "/")
            if not next_url:
                log.warning("SSO refresh failed: no url returned by sso-key-url (HTTP %s).", resp.status_code)
                return False

            fresh_dnev: dict[str, str] = {}
            for _ in range(10):
                parsed = urlparse(next_url)
                host = (parsed.hostname or "").lower()
                if host not in PROXY_ALLOWED_HOSTS:
                    break

                hop_cookies = esa_working if host == ESA_HOST else fresh_dnev
                hop = await self._send_raw(
                    "GET",
                    next_url,
                    cookies=hop_cookies,
                    allow_redirects=False,
                    timeout=20.0,
                )
                if host == ESA_HOST:
                    for raw_c in hop.set_cookies:
                        kv = _extract_set_cookie_kv(raw_c)
                        if kv and kv[1]:
                            esa_working[kv[0]] = kv[1]
                else:
                    for raw_c in hop.set_cookies:
                        kv = _extract_set_cookie_kv(raw_c)
                        if kv and kv[1]:
                            fresh_dnev[kv[0]] = kv[1]

                self._absorb_cookies_for_host(host, hop)
                loc = (hop.header("Location") or "").strip()
                if 300 <= hop.status_code < 400 and loc:
                    next_url = urljoin(next_url, loc)
                else:
                    break

            new_jwt = self.jwt_token
            new_exp = jwt_exp_ts(new_jwt)
            ok = bool(new_jwt) and (new_exp > old_exp or (old_exp == 0 and new_jwt != old_jwt))
            if ok:
                log.info("Silent SSO refresh succeeded (new exp=%s > old exp=%s).", new_exp, old_exp)
            else:
                log.warning("Silent SSO refresh did not yield a fresher JWT (old_exp=%s, new_exp=%s).", old_exp, new_exp)
            return ok

    async def ensure_session(self) -> None:
        tok = self.jwt_token
        if tok and not jwt_is_expired(tok, leeway_seconds=300):
            return
        if self.sync_from_shared_sqlite():
            tok = self.jwt_token
            if tok and not jwt_is_expired(tok, leeway_seconds=300):
                return
        if await self.refresh_sso(failed_jwt=tok):
            return
        if await self.login_with_email():
            return
        if not self.jwt_token:
            raise RuntimeError(
                "No valid dnevnik2 session. Set DIARY_JWT_TOKEN + DIARY_ESA_SESSION or DIARY_SHARED_SQLITE."
            )

    def _dnevnik_request_headers_and_cookies(self) -> tuple[dict[str, str], dict[str, str], str]:
        cookies = dict(self.dnevnik_cookies)
        tok = cookies.get("X-JWT-Token", "")
        headers = {
            "Accept": "application/json, text/plain, */*",
            "X-Requested-With": "XMLHttpRequest",
        }
        if tok:
            headers["X-JWT-Token"] = tok
        return headers, cookies, tok

    async def api_request(
        self,
        method: str,
        path: str,
        *,
        params: dict[str, Any] | list[tuple[str, Any]] | None = None,
        form_data: dict[str, Any] | None = None,
        json_body: dict[str, Any] | None = None,
        timeout: float = 20.0,
    ) -> dict[str, Any]:
        await self.ensure_session()
        url = f"{PORTAL_BASE}{path}"
        for attempt in range(2):
            headers, cookies, used_jwt = self._dnevnik_request_headers_and_cookies()
            resp = await self._send_raw(
                method,
                url,
                params=params,
                headers=headers,
                cookies=cookies,
                form_data=form_data,
                json_body=json_body,
                timeout=timeout,
            )
            self._absorb_cookies_for_host(DNEVNIK_HOST, resp)
            if is_expired_jwt_response(resp) and attempt == 0:
                log.info("Portal indicated expired JWT (HTTP %s on %s); refreshing session...", resp.status_code, path)
                if self.sync_from_shared_sqlite() and self.jwt_token != used_jwt and not jwt_is_expired(self.jwt_token, 60):
                    continue
                if await self.refresh_sso(failed_jwt=used_jwt) or await self.login_with_email():
                    continue
                raise PermissionError(f"Portal session expired (HTTP {resp.status_code} on {path})")
            resp.raise_for_status()
            parsed = resp.json()
            if not isinstance(parsed, dict):
                raise RuntimeError(f"Unexpected non-object JSON from {path}")
            return parsed
        raise PermissionError("Portal session expired after retry")

    async def proxy_request(
        self,
        method: str,
        url: str,
        headers: dict[str, str] | None = None,
        body_bytes: bytes | None = None,
        use_server_session: bool = True,
    ) -> PortalResponse:
        parsed = urlparse(url)
        host = (parsed.hostname or "").lower()
        if parsed.scheme != "https" or host not in PROXY_ALLOWED_HOSTS:
            raise ValueError(f"Proxy host not allowed: {host or 'empty'}")
        method_up = method.upper()
        if method_up not in {"GET", "POST"}:
            raise ValueError(f"Proxy method not allowed: {method_up}")

        clean_headers = {
            str(k): str(v)
            for k, v in (headers or {}).items()
            if str(k).lower() not in {"host", "content-length", "connection", "accept-encoding"}
        }

        if not use_server_session:
            return await self._send_raw(
                method_up,
                url,
                headers=clean_headers,
                raw_body=body_bytes,
                binary=True,
                timeout=22.0,
            )

        await self.ensure_session()
        for attempt in range(2):
            merged_headers = dict(clean_headers)
            for k in list(merged_headers.keys()):
                if k.lower() in {"cookie", "x-jwt-token"}:
                    del merged_headers[k]

            if host == ESA_HOST:
                cookies = dict(self.esa_cookies)
                used_jwt = ""
            else:
                cookies = dict(self.dnevnik_cookies)
                used_jwt = cookies.get("X-JWT-Token", "")
                if used_jwt:
                    merged_headers["X-JWT-Token"] = used_jwt

            resp = await self._send_raw(
                method_up,
                url,
                headers=merged_headers,
                cookies=cookies,
                raw_body=body_bytes,
                binary=True,
                timeout=22.0,
            )
            self._absorb_cookies_for_host(host, resp)
            if host == DNEVNIK_HOST and is_expired_jwt_response(resp) and attempt == 0:
                if self.sync_from_shared_sqlite() and self.jwt_token != used_jwt and not jwt_is_expired(self.jwt_token, 60):
                    continue
                if await self.refresh_sso(failed_jwt=used_jwt) or await self.login_with_email():
                    continue
            return resp
        raise PermissionError("Proxy session expired")

    async def api_get(self, path: str, params: dict[str, Any] | list[tuple[str, Any]] | None = None) -> dict[str, Any]:
        return await self.api_request("GET", path, params=params)

    async def get_all_pages(
        self, path: str, base_params: list[tuple[str, Any]], max_pages: int = 10
    ) -> list[dict[str, Any]]:
        first_body = await self.api_get(path, params=list(base_params) + [("p_page", "1")])
        data = first_body.get("data")
        if not isinstance(data, dict):
            raise RuntimeError(f"Portal returned invalid data envelope on {path} page 1")
        chunk = data.get("items")
        if not isinstance(chunk, list):
            raise RuntimeError(f"Portal returned non-list items on {path} page 1")
        items: list[dict[str, Any]] = list(chunk)
        last = min(int(data.get("last") or data.get("total_pages") or 1), max_pages)
        if last > 1 and chunk:
            async def _fetch_page(p: int) -> list[dict[str, Any]]:
                b = await self.api_get(path, params=list(base_params) + [("p_page", str(p))])
                d = b.get("data")
                if not isinstance(d, dict) or not isinstance(d.get("items"), list):
                    raise RuntimeError(f"Portal returned invalid data envelope on {path} page {p}")
                return list(d["items"])

            pages = await asyncio.gather(*(_fetch_page(p) for p in range(2, last + 1)))
            for page_items in pages:
                items.extend(page_items)
        return items

    async def fetch_students(self, force_refresh: bool = False) -> list[dict[str, Any]]:
        now = time.monotonic()
        if not force_refresh and self._students_cache and (now - self._students_cache_ts) < 6 * 3600:
            return self._students_cache

        profiles: list[dict[str, Any]] = []
        try:
            children = await self.get_all_pages("/api/journal/person/related-child-list", [])
            for child in children:
                reg_id = str(child.get("hash_uid") or "")
                fname = str(child.get("firstname") or "")
                sname = str(child.get("surname") or "")
                for edu in child.get("educations") or []:
                    edu_id = int(edu.get("education_id") or 0)
                    grp_id = int(edu.get("group_id") or 0)
                    if edu_id <= 0 or grp_id <= 0:
                        continue
                    profiles.append(
                        {
                            "education_id": edu_id,
                            "group_id": grp_id,
                            "group_name": str(edu.get("group_name") or ""),
                            "institution_name": str(edu.get("institution_name") or ""),
                            "name": f"{fname} {sname}".strip(),
                            "reg_id": reg_id,
                            "is_active": edu.get("is_active", True),
                        }
                    )
        except Exception as exc:
            log.warning("related-child-list failed (%s); falling back to related-person-list", exc)

        if not profiles:
            persons = await self.get_all_pages("/api/journal/person/related-person-list", [])
            for p in persons:
                reg_id = str(p.get("hash_uid") or "")
                for edu in p.get("educations") or []:
                    edu_id = int(edu.get("education_id") or 0)
                    grp_id = int(edu.get("group_id") or 0)
                    if edu_id > 0 and grp_id > 0:
                        profiles.append(
                            {
                                "education_id": edu_id,
                                "group_id": grp_id,
                                "group_name": str(edu.get("group_name") or ""),
                                "institution_name": str(edu.get("institution_name") or ""),
                                "name": f"{p.get('firstname', '')} {p.get('surname', '')}".strip(),
                                "reg_id": reg_id,
                                "is_active": edu.get("is_active", True),
                            }
                        )

        active = [p for p in profiles if p.get("is_active", True)]
        result = active or profiles
        if result:
            self._students_cache = result
            self._students_cache_ts = now
        elif self.cfg.education_id and self.cfg.group_id:
            result = [
                {
                    "education_id": self.cfg.education_id,
                    "group_id": self.cfg.group_id,
                    "group_name": "",
                    "institution_name": "",
                    "name": "",
                    "reg_id": self.cfg.reg_id,
                    "is_active": True,
                }
            ]
        return result

    async def fetch_periods(self, group_id: int, today_msk: date, force_refresh: bool = False) -> list[dict[str, Any]]:
        now = time.monotonic()
        cached = self._periods_cache.get(group_id)
        if not force_refresh and cached and cached[0] == today_msk and (now - cached[1]) < 3600:
            return cached[2]
        periods = await self.get_all_pages(
            "/api/group/group/get-list-period",
            [("p_group_ids[]", str(group_id)), ("p_limit", "500")],
            max_pages=5,
        )
        if periods:
            self._periods_cache[group_id] = (today_msk, now, periods)
        return periods

    async def fetch_studied_subjects(self, education_id: int, group_id: int) -> list[dict[str, Any]]:
        return await self.get_all_pages(
            "/api/journal/subject/list-studied",
            [
                ("p_educations[]", str(education_id)),
                ("p_groups[]", str(group_id)),
                ("p_limit", "500"),
            ],
            max_pages=5,
        )

    async def fetch_timetable(self, education_id: int, week_from: date, week_to: date) -> list[dict[str, Any]]:
        return await self.get_all_pages(
            "/api/journal/schedule/list-by-education",
            [
                ("p_limit", "500"),
                ("p_datetime_from", f"{week_from.strftime('%d.%m.%Y')} 00:00:00"),
                ("p_datetime_to", f"{week_to.strftime('%d.%m.%Y')} 23:59:59"),
                ("p_educations[]", str(education_id)),
            ],
            max_pages=5,
        )

    async def fetch_lessons_range(self, education_id: int, from_day: date, to_day: date) -> list[dict[str, Any]]:
        return await self.get_all_pages(
            "/api/journal/lesson/list-by-education",
            [
                ("p_limit", "500"),
                ("p_educations[]", str(education_id)),
                ("p_datetime_from", f"{from_day.strftime('%d.%m.%Y')} 00:00:00"),
                ("p_datetime_to", f"{to_day.strftime('%d.%m.%Y')} 23:59:59"),
            ],
            max_pages=15,
        )

    async def fetch_period_marks(self, education_id: int, date_from: str, date_to: str) -> list[dict[str, Any]]:
        return await self.get_all_pages(
            "/api/journal/estimate/table",
            [
                ("p_educations[]", str(education_id)),
                ("p_date_from", date_from),
                ("p_date_to", date_to),
                ("p_limit", "1000"),
            ],
            max_pages=15,
        )

    async def fetch_final_grades(self, education_id: int, today_msk: date) -> list[dict[str, Any]]:
        d_from, d_to = academic_year_bounds(today_msk)
        params: list[tuple[str, Any]] = [("p_estimate_types[]", str(t)) for t in FINAL_ESTIMATE_TYPES]
        params.extend(
            [
                ("p_limit", "999"),
                ("p_educations[]", str(education_id)),
                ("p_date_from", d_from),
                ("p_date_to", d_to),
            ]
        )
        return await self.get_all_pages("/api/journal/estimate/table", params, max_pages=10)

    async def fetch_gateway_events(self, education_id: int, limit: int = 30) -> list[dict[str, Any]]:
        body = await self.api_get(
            "/api/journal/acs/list",
            params=[("p_limit", str(limit)), ("p_page", "1"), ("p_education", str(education_id))],
        )
        return (body.get("data") or {}).get("items") or []

    async def fetch_food_accounts(self, reg_id: str) -> list[dict[str, Any]]:
        if not reg_id:
            return []
        body = await self.api_request(
            "POST",
            "/fps/api/netrika/mobile/v1/accounts/",
            form_data={"RegId": reg_id},
            timeout=20.0,
        )
        return body.get("accounts") or (body.get("data") or {}).get("accounts") or []

    async def fetch_food_sales(self, reg_id: str, from_day: date, to_day: date) -> list[dict[str, Any]]:
        if not reg_id:
            return []
        body = await self.api_request(
            "POST",
            "/fps/api/netrika/mobile/v1/sales/",
            form_data={
                "RegId": reg_id,
                "dateFrom": from_day.isoformat(),
                "dateTo": to_day.isoformat(),
            },
            timeout=20.0,
        )
        return body.get("sales") or (body.get("data") or {}).get("sales") or []


# ---------------------------------------------------------------------------
# Pure Evaluators (Zero Batching + Grade Change Journal + HW/Gateway/Food)
# ---------------------------------------------------------------------------


def pick_current_period(periods: list[dict[str, Any]], today: date) -> dict[str, Any] | None:
    study = [p for p in periods if "каникул" not in str(p.get("name") or "").lower()]
    if not study:
        return None
    active: list[tuple[date, int, dict[str, Any]]] = []
    for p in study:
        s = parse_ru_date(p.get("date_from"))
        e = parse_ru_date(p.get("date_to"))
        if s and e and s <= today <= e:
            span = (e - s).days
            active.append((e, span, p))
    if active:
        # Prefer shortest active leaf period (quarter over half-year/year when end dates match)
        active.sort(key=lambda tup: (tup[0], tup[1]))
        return active[0][2]
    study_dated = [(parse_ru_date(p.get("date_to")) or today, p) for p in study]
    study_dated.sort(key=lambda pair: pair[0], reverse=True)
    for end_d, p in study_dated:
        if end_d <= today:
            return p
    return study[-1]


def _normalize_mark_record(raw: dict[str, Any]) -> dict[str, Any] | None:
    mid = int(raw.get("id") or 0)
    val = parse_numeric_mark(raw)
    if mid <= 0 or val is None or is_period_summary_mark(raw):
        return None
    work_type = str(raw.get("estimate_type_name") or "").strip()
    subject = str(raw.get("subject_name") or "Предмет").strip() or "Предмет"
    comment = str(raw.get("estimate_comment") or "").strip()
    lesson_date = str(raw.get("date") or raw.get("lesson_date") or "").strip()
    weight = weight_for_type(work_type)
    return {
        "id": mid,
        "val": val,
        "subject": subject,
        "work_type": work_type,
        "weight": weight,
        "comment": comment,
        "date": lesson_date,
    }


def weighted_average(records: list[dict[str, Any]], use_weights: bool) -> float | None:
    total_w = 0.0
    total_s = 0.0
    for rec in records:
        val = rec.get("val")
        if not isinstance(val, int) or not (1 <= val <= 5):
            continue
        w = float(rec.get("weight") or 1.0) if use_weights else 1.0
        total_w += w
        total_s += val * w
    return (total_s / total_w) if total_w > 0 else None


def _format_avg_delta(cfg: Config, before_avg: float | None, after_avg: float | None) -> str:
    if before_avg is not None and after_avg is not None:
        b_str = cfg.format_average_safe(before_avg)
        a_str = cfg.format_average_safe(after_avg)
        base = f"Средний: {b_str} → {a_str}"
        bg = cfg.rounded_grade(before_avg)
        ag = cfg.rounded_grade(after_avg)
        if ag > bg:
            return f"{base} · вышел на «{ag}»"
        if ag < bg:
            return f"{base} · снизился до «{ag}»"
        return base
    if after_avg is not None:
        return f"Средний: {cfg.format_average_safe(after_avg)}"
    if before_avg is not None:
        return f"Средний: {cfg.format_average_safe(before_avg)} → —"
    return "Средний: —"


def evaluate_marks_with_events(
    cfg: Config,
    stu_state: dict[str, Any],
    period_id: int,
    raw_marks: list[dict[str, Any]],
    *,
    fetch_trusted: bool = True,
    now_iso: str | None = None,
) -> tuple[list[dict[str, str]], list[dict[str, Any]]]:
    """
    Compare current period marks against previous snapshot.
    Returns `(bark_pushes, grade_change_events)` — strictly 1 event = 1 separate push.
    """
    period_key = f"p_{period_id}"
    v2_store: dict[str, dict[str, dict[str, Any]]] = stu_state.setdefault("period_marks", {})
    legacy_baselines: dict[str, list[int]] = stu_state.get("mark_baselines") or {}
    legacy_values: dict[str, dict[str, int]] = stu_state.get("mark_values") or {}

    current_map: dict[int, dict[str, Any]] = {}
    for raw in raw_marks:
        rec = _normalize_mark_record(raw)
        if rec is None or rec["id"] in current_map:
            continue
        current_map[rec["id"]] = rec

    has_v2 = period_key in v2_store
    has_legacy = period_key in legacy_baselines

    if not has_v2 and not has_legacy:
        if not fetch_trusted:
            return [], []
        v2_store[period_key] = {str(mid): rec for mid, rec in sorted(current_map.items())}
        stu_state.setdefault("mark_baselines", {})[period_key] = sorted(current_map.keys())
        stu_state.setdefault("mark_values", {})[period_key] = {str(mid): rec["val"] for mid, rec in current_map.items()}
        log.info("Established silent marks baseline for %s (%d marks).", period_key, len(current_map))
        return [], []

    migrating_from_legacy = False
    if has_v2:
        prev_map: dict[int, dict[str, Any]] = {
            int(k): dict(v) for k, v in (v2_store.get(period_key) or {}).items() if str(k).isdigit()
        }
    else:
        migrating_from_legacy = True
        prev_ids = set(int(x) for x in (legacy_baselines.get(period_key) or []))
        prev_vals = {int(k): int(v) for k, v in (legacy_values.get(period_key) or {}).items() if str(k).isdigit()}
        prev_map = {}
        for mid in prev_ids:
            if mid in current_map:
                hydrated = dict(current_map[mid])
                if mid in prev_vals:
                    hydrated["val"] = prev_vals[mid]
                prev_map[mid] = hydrated
        log.info(
            "Hydrated legacy marks baseline for %s (%d existing marks preserved without re-notification).",
            period_key,
            len(prev_map),
        )

    if not fetch_trusted:
        log.warning("Skipping marks diff for %s: fetch marked untrusted.", period_key)
        return [], []

    if len(prev_map) > 0 and len(current_map) == 0:
        log.warning(
            "Skipping marks diff for %s: empty payload received while %d marks existed (false-removal guard).",
            period_key,
            len(prev_map),
        )
        return [], []

    can_detect_removals = not migrating_from_legacy
    if can_detect_removals and len(prev_map) >= 5 and len(current_map) < len(prev_map) * 0.5:
        log.warning(
            "Suppressing removals for %s: mark count dropped sharply (%d -> %d); keeping previous snapshot.",
            period_key,
            len(prev_map),
            len(current_map),
        )
        return [], []

    events_by_subject: dict[str, list[tuple[str, int, dict[str, Any] | None, dict[str, Any] | None]]] = {}

    if can_detect_removals:
        for mid in sorted(prev_map.keys()):
            if mid not in current_map:
                old_rec = prev_map[mid]
                events_by_subject.setdefault(old_rec["subject"], []).append(("removed", mid, old_rec, None))

    for mid in sorted(current_map.keys()):
        new_rec = current_map[mid]
        if mid not in prev_map:
            events_by_subject.setdefault(new_rec["subject"], []).append(("added", mid, None, new_rec))
        elif prev_map[mid]["val"] != new_rec["val"]:
            events_by_subject.setdefault(new_rec["subject"], []).append(("corrected", mid, prev_map[mid], new_rec))

    v2_store[period_key] = {str(mid): rec for mid, rec in sorted(current_map.items())}
    stu_state.setdefault("mark_baselines", {})[period_key] = sorted(current_map.keys())
    stu_state.setdefault("mark_values", {})[period_key] = {str(mid): rec["val"] for mid, rec in current_map.items()}

    if not events_by_subject:
        return [], []

    ts_iso = now_iso or utc_now_iso()
    pushes: list[dict[str, str]] = []
    change_events: list[dict[str, Any]] = []

    for subj in sorted(events_by_subject.keys()):
        working: dict[int, dict[str, Any]] = {
            mid: dict(rec) for mid, rec in prev_map.items() if rec.get("subject") == subj
        }
        group_name = f"Оценки · {subj}"

        for kind, mid, old_rec, new_rec in events_by_subject[subj]:
            before_avg = weighted_average(list(working.values()), cfg.use_weights)
            rounded_before = cfg.rounded_grade(before_avg) if before_avg is not None else None

            if kind == "removed" and old_rec is not None:
                working.pop(mid, None)
                after_avg = weighted_average(list(working.values()), cfg.use_weights)
                rounded_after = cfg.rounded_grade(after_avg) if after_avg is not None else None
                weight = float(old_rec.get("weight") or 1.0)
                coef = fmt_coef(weight)
                work_type = old_rec.get("work_type") or "Оценка"
                comment = old_rec.get("comment") or ""
                subtitle_base = f"{work_type} (×{coef})"
                subtitle = f"{subtitle_base} · {comment}" if comment else subtitle_base
                avg_delta = _format_avg_delta(cfg, before_avg, after_avg)
                pushes.append(
                    {
                        "title": f"Убрали оценку {old_rec['val']}: {subj}",
                        "subtitle": subtitle,
                        "body": f"Убрали оценку {old_rec['val']} ({work_type}, ×{coef}) · {avg_delta}",
                        "url": f"paperlessdiary://grades?period={period_id}&subject={quote(subj)}",
                        "group": group_name,
                    }
                )
                change_events.append(
                    {
                        "id": f"srv-{period_key}-removed-{mid}-{ts_iso}",
                        "timestamp": ts_iso,
                        "period_key": period_key,
                        "subject_name": subj,
                        "kind": "removed",
                        "mark_id": str(mid),
                        "mark_value": str(old_rec["val"]),
                        "previous_mark_value": None,
                        "work_type": old_rec.get("work_type") or None,
                        "weight_coefficient": weight,
                        "lesson_date": old_rec.get("date") or None,
                        "average_before": round(before_avg, 4) if before_avg is not None else None,
                        "average_after": round(after_avg, 4) if after_avg is not None else None,
                        "rounded_before": rounded_before,
                        "rounded_after": rounded_after,
                    }
                )
            elif kind == "corrected" and old_rec is not None and new_rec is not None:
                working[mid] = dict(new_rec)
                after_avg = weighted_average(list(working.values()), cfg.use_weights)
                rounded_after = cfg.rounded_grade(after_avg) if after_avg is not None else None
                weight = float(new_rec.get("weight") or 1.0)
                coef = fmt_coef(weight)
                work_type = new_rec.get("work_type") or "Оценка"
                comment = new_rec.get("comment") or ""
                subtitle_base = f"{work_type} (×{coef})"
                subtitle = f"{subtitle_base} · {comment}" if comment else subtitle_base
                avg_delta = _format_avg_delta(cfg, before_avg, after_avg)
                val_delta = f"{old_rec['val']} → {new_rec['val']}"
                pushes.append(
                    {
                        "title": f"Исправлена оценка: {subj} — {val_delta}",
                        "subtitle": subtitle,
                        "body": f"Оценка {val_delta} ({work_type}, ×{coef}) · {avg_delta}",
                        "url": f"paperlessdiary://grades?period={period_id}&mark={mid}",
                        "group": group_name,
                    }
                )
                change_events.append(
                    {
                        "id": f"srv-{period_key}-corrected-{mid}-{old_rec['val']}-{new_rec['val']}-{ts_iso}",
                        "timestamp": ts_iso,
                        "period_key": period_key,
                        "subject_name": subj,
                        "kind": "corrected",
                        "mark_id": str(mid),
                        "mark_value": str(new_rec["val"]),
                        "previous_mark_value": str(old_rec["val"]),
                        "work_type": new_rec.get("work_type") or None,
                        "weight_coefficient": weight,
                        "lesson_date": new_rec.get("date") or None,
                        "average_before": round(before_avg, 4) if before_avg is not None else None,
                        "average_after": round(after_avg, 4) if after_avg is not None else None,
                        "rounded_before": rounded_before,
                        "rounded_after": rounded_after,
                    }
                )
            elif kind == "added" and new_rec is not None:
                working[mid] = dict(new_rec)
                after_avg = weighted_average(list(working.values()), cfg.use_weights)
                rounded_after = cfg.rounded_grade(after_avg) if after_avg is not None else None
                weight = float(new_rec.get("weight") or 1.0)
                coef = fmt_coef(weight)
                work_type = new_rec.get("work_type") or "Оценка"
                comment = new_rec.get("comment") or ""
                subtitle_base = f"{work_type} (×{coef})"
                subtitle = f"{subtitle_base} · {comment}" if comment else subtitle_base
                avg_delta = _format_avg_delta(cfg, before_avg, after_avg)
                pushes.append(
                    {
                        "title": f"Новая оценка: {subj} — {new_rec['val']}",
                        "subtitle": subtitle,
                        "body": f"Оценка {new_rec['val']} ({work_type}, ×{coef}) · {avg_delta}",
                        "url": f"paperlessdiary://grades?period={period_id}&mark={mid}",
                        "group": group_name,
                    }
                )
                change_events.append(
                    {
                        "id": f"srv-{period_key}-added-{mid}-{new_rec['val']}-{ts_iso}",
                        "timestamp": ts_iso,
                        "period_key": period_key,
                        "subject_name": subj,
                        "kind": "added",
                        "mark_id": str(mid),
                        "mark_value": str(new_rec["val"]),
                        "previous_mark_value": None,
                        "work_type": new_rec.get("work_type") or None,
                        "weight_coefficient": weight,
                        "lesson_date": new_rec.get("date") or None,
                        "average_before": round(before_avg, 4) if before_avg is not None else None,
                        "average_after": round(after_avg, 4) if after_avg is not None else None,
                        "rounded_before": rounded_before,
                        "rounded_after": rounded_after,
                    }
                )

    return pushes, change_events


def evaluate_marks(
    cfg: Config,
    stu_state: dict[str, Any],
    period_id: int,
    raw_marks: list[dict[str, Any]],
    *,
    fetch_trusted: bool = True,
) -> list[dict[str, str]]:
    pushes, _ = evaluate_marks_with_events(cfg, stu_state, period_id, raw_marks, fetch_trusted=fetch_trusted)
    return pushes


def evaluate_gateway(
    stu_state: dict[str, Any],
    events: list[dict[str, Any]],
    today_msk: date,
    school_name: str,
) -> list[dict[str, str]]:
    seen_set = set(stu_state.get("seen_gateway_ids") or [])
    has_baseline = bool(stu_state.get("has_gateway_baseline", False))

    parsed: list[tuple[datetime, str, str]] = []
    for ev in events:
        dt = parse_moscow_datetime(ev.get("datetime"))
        direction = normalize_gateway_direction(ev.get("direction"))
        if not dt or not direction:
            continue
        eid = f"{dt.strftime('%Y-%m-%d %H:%M')}|{direction}"
        parsed.append((dt, direction, eid))

    parsed.sort(key=lambda row: row[0])
    all_ids = {row[2] for row in parsed}

    if not has_baseline:
        stu_state["has_gateway_baseline"] = True
        stu_state["seen_gateway_ids"] = sorted(all_ids)
        log.info("Established silent turnstile baseline (%d events).", len(all_ids))
        return []

    pushes: list[dict[str, str]] = []
    for dt, direction, eid in parsed:
        if eid in seen_set:
            continue
        seen_set.add(eid)
        if dt.date() != today_msk:
            continue
        hm = dt.strftime("%H:%M")
        if direction == "in":
            pushes.append(
                {
                    "title": f"Вошёл в школу · {hm}",
                    "subtitle": school_name,
                    "body": "Отметка на турникете проходной.",
                    "url": "paperlessdiary://gateway",
                    "group": "Проходная",
                }
            )
        else:
            pushes.append(
                {
                    "title": f"Вышел из школы · {hm}",
                    "subtitle": school_name,
                    "body": "Отметка на турникете проходной.",
                    "url": "paperlessdiary://gateway",
                    "group": "Проходная",
                }
            )

    stu_state["seen_gateway_ids"] = sorted(seen_set)[-200:]
    return pushes


def evaluate_low_balance(
    cfg: Config,
    stu_state: dict[str, Any],
    accounts: list[dict[str, Any]],
    today_msk: date,
) -> list[dict[str, str]]:
    if not accounts:
        return []
    total = Decimal("0")
    valid = 0
    for acc in accounts:
        raw = str(acc.get("sum") if acc.get("sum") not in (None, "") else acc.get("balance") or "")
        cleaned = raw.replace("\u00a0", "").replace(" ", "").replace(",", ".")
        try:
            total += Decimal(cleaned)
            valid += 1
        except InvalidOperation:
            continue
    if valid == 0:
        return []
    today_iso = today_msk.isoformat()
    if total >= Decimal(cfg.low_balance_rub):
        return []
    if stu_state.get("last_low_balance_day") == today_iso:
        return []
    stu_state["last_low_balance_day"] = today_iso
    return [
        {
            "title": "Низкий баланс карты питания",
            "subtitle": "Школьная карта",
            "body": f"Осталось {fmt_rub(total)} (порог {cfg.low_balance_rub} ₽).",
            "url": "paperlessdiary://food",
            "group": "Питание",
        }
    ]


def _is_none_hw(text: str) -> bool:
    t = re.sub(r"\s+", " ", (text or "").strip())
    return not t or bool(NONE_HW_RE.match(t))


def _extract_lesson_homework(lesson: dict[str, Any]) -> dict[str, Any] | None:
    if lesson.get("is_cancelled") or lesson.get("is_canceled") or lesson.get("cancelled"):
        return None
    dt_from = str(lesson.get("datetime_from") or "").strip()
    lesson_dt = parse_moscow_datetime(dt_from)
    if not lesson_dt:
        d = parse_ru_date(dt_from)
        if not d:
            return None
        lesson_date = d
    else:
        lesson_date = lesson_dt.date()

    subject = str(lesson.get("subject_name") or "").strip() or "Предмет"
    subject_id = str(lesson.get("subject_id") or subject).strip()
    number = int(lesson.get("number") or 0)

    hw_texts: list[str] = []
    file_names: list[str] = []
    for task in lesson.get("tasks") or []:
        if not isinstance(task, dict):
            continue
        kind = str(task.get("task_kind_code") or "").strip().lower()
        if kind and kind != "homework":
            continue
        tname = str(task.get("task_name") or "").strip()
        if tname and not _is_none_hw(tname):
            hw_texts.append(tname)
        for f in task.get("files") or []:
            if isinstance(f, dict):
                fname = str(f.get("file_name") or "").strip()
                if fname:
                    file_names.append(fname)

    if not hw_texts and not file_names:
        return None

    combined_text = "\n".join(hw_texts).strip()
    norm_text = re.sub(r"\s+", " ", combined_text).strip().lower()
    norm_files = sorted(f.lower() for f in file_names)
    fp_src = f"{norm_text}|{'|'.join(norm_files)}"
    fp = hashlib.sha256(fp_src.encode("utf-8")).hexdigest()[:16]

    lesson_date_iso = lesson_date.isoformat()
    key = f"{lesson_date_iso}|{subject_id}|{number}"
    return {
        "key": key,
        "date": lesson_date,
        "date_iso": lesson_date_iso,
        "subject": subject,
        "text": combined_text,
        "files": file_names,
        "hash": fp,
    }


def _truncate_hw(text: str, files: list[str], limit: int = 220) -> str:
    clean = re.sub(r"\s+", " ", text).strip()
    if len(clean) > limit:
        clean = clean[: limit - 1].rstrip() + "…"
    if files:
        suffix = f"📎 {len(files)} файл(а)" if len(files) > 1 else f"📎 {files[0]}"
        return f"{clean} · {suffix}" if clean else suffix
    return clean


def evaluate_homework(
    stu_state: dict[str, Any],
    lessons: list[dict[str, Any]],
    today_msk: date,
) -> list[dict[str, str]]:
    seen: dict[str, dict[str, str]] = stu_state.setdefault("homework_seen", {})
    has_baseline = bool(stu_state.get("has_homework_baseline", False))

    upcoming: dict[str, dict[str, Any]] = {}
    for lesson in lessons:
        parsed = _extract_lesson_homework(lesson)
        if not parsed or parsed["date"] < today_msk:
            continue
        existing = upcoming.get(parsed["key"])
        if existing is None or len(parsed["text"]) > len(existing["text"]):
            upcoming[parsed["key"]] = parsed

    if not has_baseline:
        stu_state["has_homework_baseline"] = True
        for key, item in upcoming.items():
            seen[key] = {"hash": item["hash"], "date": item["date_iso"], "subject": item["subject"]}
        log.info("Established silent homework baseline (%d upcoming tasks).", len(upcoming))
        return []

    pushes: list[dict[str, str]] = []
    for key in sorted(upcoming.keys()):
        item = upcoming[key]
        prev = seen.get(key)
        if prev and prev.get("hash") == item["hash"]:
            continue

        is_update = prev is not None
        seen[key] = {"hash": item["hash"], "date": item["date_iso"], "subject": item["subject"]}
        wd = WEEKDAYS_RU[item["date"].weekday()]
        date_label = f"На {item['date'].strftime('%d.%m')} ({wd})"
        title = f"Обновлено ДЗ: {item['subject']}" if is_update else f"Новое ДЗ: {item['subject']}"
        pushes.append(
            {
                "title": title,
                "subtitle": date_label,
                "body": _truncate_hw(item["text"], item["files"]),
                "url": f"paperlessdiary://diary?date={item['date_iso']}",
                "group": "Домашние задания",
            }
        )

    cutoff_iso = (today_msk - timedelta(days=7)).isoformat()
    for k in list(seen.keys()):
        if str(seen[k].get("date") or "") < cutoff_iso:
            del seen[k]

    return pushes


def next_sleep_seconds(cfg: Config, now_msk: datetime | None = None) -> int:
    """Adaptive cadence: 45s school (07:30-17:30 Mon-Sat), 120s evening (17:30-22:30), 300s night/Sunday."""
    now = now_msk or datetime.now(MOSCOW_TZ)
    minutes = now.hour * 60 + now.minute
    if now.weekday() < 6 and (7 * 60 + 30) <= minutes < (17 * 60 + 30):
        return cfg.poll_school_sec
    if (17 * 60 + 30) <= minutes < (22 * 60 + 30):
        return cfg.poll_evening_sec
    return cfg.poll_offhours_sec


# ---------------------------------------------------------------------------
# Sync Hub Coordinator (Single-flight Polling + Warm Cache + HTTPS API)
# ---------------------------------------------------------------------------


class SyncHubEngine:
    """Coordinates async polling, SQLite WAL persistence, Bark delivery, and HTTP API."""

    def __init__(
        self,
        cfg: Config,
        store: HubStore,
        portal: AsyncDiaryPortalClient,
        bark: AsyncBarkClient,
    ) -> None:
        self.cfg = cfg
        self.store = store
        self.portal = portal
        self.bark = bark
        self.state = store.load_state()

        self.started_monotonic = time.monotonic()
        self.cycle_count = 0
        self.last_poll_at: str | None = None
        self.last_poll_ms: int = 0
        self.last_error: str | None = None
        self.marks_count: int = 0

        # Cached slow-changing datasets (refreshed every N cycles or on force=True)
        self._cached_studied_subjects: list[dict[str, Any]] = []
        self._cached_final_grades: list[dict[str, Any]] = []
        self._cached_food_sales: list[dict[str, Any]] = []
        self._cached_timetable: list[dict[str, Any]] = []

        # Warm in-memory snapshot & pre-compressed gzip cache for sub-ms API reads
        self._snapshot_etag: str | None = None
        self._snapshot_bytes: bytes | None = None
        self._snapshot_gzip: bytes | None = None
        self._load_persisted_snapshot()

        # Single-flight lock so concurrent POST /v1/refresh coalesce into 1 portal poll
        self._poll_inflight: asyncio.Task[dict[str, Any]] | None = None

    def _load_persisted_snapshot(self) -> None:
        loaded = self.store.load_snapshot_raw()
        if not loaded:
            return
        etag, raw_bytes, meta = loaded
        self._snapshot_etag = etag
        self._snapshot_bytes = raw_bytes
        self._snapshot_gzip = gzip.compress(raw_bytes, compresslevel=5)
        self.last_poll_at = meta["generated_at"]
        self.last_poll_ms = meta["poll_latency_ms"]
        try:
            snap = json.loads(raw_bytes.decode("utf-8"))
            self.marks_count = len(snap.get("marks") or [])
            self._cached_studied_subjects = list(snap.get("studied_subjects") or [])
            self._cached_final_grades = list(snap.get("final_grades") or [])
            self._cached_food_sales = list(snap.get("food_sales") or [])
            self._cached_timetable = list(snap.get("timetable") or [])
        except Exception:
            pass

    async def poll_once(self, force_all: bool = False) -> dict[str, Any]:
        """Single-flight poll: concurrent callers await the same in-flight cycle."""
        if self._poll_inflight is not None and not self._poll_inflight.done():
            return await self._poll_inflight
        task = asyncio.create_task(self._run_poll_cycle(force_all=force_all))
        self._poll_inflight = task
        try:
            return await task
        finally:
            if self._poll_inflight is task:
                self._poll_inflight = None

    async def _run_poll_cycle(self, force_all: bool = False) -> dict[str, Any]:
        t0 = time.monotonic()
        self.cycle_count += 1
        today_msk = datetime.now(MOSCOW_TZ).date()
        fetch_slow = force_all or self.cycle_count == 1 or (self.cycle_count % self.cfg.slow_poll_every == 0)

        await self.portal.ensure_session()
        students = await self.portal.fetch_students(force_refresh=force_all)
        if not students:
            err = "Portal returned no students"
            self.last_error = err
            log.warning(err)
            return {"ok": False, "pushes": 0, "errors": [err], "elapsed_ms": int((time.monotonic() - t0) * 1000)}

        if self.cfg.education_id:
            selected = [s for s in students if int(s["education_id"]) == self.cfg.education_id] or [students[0]]
        else:
            selected = [students[0]]

        stu = selected[0]
        edu_id = int(stu["education_id"])
        grp_id = int(stu["group_id"])
        reg_id = str(stu.get("reg_id") or self.cfg.reg_id or "")
        school_name = str(stu.get("institution_name") or "")

        students_state = self.state.setdefault("students", {})
        stu_state = students_state.setdefault(str(edu_id), {})

        # Date windows matching DiaryAPIClient
        this_mon = monday_of_week(today_msk)
        week_from = this_mon
        week_to = this_mon + timedelta(days=6)
        lessons_from = this_mon - timedelta(days=7)
        lessons_to = today_msk + timedelta(days=self.cfg.homework_days_ahead)
        sales_from = today_msk - timedelta(days=35)
        sales_to = today_msk

        periods: list[dict[str, Any]] = []
        active_period: dict[str, Any] | None = None
        active_period_id: int | None = None
        marks: list[dict[str, Any]] = []
        marks_ok = False
        gateway_events: list[dict[str, Any]] = []
        food_accounts: list[dict[str, Any]] = []
        lessons: list[dict[str, Any]] = []
        timetable: list[dict[str, Any]] = list(self._cached_timetable)
        studied_subjects: list[dict[str, Any]] = list(self._cached_studied_subjects)
        final_grades: list[dict[str, Any]] = list(self._cached_final_grades)
        food_sales: list[dict[str, Any]] = list(self._cached_food_sales)

        errors: list[str] = []
        outgoing: list[dict[str, str]] = []
        new_grade_events: list[dict[str, Any]] = []

        async def _task_grades() -> tuple[list[dict[str, Any]], dict[str, Any] | None, list[dict[str, Any]]]:
            per_list = await self.portal.fetch_periods(grp_id, today_msk, force_refresh=force_all)
            cur = pick_current_period(per_list, today_msk)
            if not cur:
                return per_list, None, []
            mk = await self.portal.fetch_period_marks(edu_id, cur["date_from"], cur["date_to"])
            return per_list, cur, mk

        coros: dict[str, Any] = {
            "grades": _task_grades(),
            "gateway": self.portal.fetch_gateway_events(edu_id, limit=30),
            "lessons": self.portal.fetch_lessons_range(edu_id, lessons_from, lessons_to),
        }
        if reg_id:
            coros["food_accounts"] = self.portal.fetch_food_accounts(reg_id)
        if fetch_slow or not self._cached_timetable:
            coros["timetable"] = self.portal.fetch_timetable(edu_id, week_from, week_to)
        if fetch_slow or not self._cached_studied_subjects:
            coros["studied_subjects"] = self.portal.fetch_studied_subjects(edu_id, grp_id)
        if fetch_slow or not self._cached_final_grades:
            coros["final_grades"] = self.portal.fetch_final_grades(edu_id, today_msk)
        if reg_id and (fetch_slow or not self._cached_food_sales):
            coros["food_sales"] = self.portal.fetch_food_sales(reg_id, sales_from, sales_to)

        names = list(coros.keys())
        results = await asyncio.gather(*(coros[n] for n in names), return_exceptions=True)
        res_map = dict(zip(names, results))

        # 1. Grades & periods
        if isinstance(res_map["grades"], Exception):
            errors.append(f"grades:{res_map['grades']}")
            log.error("Marks check failed for edu=%s: %s", edu_id, res_map["grades"])
        else:
            periods, active_period, marks = res_map["grades"]
            marks_ok = True
            if active_period:
                active_period_id = int((active_period.get("identity") or {}).get("id") or 0) or None
                if active_period_id and self.cfg.notify_grades:
                    p_pushes, evs = evaluate_marks_with_events(
                        self.cfg, stu_state, active_period_id, marks, fetch_trusted=True
                    )
                    outgoing.extend(p_pushes)
                    new_grade_events.extend(evs)

        # 2. Gateway
        if isinstance(res_map["gateway"], Exception):
            errors.append(f"gateway:{res_map['gateway']}")
            log.error("Gateway check failed for edu=%s: %s", edu_id, res_map["gateway"])
        else:
            gateway_events = res_map["gateway"]
            if self.cfg.notify_gateway:
                outgoing.extend(evaluate_gateway(stu_state, gateway_events, today_msk, school_name))

        # 3. Lessons & homework
        if isinstance(res_map["lessons"], Exception):
            errors.append(f"lessons:{res_map['lessons']}")
            log.error("Lessons/HW check failed for edu=%s: %s", edu_id, res_map["lessons"])
        else:
            lessons = res_map["lessons"]
            if self.cfg.notify_homework:
                outgoing.extend(evaluate_homework(stu_state, lessons, today_msk))

        # 4. Food accounts
        if "food_accounts" in res_map:
            if isinstance(res_map["food_accounts"], Exception):
                errors.append(f"food_accounts:{res_map['food_accounts']}")
                log.error("Food accounts check failed for edu=%s: %s", edu_id, res_map["food_accounts"])
            else:
                food_accounts = res_map["food_accounts"]
                if self.cfg.notify_low_balance:
                    outgoing.extend(evaluate_low_balance(self.cfg, stu_state, food_accounts, today_msk))

        # 5. Slow-changing endpoints (cached across fast cycles)
        if "timetable" in res_map:
            if isinstance(res_map["timetable"], Exception):
                errors.append(f"timetable:{res_map['timetable']}")
                log.warning("Timetable fetch failed: %s", res_map["timetable"])
            else:
                timetable = res_map["timetable"]
                self._cached_timetable = timetable

        if "studied_subjects" in res_map:
            if isinstance(res_map["studied_subjects"], Exception):
                errors.append(f"studied_subjects:{res_map['studied_subjects']}")
                log.warning("Studied subjects fetch failed: %s", res_map["studied_subjects"])
            else:
                studied_subjects = res_map["studied_subjects"]
                self._cached_studied_subjects = studied_subjects

        if "final_grades" in res_map:
            if isinstance(res_map["final_grades"], Exception):
                errors.append(f"final_grades:{res_map['final_grades']}")
                log.warning("Final grades fetch failed: %s", res_map["final_grades"])
            else:
                final_grades = res_map["final_grades"]
                self._cached_final_grades = final_grades

        if "food_sales" in res_map:
            if isinstance(res_map["food_sales"], Exception):
                errors.append(f"food_sales:{res_map['food_sales']}")
                log.warning("Food sales fetch failed: %s", res_map["food_sales"])
            else:
                food_sales = res_map["food_sales"]
                self._cached_food_sales = food_sales

        # Record grade changes permanently in SQLite WAL journal
        if new_grade_events:
            self.store.record_grade_changes(new_grade_events)

        # Deliver Bark pushes (1 event = 1 separate push)
        total_pushes = 0
        for msg in outgoing:
            try:
                await self.bark.send(
                    title=msg["title"],
                    body=msg["body"],
                    deep_link=msg["url"],
                    subtitle=msg.get("subtitle") or None,
                    group=msg.get("group") or None,
                )
                total_pushes += 1
            except Exception as exc:
                errors.append(f"bark:{exc}")
                log.error("Failed to send Bark push '%s': %s", msg["title"], exc)

        # Persist auth + relay state in SQLite WAL
        if self.portal.auth_changed or "auth" not in self.state:
            self.state["auth"] = self.portal.export_auth()
            self.portal.auth_changed = False
        self.store.save_state(self.state)

        elapsed_ms = int((time.monotonic() - t0) * 1000)
        generated_at = utc_now_iso()

        # Build & store warm Snapshot whenever core fetch succeeded
        if marks_ok or self._snapshot_bytes is None:
            snapshot = {
                "schema_version": SCHEMA_VERSION,
                "generated_at": generated_at,
                "poll_latency_ms": elapsed_ms,
                "transport": self.portal.last_transport_used,
                "education_id": edu_id,
                "group_id": grp_id,
                "reg_id": reg_id,
                "periods": periods,
                "active_period_id": active_period_id,
                "studied_subjects": studied_subjects,
                "timetable": timetable,
                "lessons_from": lessons_from.isoformat(),
                "lessons_to": lessons_to.isoformat(),
                "lessons": lessons,
                "marks_period_id": active_period_id,
                "marks": marks,
                "final_grades": final_grades,
                "gateway_events": gateway_events,
                "food_accounts": food_accounts,
                "food_sales": food_sales,
                "grade_changes": self.store.list_grade_changes(limit=200),
            }
            etag, raw_bytes = self.store.save_snapshot(snapshot)
            self._snapshot_etag = etag
            self._snapshot_bytes = raw_bytes
            self._snapshot_gzip = gzip.compress(raw_bytes, compresslevel=5)
            self.marks_count = len(marks)

        self.last_poll_at = generated_at
        self.last_poll_ms = elapsed_ms
        self.last_error = "; ".join(errors) if errors else None

        log.info(
            "Poll cycle #%d done in %dms (via=%s, slow=%s, marks=%d, pushes=%d, errors=%d).",
            self.cycle_count,
            elapsed_ms,
            self.portal.last_transport_used,
            "yes" if fetch_slow else "no",
            self.marks_count,
            total_pushes,
            len(errors),
        )
        return {"ok": len(errors) == 0, "pushes": total_pushes, "errors": errors, "elapsed_ms": elapsed_ms}

    def health_payload(self) -> dict[str, Any]:
        return {
            "ok": self.last_error is None,
            "version": HUB_VERSION,
            "uptime_sec": int(time.monotonic() - self.started_monotonic),
            "last_poll_at": self.last_poll_at,
            "last_poll_ms": self.last_poll_ms,
            "last_error": self.last_error,
            "transport": self.portal.last_transport_used,
            "marks_count": self.marks_count,
            "changes_count": self.store.count_grade_changes(),
            "cert_expires_at": read_cert_expiry_iso(self.cfg.tls_cert_path),
        }

    def get_cached_snapshot(self) -> tuple[str | None, bytes | None, bytes | None]:
        return self._snapshot_etag, self._snapshot_bytes, self._snapshot_gzip


# ---------------------------------------------------------------------------
# Authenticated HTTPS Sync & Proxy API (`aiohttp.web`)
# ---------------------------------------------------------------------------


def _verify_bearer(request: web.Request, expected_token: str) -> bool:
    if not expected_token:
        return False
    auth = request.headers.get("Authorization", "")
    if not auth.startswith("Bearer "):
        return False
    provided = auth[7:].strip()
    return hmac.compare_digest(provided, expected_token)


def _json_response(
    payload_bytes: bytes,
    *,
    request: web.Request,
    status: int = 200,
    etag: str | None = None,
    precompressed_gzip: bytes | None = None,
) -> web.Response:
    headers: dict[str, str] = {
        "Content-Type": "application/json; charset=utf-8",
        "Cache-Control": "no-store",
        "Vary": "Accept-Encoding",
    }
    if etag:
        headers["ETag"] = etag

    accept_enc = (request.headers.get("Accept-Encoding") or "").lower()
    if "gzip" in accept_enc and len(payload_bytes) >= 256:
        body = precompressed_gzip if precompressed_gzip is not None else gzip.compress(payload_bytes, compresslevel=5)
        headers["Content-Encoding"] = "gzip"
        return web.Response(status=status, body=body, headers=headers)

    return web.Response(status=status, body=payload_bytes, headers=headers)


def create_web_app(engine: SyncHubEngine) -> web.Application:
    app = web.Application(client_max_size=4 * 1024 * 1024)

    @web.middleware
    async def auth_and_stealth_middleware(request: web.Request, handler: Any) -> web.StreamResponse:
        if not request.path.startswith("/v1/"):
            return web.Response(status=404, text="Not Found", headers={"Content-Type": "text/plain"})
        if not _verify_bearer(request, engine.cfg.sync_api_token):
            return web.json_response({"error": "unauthorized"}, status=401)
        try:
            return await handler(request)
        except web.HTTPNotFound:
            return web.Response(status=404, text="Not Found", headers={"Content-Type": "text/plain"})
        except web.HTTPException:
            raise
        except Exception as exc:
            log.error("API error on %s %s: %s", request.method, request.path, exc)
            return web.json_response({"error": str(exc)}, status=500)

    app.middlewares.append(auth_and_stealth_middleware)

    async def handle_health(request: web.Request) -> web.Response:
        data = json.dumps(engine.health_payload(), ensure_ascii=False, separators=(",", ":")).encode("utf-8")
        return _json_response(data, request=request)

    async def handle_snapshot(request: web.Request) -> web.Response:
        etag, raw_bytes, gz_bytes = engine.get_cached_snapshot()
        if raw_bytes is None:
            await engine.poll_once(force_all=True)
            etag, raw_bytes, gz_bytes = engine.get_cached_snapshot()
        if raw_bytes is None:
            return web.json_response({"error": "snapshot unavailable"}, status=503)

        inm = (request.headers.get("If-None-Match") or "").strip()
        if etag and inm and (inm == etag or inm == f"W/{etag}" or inm.strip('"') == etag.strip('"')):
            return web.Response(status=304, headers={"ETag": etag, "Cache-Control": "no-store"})

        return _json_response(raw_bytes, request=request, etag=etag, precompressed_gzip=gz_bytes)

    async def handle_refresh(request: web.Request) -> web.Response:
        await engine.poll_once(force_all=True)
        etag, raw_bytes, gz_bytes = engine.get_cached_snapshot()
        if raw_bytes is None:
            return web.json_response({"error": "refresh failed"}, status=503)
        return _json_response(raw_bytes, request=request, etag=etag, precompressed_gzip=gz_bytes)

    async def handle_changes(request: web.Request) -> web.Response:
        raw_limit = (request.query.get("limit") or "200").strip()
        limit = int(raw_limit) if raw_limit.isdigit() else 200
        events = engine.store.list_grade_changes(limit=limit)
        data = json.dumps({"grade_changes": events}, ensure_ascii=False, separators=(",", ":")).encode("utf-8")
        return _json_response(data, request=request)

    async def handle_proxy(request: web.Request) -> web.Response:
        try:
            payload = await request.json()
        except Exception:
            return web.json_response({"error": "invalid json"}, status=400)
        if not isinstance(payload, dict):
            return web.json_response({"error": "invalid body"}, status=400)

        method = str(payload.get("method") or "GET").upper()
        target_url = str(payload.get("url") or "").strip()
        req_headers = payload.get("headers") or {}
        if not isinstance(req_headers, dict):
            return web.json_response({"error": "invalid headers"}, status=400)

        body_bytes: bytes | None = None
        if payload.get("body_base64") is not None:
            try:
                body_bytes = base64.b64decode(str(payload["body_base64"]))
            except Exception:
                return web.json_response({"error": "invalid body_base64"}, status=400)

        use_server_session = bool(payload.get("use_server_session", True))
        try:
            resp = await engine.portal.proxy_request(
                method=method,
                url=target_url,
                headers={str(k): str(v) for k, v in req_headers.items()},
                body_bytes=body_bytes,
                use_server_session=use_server_session,
            )
        except ValueError as exc:
            return web.json_response({"error": str(exc)}, status=403)
        except PermissionError as exc:
            return web.json_response({"error": str(exc)}, status=502)

        if engine.portal.auth_changed:
            engine.state["auth"] = engine.portal.export_auth()
            engine.portal.auth_changed = False
            engine.store.save_state(engine.state)

        out = {
            "status": resp.status_code,
            "headers": resp.headers,
            "body_base64": base64.b64encode(resp.body_bytes).decode("ascii"),
        }
        data = json.dumps(out, ensure_ascii=False, separators=(",", ":")).encode("utf-8")
        return _json_response(data, request=request)

    app.router.add_get("/v1/health", handle_health)
    app.router.add_get("/v1/snapshot", handle_snapshot)
    app.router.add_post("/v1/refresh", handle_refresh)
    app.router.add_get("/v1/changes", handle_changes)
    app.router.add_post("/v1/proxy", handle_proxy)
    return app


def build_ssl_context(cert_path: str, key_path: str) -> ssl.SSLContext | None:
    if not cert_path or not key_path:
        return None
    ctx = ssl.SSLContext(ssl.PROTOCOL_TLS_SERVER)
    ctx.minimum_version = ssl.TLSVersion.TLSv1_2
    ctx.load_cert_chain(certfile=cert_path, keyfile=key_path)
    return ctx


# ---------------------------------------------------------------------------
# CLI Entrypoint (`--doctor`, `--test`, `--once`, daemon with HTTPS API)
# ---------------------------------------------------------------------------


async def run_doctor_async(cfg: Config) -> int:
    ok = True
    store = HubStore(cfg.hub_db_path, legacy_state_path=cfg.state_path)
    state = store.load_state()
    bark = AsyncBarkClient(cfg)
    portal = AsyncDiaryPortalClient(cfg, state)
    try:
        try:
            st, txt, ms = await bark.ping()
            print(f"[OK] Bark {cfg.bark_server}/ping (IPv4) -> HTTP {st} ({ms}ms) {txt[:80]}")
        except Exception as exc:
            ok = False
            print(f"[FAIL] Bark {cfg.bark_server}/ping -> {exc}")

        if cfg.diary_relay_url:
            try:
                t0 = time.monotonic()
                r_rel = await portal._send_raw(
                    "GET",
                    f"{PORTAL_BASE}/api/journal/esa/sso-key-url",
                    params={"p_redirect_url": PORTAL_BASE},
                    cookies={},
                    headers={"Accept": "application/json, text/plain, */*", "X-Requested-With": "XMLHttpRequest"},
                    timeout=12.0,
                    force_via="relay",
                )
                ms = int((time.monotonic() - t0) * 1000)
                print(
                    f"[OK] Yandex Relay ({urlparse(cfg.diary_relay_url).hostname}, IPv4) -> HTTP {r_rel.status_code} ({ms}ms)"
                )
            except Exception as exc:
                print(f"[FAIL] Yandex Relay -> {exc}")
                if cfg.diary_transport == "relay":
                    ok = False

        exp = jwt_exp_ts(portal.jwt_token)
        rem = int(exp - time.time()) if exp else 0
        print(f"[INFO] Version: {HUB_VERSION}, SQLite WAL: {store.journal_mode()} ({cfg.hub_db_path})")
        print(f"[INFO] Transport mode: {cfg.diary_transport}, Rounding threshold: 4.{int(round(cfg.grade_cutoff * 100)):02d}")
        print(f"[INFO] JWT: {'present' if portal.jwt_token else 'MISSING'} (exp={exp}, rem={rem}s), ESA: {'present' if portal.esa_cookies else 'MISSING'}")
        if cfg.diary_shared_sqlite:
            print(f"[INFO] Shared SQLite: {cfg.diary_shared_sqlite} (exists={Path(cfg.diary_shared_sqlite).exists()})")
        if cfg.sync_api_enabled:
            cert_exp = read_cert_expiry_iso(cfg.tls_cert_path)
            print(
                f"[INFO] Sync API: {cfg.sync_api_host}:{cfg.sync_api_port} "
                f"(token={'set' if cfg.sync_api_token else 'MISSING'}, tls_cert_exp={cert_exp or 'none'})"
            )
    finally:
        await portal.close()
        await bark.close()
        store.close()
    return 0 if ok else 1


async def run_daemon_async(cfg: Config, *, once: bool = False) -> int:
    store = HubStore(cfg.hub_db_path, legacy_state_path=cfg.state_path)
    state = store.load_state()
    bark = AsyncBarkClient(cfg)
    portal = AsyncDiaryPortalClient(cfg, state)
    engine = SyncHubEngine(cfg, store, portal, bark)

    stop_event = asyncio.Event()
    ssl_ctx = build_ssl_context(cfg.tls_cert_path, cfg.tls_key_path) if (cfg.sync_api_enabled and not once) else None

    def _request_stop() -> None:
        log.info("Received shutdown signal; stopping Sync Hub v3...")
        stop_event.set()

    def _reload_tls() -> None:
        if ssl_ctx is not None and cfg.tls_cert_path and cfg.tls_key_path:
            try:
                ssl_ctx.load_cert_chain(certfile=cfg.tls_cert_path, keyfile=cfg.tls_key_path)
                log.info("Reloaded TLS certificate on SIGHUP (expires=%s).", read_cert_expiry_iso(cfg.tls_cert_path))
            except Exception as exc:
                log.error("Failed to reload TLS cert on SIGHUP: %s", exc)

    loop = asyncio.get_running_loop()
    for sig in (signal.SIGINT, signal.SIGTERM):
        try:
            loop.add_signal_handler(sig, _request_stop)
        except NotImplementedError:
            signal.signal(sig, lambda _s, _f: stop_event.set())
    if hasattr(signal, "SIGHUP"):
        try:
            loop.add_signal_handler(signal.SIGHUP, _reload_tls)
        except NotImplementedError:
            pass

    runner: web.AppRunner | None = None
    try:
        if not once and cfg.sync_api_enabled:
            if not cfg.sync_api_token:
                log.error("SYNC_API_ENABLED=1 but SYNC_API_TOKEN is empty; refusing to start unauthenticated API.")
                return 2
            app = create_web_app(engine)
            runner = web.AppRunner(app, access_log=None)
            await runner.setup()
            site = web.TCPSite(
                runner,
                host=cfg.sync_api_host,
                port=cfg.sync_api_port,
                ssl_context=ssl_ctx,
                reuse_address=True,
            )
            await site.start()
            scheme = "https" if ssl_ctx is not None else "http"
            log.info(
                "Sync Hub v%s API listening on %s://%s:%d (WAL=%s, cert_exp=%s).",
                HUB_VERSION,
                scheme,
                cfg.sync_api_host,
                cfg.sync_api_port,
                store.journal_mode(),
                read_cert_expiry_iso(cfg.tls_cert_path) or "none",
            )

        log.info(
            "PaperlessDiary Sync Hub v%s started (transport=%s, poll=%ds/%ds/%ds, threshold=4.%02d).",
            HUB_VERSION,
            cfg.diary_transport,
            cfg.poll_school_sec,
            cfg.poll_evening_sec,
            cfg.poll_offhours_sec,
            int(round(cfg.grade_cutoff * 100)),
        )

        while not stop_event.is_set():
            try:
                await engine.poll_once(force_all=once)
            except Exception as exc:
                engine.last_error = str(exc)
                log.error("Poll cycle error: %s", exc)
            if once:
                break
            wait_sec = next_sleep_seconds(cfg)
            try:
                await asyncio.wait_for(stop_event.wait(), timeout=wait_sec)
            except asyncio.TimeoutError:
                pass
    finally:
        if runner is not None:
            await runner.cleanup()
        await portal.close()
        await bark.close()
        store.close()
    return 0


def main() -> int:
    parser = argparse.ArgumentParser(description="PaperlessDiary-iOS Sync Hub v3 + Bark 24/7 Push Relay")
    parser.add_argument("--env", default=".env", help="Path to .env file")
    parser.add_argument("--once", action="store_true", help="Run a single poll cycle and exit")
    parser.add_argument("--test", action="store_true", help="Send a test Bark push and exit")
    parser.add_argument("--test-title", default="PaperlessDiary Sync Hub v3", help="Custom title for --test")
    parser.add_argument(
        "--test-body",
        default="Sync Hub v3 активен: HTTPS API, SQLite WAL и мгновенные пуши.",
        help="Custom body for --test",
    )
    parser.add_argument("--doctor", action="store_true", help="Check Bark, Yandex relay, SQLite WAL, and TLS config")
    args = parser.parse_args()

    if Path(args.env).exists():
        load_dotenv(args.env)

    cfg = Config.from_env()

    if args.doctor:
        return asyncio.run(run_doctor_async(cfg))

    if args.test:
        async def _send_test() -> int:
            bark = AsyncBarkClient(cfg)
            try:
                await bark.send(
                    title=args.test_title,
                    subtitle="Проверка доставки Bark",
                    body=args.test_body,
                    deep_link="paperlessdiary://grades",
                    group=cfg.bark_group,
                )
                print("OK: test Bark push sent.")
                return 0
            finally:
                await bark.close()

        return asyncio.run(_send_test())

    if not cfg.bark_key:
        log.error("BARK_DEVICE_KEY is not configured in %s", args.env)
        return 2

    return asyncio.run(run_daemon_async(cfg, once=args.once))


if __name__ == "__main__":
    sys.exit(main())
