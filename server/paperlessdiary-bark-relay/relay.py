#!/usr/bin/env python3
"""
PaperlessDiary-iOS -> Bark 24/7 Push Relay v2 for Linux VPS.

Outbound-only polling daemon for dnevnik2.petersburgedu.ru with:
- Smart Dual Transport (auto direct-first with circuit-breaker + Yandex Cloud Function fallback)
- Persistent HTTP keep-alive connection pooling across poll cycles
- Strict cookie isolation for silent ESA/SSO refresh + HTTP 500 expired-JWT detection
- Zero batching (1 event = 1 separate Bark push) for added, corrected, and removed grades
- Exact weighted average deltas, work-type coefficients, and rounding threshold crossings
- Separate pushes for turnstile entry/exit, low food balance, and new/updated upcoming homework
"""

from __future__ import annotations

import argparse
import base64
import concurrent.futures
import hashlib
import json
import logging
import os
import re
import signal
import sqlite3
import sys
import threading
import time
from dataclasses import dataclass
from datetime import date, datetime, timedelta, timezone
from decimal import Decimal, InvalidOperation
from http.cookies import SimpleCookie
from pathlib import Path
from typing import Any
from urllib.parse import quote, urlencode, urljoin, urlparse

import requests
from requests.adapters import HTTPAdapter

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

PORTAL_BASE = "https://dnevnik2.petersburgedu.ru"
ESA_HOST = "esa.petersburgedu.ru"
DNEVNIK_HOST = "dnevnik2.petersburgedu.ru"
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
log = logging.getLogger("paperlessdiary-bark")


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
    """Format exact weight coefficient with comma, e.g. 1,0, 1,2, 1,3, 1,5."""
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


def jwt_exp_ts(token: str | None) -> int:
    """Extract numeric JWT `exp` unix timestamp, or 0 if invalid/missing."""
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
    """Adopt new_jwt only when strictly fresher than current_jwt."""
    cand = (new_jwt or "").strip()
    cur = (current_jwt or "").strip()
    if not cand:
        return False
    if not cur:
        return True
    if cand == cur:
        return False
    new_exp = jwt_exp_ts(cand)
    cur_exp = jwt_exp_ts(cur)
    if new_exp > cur_exp:
        return True
    return False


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


def _make_pooled_session(pool_connections: int = 8, pool_maxsize: int = 16) -> requests.Session:
    sess = requests.Session()
    adapter = HTTPAdapter(pool_connections=pool_connections, pool_maxsize=pool_maxsize)
    sess.mount("https://", adapter)
    sess.mount("http://", adapter)
    return sess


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
    poll_offhours_sec: int
    direct_connect_timeout: float
    direct_read_timeout: float
    relay_timeout: float
    state_path: Path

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
        if raw_thresh:
            cutoff = env_float("DIARY_ROUNDING_THRESHOLD", 4.6)
        else:
            cutoff = env_float("GRADE_CUTOFF", 0.60)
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
            homework_days_ahead=env_int("HOMEWORK_DAYS_AHEAD", 10, minimum=1),
            poll_school_sec=env_int("POLL_SCHOOL_SECONDS", 60, minimum=20),
            poll_offhours_sec=env_int("POLL_OFFHOURS_SECONDS", 300, minimum=60),
            direct_connect_timeout=max(2.0, env_float("DIRECT_CONNECT_TIMEOUT", 5.0)),
            direct_read_timeout=max(4.0, env_float("DIRECT_READ_TIMEOUT", 15.0)),
            relay_timeout=max(5.0, min(25.0, env_float("RELAY_TIMEOUT", 18.0))),
            state_path=Path(os.getenv("STATE_FILE", "state.json")).resolve(),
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
        """Avoid rounding 4.596 to 4,60 when it is still strictly below threshold."""
        formatted = fmt_avg(avg)
        actual = self.rounded_grade(avg)
        if actual < 5:
            boundary = float(actual) + self.grade_cutoff
            if formatted == fmt_avg(boundary) and avg + 1e-6 < boundary:
                if round(avg, 3) < boundary - 1e-6:
                    return f"{avg:.3f}".replace(".", ",")
                return f"<{formatted}"
        return formatted


class BarkClient:
    def __init__(self, cfg: Config) -> None:
        self.cfg = cfg
        self.http = _make_pooled_session(pool_connections=4, pool_maxsize=8)

    def close(self) -> None:
        try:
            self.http.close()
        except Exception:
            pass

    def send(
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
                resp = self.http.post(endpoint, json=payload, timeout=(5, 15))
                if resp.status_code in (429, 502, 503, 504) and attempt < 2:
                    time.sleep(0.8 * (attempt + 1))
                    continue
                try:
                    data = resp.json()
                except Exception:
                    data = {}
                if resp.status_code >= 300 or (isinstance(data, dict) and data.get("code") not in (None, 200)):
                    raise RuntimeError(f"Bark push failed ({resp.status_code}): {data or resp.text[:200]}")
                log.info("Bark push delivered [%s]: %s -> %s", payload["group"], title, deep_link)
                return
            except requests.RequestException as exc:
                last_exc = exc
                if attempt < 2:
                    self.close()
                    self.http = _make_pooled_session(pool_connections=4, pool_maxsize=8)
                    time.sleep(0.8 * (attempt + 1))
                    continue
                raise
        raise last_exc or RuntimeError("Bark push failed")


@dataclass
class PortalResponse:
    status_code: int
    headers: dict[str, str]
    set_cookies: list[str]
    text: str
    via: str = "direct"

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
            raise requests.HTTPError(f"HTTP {self.status_code}: {self.text[:200]}")


def is_expired_jwt_response(resp: PortalResponse) -> bool:
    """Detect expired X-JWT-Token including dnevnik2's HTTP 500 {"data":null,...} quirk."""
    if resp.status_code == 401:
        return True
    if resp.status_code == 403:
        try:
            body = resp.json()
            return isinstance(body, dict)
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
    """Detect WAF/geo-block or upstream gateway failure on direct transport."""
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


class DiaryPortalClient:
    """Persistent portal client with dual transport, circuit-breaker, and strict SSO refresh."""

    def __init__(self, cfg: Config, state: dict[str, Any]) -> None:
        self.cfg = cfg
        self._http_lock = threading.Lock()
        self._auth_lock = threading.Lock()
        self._refresh_lock = threading.Lock()
        self._cb_lock = threading.Lock()

        self.direct_http = _make_pooled_session(pool_connections=8, pool_maxsize=16)
        self.direct_http.headers.update({"User-Agent": USER_AGENT})
        if cfg.diary_proxy and cfg.diary_transport in {"proxy", "direct"}:
            self.direct_http.proxies.update({"http": cfg.diary_proxy, "https": cfg.diary_proxy})

        self.relay_http = _make_pooled_session(pool_connections=8, pool_maxsize=16)

        # Direct transport circuit-breaker state (used in `auto` mode)
        self._direct_failures = 0
        self._direct_backoff_step = 0
        self._direct_open_until = 0.0
        self.last_transport_used = cfg.diary_transport

        # In-memory short-TTL caches to avoid redundant round-trips every minute
        self._students_cache: list[dict[str, Any]] | None = None
        self._students_cache_ts: float = 0.0
        self._periods_cache: dict[int, tuple[date, float, list[dict[str, Any]]]] = {}

        # Auth state (supports both v2 structured auth and v1 legacy fields)
        self.dnevnik_cookies: dict[str, str] = {}
        self.esa_cookies: dict[str, str] = {}
        self.auth_changed = False
        self._load_initial_auth(state)
        self.sync_from_shared_sqlite()

    def sync_from_shared_sqlite(self) -> bool:
        """Read-only sync of fresher JWT / ESA cookies from shared EdiaryState SQLite DB."""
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
            with self._auth_lock:
                for k, v in dnev.items():
                    if k == "X-JWT-Token":
                        if self._adopt_jwt_locked(v):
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

    def close(self) -> None:
        for sess in (self.direct_http, self.relay_http):
            try:
                sess.close()
            except Exception:
                pass

    def _load_initial_auth(self, state: dict[str, Any]) -> None:
        saved_auth = state.get("auth") or {}
        dnev: dict[str, str] = {}
        esa: dict[str, str] = {}

        # 1. Start from env cookies
        dnev.update(self.cfg.dnevnik_cookies_env)
        if self.cfg.sso_key:
            dnev.setdefault("sso-key", self.cfg.sso_key)
        if self.cfg.jwt_token and should_adopt_jwt(self.cfg.jwt_token, dnev.get("X-JWT-Token")):
            dnev["X-JWT-Token"] = self.cfg.jwt_token

        esa.update(self.cfg.esa_cookies_env)
        if self.cfg.esa_session:
            esa.setdefault("session", self.cfg.esa_session)

        # 2. Merge saved v1/v2 state auth, keeping whichever JWT has strictly newer `exp`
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

    def export_auth(self) -> dict[str, Any]:
        with self._auth_lock:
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

    def _adopt_jwt_locked(self, candidate: str | None) -> bool:
        cur = self.dnevnik_cookies.get("X-JWT-Token", "")
        if should_adopt_jwt(candidate, cur):
            self.dnevnik_cookies["X-JWT-Token"] = (candidate or "").strip()
            self.auth_changed = True
            return True
        return False

    def _absorb_cookies_for_host(self, host: str, resp: PortalResponse) -> bool:
        host_low = host.lower()
        changed = False
        with self._auth_lock:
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
                        if self._adopt_jwt_locked(v):
                            changed = True
                    elif k.lower() == "sso-key":
                        if self.dnevnik_cookies.get("sso-key") != v:
                            self.dnevnik_cookies["sso-key"] = v
                            self.auth_changed = True
                            changed = True
                    else:
                        if self.dnevnik_cookies.get(k) != v:
                            self.dnevnik_cookies[k] = v
                            self.auth_changed = True
                            changed = True
                hdr_jwt = resp.header("X-JWT-Token")
                if hdr_jwt and hdr_jwt.strip().startswith("eyJ"):
                    if self._adopt_jwt_locked(hdr_jwt.strip()):
                        changed = True
        return changed

    def _is_direct_circuit_open(self, now: float | None = None) -> bool:
        t = time.monotonic() if now is None else now
        with self._cb_lock:
            return t < self._direct_open_until

    def _record_direct_success(self) -> None:
        with self._cb_lock:
            if self._direct_failures > 0 or self._direct_backoff_step > 0:
                log.info("Direct transport recovered; closing circuit breaker.")
            self._direct_failures = 0
            self._direct_backoff_step = 0
            self._direct_open_until = 0.0

    def _record_direct_failure(self, reason: str, now: float | None = None) -> None:
        t = time.monotonic() if now is None else now
        with self._cb_lock:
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

    def _send_via_direct(
        self,
        method: str,
        full_url: str,
        req_headers: dict[str, str],
        body_str: str | None,
        timeout_override: float | None = None,
        allow_redirects: bool = False,
    ) -> PortalResponse:
        conn_to = self.cfg.direct_connect_timeout
        read_to = timeout_override if timeout_override is not None else self.cfg.direct_read_timeout
        r = self.direct_http.request(
            method.upper(),
            full_url,
            headers=req_headers,
            data=body_str.encode("utf-8") if body_str is not None else None,
            allow_redirects=allow_redirects,
            timeout=(conn_to, read_to),
        )
        set_cookies: list[str] = []
        raw_headers = getattr(r.raw, "headers", None)
        if raw_headers is not None and hasattr(raw_headers, "getlist"):
            set_cookies = list(raw_headers.getlist("Set-Cookie"))
        elif "Set-Cookie" in r.headers:
            set_cookies = [r.headers["Set-Cookie"]]
        return PortalResponse(
            status_code=r.status_code,
            headers=dict(r.headers),
            set_cookies=set_cookies,
            text=r.text,
            via="direct",
        )

    def _send_via_relay(
        self,
        method: str,
        full_url: str,
        req_headers: dict[str, str],
        body_str: str | None,
        timeout_override: float | None = None,
    ) -> PortalResponse:
        if not self.cfg.diary_relay_url:
            raise RuntimeError("DIARY_RELAY_URL is not configured")
        req_timeout = min(max(float(timeout_override or self.cfg.relay_timeout), 5.0), 25.0)
        relay_payload: dict[str, Any] = {
            "method": method.upper(),
            "url": full_url,
            "headers": req_headers,
            "timeout": req_timeout,
        }
        if body_str is not None:
            relay_payload["body"] = body_str
        relay_headers = {"Content-Type": "application/json; charset=utf-8"}
        if self.cfg.diary_relay_secret:
            relay_headers["X-Relay-Secret"] = self.cfg.diary_relay_secret

        last_exc: Exception | None = None
        for attempt in range(3):
            try:
                rr = self.relay_http.post(
                    self.cfg.diary_relay_url,
                    json=relay_payload,
                    headers=relay_headers,
                    timeout=(5.0, req_timeout + 8.0),
                )
                if rr.status_code in (429, 502, 503, 504) and attempt < 2:
                    self._reset_relay_session()
                    time.sleep(0.8 * (attempt + 1))
                    continue
                rr.raise_for_status()
                env = rr.json()
                if "error" in env and "status" not in env:
                    raise RuntimeError(f"Relay error: {env['error']}")
                raw_body = env.get("body") or ""
                if env.get("is_base64"):
                    text = base64.b64decode(raw_body).decode("utf-8", errors="replace")
                else:
                    text = str(raw_body)
                return PortalResponse(
                    status_code=int(env.get("status") or 0),
                    headers={str(k): str(v) for k, v in (env.get("headers") or {}).items()},
                    set_cookies=[str(c) for c in (env.get("set_cookies") or [])],
                    text=text,
                    via="relay",
                )
            except Exception as exc:
                last_exc = exc
                if attempt < 2:
                    self._reset_relay_session()
                    time.sleep(0.8 * (attempt + 1))
                    continue
                raise
        raise last_exc or RuntimeError("Relay request failed")

    def _reset_relay_session(self) -> None:
        with self._http_lock:
            try:
                self.relay_http.close()
            except Exception:
                pass
            self.relay_http = _make_pooled_session(pool_connections=8, pool_maxsize=16)

    def _send_raw(
        self,
        method: str,
        url: str,
        *,
        params: dict[str, Any] | list[tuple[str, Any]] | None = None,
        headers: dict[str, str] | None = None,
        cookies: dict[str, str] | None = None,
        json_body: dict[str, Any] | None = None,
        form_data: dict[str, Any] | None = None,
        timeout: float | None = None,
        allow_redirects: bool = False,
        force_via: str | None = None,
    ) -> PortalResponse:
        full_url = url
        if params:
            sep = "&" if "?" in full_url else "?"
            full_url = f"{full_url}{sep}{urlencode(params, doseq=True)}"

        req_headers = {"User-Agent": USER_AGENT, **(headers or {})}
        if cookies is not None:
            # Explicit cookie map controls Cookie header (empty dict means NO Cookie header!)
            for k in list(req_headers.keys()):
                if k.lower() == "cookie":
                    del req_headers[k]
            if cookies:
                req_headers["Cookie"] = self._format_cookie_header(cookies)

        body_str: str | None = None
        if json_body is not None:
            body_str = json.dumps(json_body, ensure_ascii=False)
            req_headers.setdefault("Content-Type", "application/json; charset=utf-8")
        elif form_data is not None:
            body_str = urlencode(form_data, doseq=True)
            req_headers.setdefault("Content-Type", "application/x-www-form-urlencoded; charset=utf-8")

        mode = force_via or self.cfg.diary_transport
        has_relay = bool(self.cfg.diary_relay_url)

        if mode == "relay":
            resp = self._send_via_relay(method, full_url, req_headers, body_str, timeout_override=timeout)
            self.last_transport_used = "relay"
            return resp

        if mode in {"direct", "proxy"} or not has_relay:
            resp = self._send_via_direct(
                method, full_url, req_headers, body_str, timeout_override=timeout, allow_redirects=allow_redirects
            )
            self.last_transport_used = mode
            return resp

        # Smart `auto` mode: direct-first with circuit-breaker fallback to Yandex relay
        if self._is_direct_circuit_open():
            resp = self._send_via_relay(method, full_url, req_headers, body_str, timeout_override=timeout)
            self.last_transport_used = "relay"
            return resp

        try:
            resp = self._send_via_direct(
                method, full_url, req_headers, body_str, timeout_override=timeout, allow_redirects=allow_redirects
            )
            if is_geo_block_or_gateway_response(resp):
                self._record_direct_failure(f"HTTP {resp.status_code}")
                resp_fb = self._send_via_relay(method, full_url, req_headers, body_str, timeout_override=timeout)
                self.last_transport_used = "relay"
                return resp_fb
            self._record_direct_success()
            self.last_transport_used = "direct"
            return resp
        except requests.RequestException as exc:
            self._record_direct_failure(type(exc).__name__)
            resp_fb = self._send_via_relay(method, full_url, req_headers, body_str, timeout_override=timeout)
            self.last_transport_used = "relay"
            return resp_fb

    def login_with_email(self) -> bool:
        if not self.cfg.email or not self.cfg.password:
            return False
        with self._refresh_lock:
            log.info("Logging into dnevnik2.petersburgedu.ru via email/password...")
            resp = self._send_raw(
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
                timeout=20,
            )
            self._absorb_cookies_for_host(DNEVNIK_HOST, resp)
            try:
                body = resp.json()
                data = body.get("data") if isinstance(body, dict) else None
                if isinstance(data, dict):
                    tok = data.get("token") or data.get("jwt")
                    if isinstance(tok, str) and tok.strip():
                        with self._auth_lock:
                            self._adopt_jwt_locked(tok.strip())
            except Exception:
                pass
            return resp.status_code == 200 and bool(self.jwt_token)

    def refresh_sso(self, failed_jwt: str | None = None) -> bool:
        """
        Silent SSO refresh honoring all three live portal quirks:
        1. Empty cookies to /api/journal/esa/sso-key-url
        2. esa_cookies sent ONLY to esa.petersburgedu.ru
        3. Only fresh_dnev cookies sent back to dnevnik2.petersburgedu.ru
        4. Adopt new JWT only if jwt_exp_ts(new_jwt) > jwt_exp_ts(current_jwt)
        """
        with self._refresh_lock:
            return self._refresh_sso_locked(failed_jwt=failed_jwt)

    def _refresh_sso_locked(self, failed_jwt: str | None = None) -> bool:
        with self._auth_lock:
            current_jwt = self.dnevnik_cookies.get("X-JWT-Token", "")
            # Another thread may have already refreshed while we waited for the lock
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
            esa_snapshot = dict(self.esa_cookies)

        log.info("Attempting silent SSO token refresh (current exp=%s)...", old_exp or "none")

        # Step 1: MUST send EMPTY cookies and NO X-JWT-Token to /api/journal/esa/sso-key-url
        resp = self._send_raw(
            "GET",
            f"{PORTAL_BASE}/api/journal/esa/sso-key-url",
            params={"p_redirect_url": PORTAL_BASE},
            cookies={},
            headers={
                "Accept": "application/json, text/plain, */*",
                "X-Requested-With": "XMLHttpRequest",
            },
            allow_redirects=False,
            timeout=20,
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

        # Step 2: Follow redirect chain with strict host cookie isolation
        fresh_dnev: dict[str, str] = {}
        esa_working = dict(esa_snapshot)
        for _ in range(10):
            parsed = urlparse(next_url)
            host = (parsed.hostname or "").lower()
            if host not in {DNEVNIK_HOST, ESA_HOST}:
                break

            hop_cookies = esa_working if host == ESA_HOST else fresh_dnev
            hop = self._send_raw(
                "GET",
                next_url,
                cookies=hop_cookies,
                allow_redirects=False,
                timeout=20,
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

    def ensure_session(self) -> None:
        tok = self.jwt_token
        if tok and not jwt_is_expired(tok, leeway_seconds=300):
            return
        if self.sync_from_shared_sqlite():
            tok = self.jwt_token
            if tok and not jwt_is_expired(tok, leeway_seconds=300):
                return
        if self.refresh_sso(failed_jwt=tok):
            return
        if self.login_with_email():
            return
        if not self.jwt_token:
            raise RuntimeError(
                "No valid dnevnik2 session. Set DIARY_JWT_TOKEN + DIARY_ESA_SESSION or DIARY_EMAIL/DIARY_PASSWORD."
            )

    def _dnevnik_request_headers_and_cookies(self) -> tuple[dict[str, str], dict[str, str], str]:
        with self._auth_lock:
            cookies = dict(self.dnevnik_cookies)
            tok = cookies.get("X-JWT-Token", "")
        headers = {
            "Accept": "application/json, text/plain, */*",
            "X-Requested-With": "XMLHttpRequest",
        }
        if tok:
            headers["X-JWT-Token"] = tok
        return headers, cookies, tok

    def api_request(
        self,
        method: str,
        path: str,
        *,
        params: dict[str, Any] | list[tuple[str, Any]] | None = None,
        form_data: dict[str, Any] | None = None,
        json_body: dict[str, Any] | None = None,
        timeout: float = 20.0,
    ) -> dict[str, Any]:
        self.ensure_session()
        url = f"{PORTAL_BASE}{path}"
        for attempt in range(2):
            headers, cookies, used_jwt = self._dnevnik_request_headers_and_cookies()
            resp = self._send_raw(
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
                if self.refresh_sso(failed_jwt=used_jwt) or self.login_with_email():
                    continue
                raise PermissionError(f"Portal session expired (HTTP {resp.status_code} on {path})")
            resp.raise_for_status()
            parsed = resp.json()
            if not isinstance(parsed, dict):
                raise RuntimeError(f"Unexpected non-object JSON from {path}")
            return parsed
        raise PermissionError("Portal session expired after retry")

    def api_get(self, path: str, params: dict[str, Any] | list[tuple[str, Any]] | None = None) -> dict[str, Any]:
        return self.api_request("GET", path, params=params)

    def get_all_pages(self, path: str, base_params: list[tuple[str, Any]], max_pages: int = 10) -> list[dict[str, Any]]:
        items: list[dict[str, Any]] = []
        page = 1
        while page <= max_pages:
            params = list(base_params) + [("p_page", str(page))]
            body = self.api_get(path, params=params)
            data = body.get("data")
            if not isinstance(data, dict):
                raise RuntimeError(f"Portal returned invalid data envelope on {path} page {page}")
            chunk = data.get("items")
            if not isinstance(chunk, list):
                raise RuntimeError(f"Portal returned non-list items on {path} page {page}")
            items.extend(chunk)
            last = int(data.get("last") or data.get("total_pages") or 1)
            if not chunk or page >= last:
                break
            page += 1
        return items

    def fetch_students(self, force_refresh: bool = False) -> list[dict[str, Any]]:
        now = time.monotonic()
        if not force_refresh and self._students_cache and (now - self._students_cache_ts) < 6 * 3600:
            return self._students_cache

        profiles: list[dict[str, Any]] = []
        try:
            children = self.get_all_pages("/api/journal/person/related-child-list", [])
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
            persons = self.get_all_pages("/api/journal/person/related-person-list", [])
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

    def fetch_periods(self, group_id: int, today_msk: date, force_refresh: bool = False) -> list[dict[str, Any]]:
        now = time.monotonic()
        cached = self._periods_cache.get(group_id)
        if not force_refresh and cached and cached[0] == today_msk and (now - cached[1]) < 3600:
            return cached[2]
        periods = self.get_all_pages(
            "/api/group/group/get-list-period",
            [("p_group_ids[]", str(group_id)), ("p_limit", "500")],
        )
        if periods:
            self._periods_cache[group_id] = (today_msk, now, periods)
        return periods

    def fetch_period_marks(self, education_id: int, date_from: str, date_to: str) -> list[dict[str, Any]]:
        return self.get_all_pages(
            "/api/journal/estimate/table",
            [
                ("p_educations[]", str(education_id)),
                ("p_date_from", date_from),
                ("p_date_to", date_to),
                ("p_limit", "1000"),
            ],
        )

    def fetch_gateway_events(self, education_id: int, limit: int = 30) -> list[dict[str, Any]]:
        body = self.api_get(
            "/api/journal/acs/list",
            params=[("p_limit", str(limit)), ("p_page", "1"), ("p_education", str(education_id))],
        )
        return (body.get("data") or {}).get("items") or []

    def fetch_food_accounts(self, reg_id: str) -> list[dict[str, Any]]:
        if not reg_id:
            return []
        body = self.api_request(
            "POST",
            "/fps/api/netrika/mobile/v1/accounts/",
            form_data={"RegId": reg_id},
            timeout=20.0,
        )
        return body.get("accounts") or (body.get("data") or {}).get("accounts") or []

    def fetch_upcoming_lessons(
        self, education_id: int, today_msk: date, days_ahead: int = 10
    ) -> list[dict[str, Any]]:
        d_from = today_msk.strftime("%d.%m.%Y 00:00:00")
        d_to = (today_msk + timedelta(days=days_ahead)).strftime("%d.%m.%Y 23:59:59")
        return self.get_all_pages(
            "/api/journal/lesson/list-by-education",
            [
                ("p_educations[]", str(education_id)),
                ("p_datetime_from", d_from),
                ("p_datetime_to", d_to),
            ],
            max_pages=8,
        )


def pick_current_period(periods: list[dict[str, Any]], today: date) -> dict[str, Any] | None:
    study = [p for p in periods if "каникул" not in str(p.get("name") or "").lower()]
    if not study:
        return None
    active: list[tuple[date, dict[str, Any]]] = []
    for p in study:
        s = parse_ru_date(p.get("date_from"))
        e = parse_ru_date(p.get("date_to"))
        if s and e and s <= today <= e:
            active.append((e, p))
    if active:
        active.sort(key=lambda pair: pair[0])
        return active[0][1]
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


def evaluate_marks(
    cfg: Config,
    stu_state: dict[str, Any],
    period_id: int,
    raw_marks: list[dict[str, Any]],
    *,
    fetch_trusted: bool = True,
) -> list[dict[str, str]]:
    """
    Compare current period marks against previous snapshot and return 1 Bark push per event.
    - Tracks added, corrected, AND removed marks.
    - NEVER batches multiple marks into a digest push.
    - Guards against false removal storms on empty/untrusted/mass-drop API responses.
    - Seamlessly hydrates from v1 `mark_baselines`/`mark_values` without re-notifying old marks.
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

    # First-time silent seed (neither v2 nor legacy state exists for this period)
    if not has_v2 and not has_legacy:
        if not fetch_trusted:
            return []
        v2_store[period_key] = {str(mid): rec for mid, rec in sorted(current_map.items())}
        stu_state.setdefault("mark_baselines", {})[period_key] = sorted(current_map.keys())
        stu_state.setdefault("mark_values", {})[period_key] = {str(mid): rec["val"] for mid, rec in current_map.items()}
        log.info("Established silent marks baseline for %s (%d marks).", period_key, len(current_map))
        return []

    # Build previous map (hydrate from legacy v1 state on first v2 run if needed)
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
            "Hydrated v1 marks baseline for %s (%d existing marks preserved without re-notification).",
            period_key,
            len(prev_map),
        )

    # Guard against empty / truncated / untrusted fetches causing false removal storms
    if not fetch_trusted:
        log.warning("Skipping marks diff for %s: fetch marked untrusted.", period_key)
        return []

    if len(prev_map) > 0 and len(current_map) == 0:
        log.warning(
            "Skipping marks diff for %s: empty payload received while %d marks existed (false-removal guard).",
            period_key,
            len(prev_map),
        )
        return []

    can_detect_removals = not migrating_from_legacy
    if can_detect_removals and len(prev_map) >= 5 and len(current_map) < len(prev_map) * 0.5:
        log.warning(
            "Suppressing removals for %s: mark count dropped sharply (%d -> %d); keeping previous snapshot.",
            period_key,
            len(prev_map),
            len(current_map),
        )
        return []

    # Classify per-mark events (1 event per mark ID)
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

    # Persist updated snapshot
    v2_store[period_key] = {str(mid): rec for mid, rec in sorted(current_map.items())}
    stu_state.setdefault("mark_baselines", {})[period_key] = sorted(current_map.keys())
    stu_state.setdefault("mark_values", {})[period_key] = {str(mid): rec["val"] for mid, rec in current_map.items()}

    if not events_by_subject:
        return []

    pushes: list[dict[str, str]] = []
    for subj in sorted(events_by_subject.keys()):
        working: dict[int, dict[str, Any]] = {
            mid: dict(rec) for mid, rec in prev_map.items() if rec.get("subject") == subj
        }
        group_name = f"Оценки · {subj}"

        for kind, mid, old_rec, new_rec in events_by_subject[subj]:
            before_avg = weighted_average(list(working.values()), cfg.use_weights)

            if kind == "removed" and old_rec is not None:
                working.pop(mid, None)
                after_avg = weighted_average(list(working.values()), cfg.use_weights)
                coef = fmt_coef(float(old_rec.get("weight") or 1.0))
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
            elif kind == "corrected" and old_rec is not None and new_rec is not None:
                working[mid] = dict(new_rec)
                after_avg = weighted_average(list(working.values()), cfg.use_weights)
                coef = fmt_coef(float(new_rec.get("weight") or 1.0))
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
            elif kind == "added" and new_rec is not None:
                working[mid] = dict(new_rec)
                after_avg = weighted_average(list(working.values()), cfg.use_weights)
                coef = fmt_coef(float(new_rec.get("weight") or 1.0))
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
    """
    Detect newly added or updated homework for upcoming lessons (date >= today_msk).
    Establishes a silent baseline on first run so it never spams existing homework.
    """
    seen: dict[str, dict[str, str]] = stu_state.setdefault("homework_seen", {})
    has_baseline = bool(stu_state.get("has_homework_baseline", False))

    upcoming: dict[str, dict[str, Any]] = {}
    for lesson in lessons:
        parsed = _extract_lesson_homework(lesson)
        if not parsed or parsed["date"] < today_msk:
            continue
        # Merge if duplicate lesson key appears on paginated fetch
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

    # Prune old homework entries (> 7 days in the past)
    cutoff_iso = (today_msk - timedelta(days=7)).isoformat()
    for k in list(seen.keys()):
        if str(seen[k].get("date") or "") < cutoff_iso:
            del seen[k]

    return pushes


def load_state(path: Path) -> dict[str, Any]:
    if not path.exists():
        return {"students": {}}
    try:
        data = json.loads(path.read_text(encoding="utf-8"))
        if isinstance(data, dict):
            data.setdefault("students", {})
            return data
    except Exception as exc:
        log.warning("Could not parse %s (%s); starting fresh state.", path, exc)
    return {"students": {}}


def save_state(path: Path, state: dict[str, Any]) -> None:
    path.parent.mkdir(parents=True, exist_ok=True)
    tmp = path.with_suffix(".json.tmp")
    payload = json.dumps(state, ensure_ascii=False, indent=2)
    with open(tmp, "w", encoding="utf-8", newline="\n") as fh:
        fh.write(payload)
        fh.flush()
        os.fsync(fh.fileno())
    os.replace(tmp, path)


def next_sleep_seconds(cfg: Config, now_msk: datetime | None = None) -> int:
    now = now_msk or datetime.now(MOSCOW_TZ)
    # Mon..Sat 07:30..20:30 MSK -> active school window
    minutes = now.hour * 60 + now.minute
    if now.weekday() < 6 and (7 * 60 + 30) <= minutes <= (20 * 60 + 30):
        return cfg.poll_school_sec
    return cfg.poll_offhours_sec


def run_cycle(
    cfg: Config,
    portal: DiaryPortalClient,
    bark: BarkClient,
    state: dict[str, Any],
) -> dict[str, Any]:
    t0 = time.monotonic()
    today_msk = datetime.now(MOSCOW_TZ).date()

    # Ensure session once before launching concurrent endpoint fetches
    portal.ensure_session()

    students = portal.fetch_students()
    if not students:
        log.warning("Portal returned no students.")
        return {"ok": False, "pushes": 0, "elapsed_ms": int((time.monotonic() - t0) * 1000)}

    if cfg.education_id:
        selected = [s for s in students if s["education_id"] == cfg.education_id] or [students[0]]
    else:
        selected = [students[0]]

    students_state = state.setdefault("students", {})
    total_pushes = 0
    errors: list[str] = []

    for stu in selected:
        edu_id = int(stu["education_id"])
        grp_id = int(stu["group_id"])
        reg_id = str(stu.get("reg_id") or cfg.reg_id or "")
        stu_state = students_state.setdefault(str(edu_id), {})
        outgoing: list[dict[str, str]] = []

        def _fetch_grades() -> tuple[int, list[dict[str, Any]]] | None:
            periods = portal.fetch_periods(grp_id, today_msk)
            current = pick_current_period(periods, today_msk)
            if not current:
                return None
            pid = int((current.get("identity") or {}).get("id") or 0)
            marks = portal.fetch_period_marks(edu_id, current["date_from"], current["date_to"])
            return pid, marks

        tasks: dict[str, concurrent.futures.Future[Any]] = {}
        with concurrent.futures.ThreadPoolExecutor(max_workers=4) as pool:
            if cfg.notify_grades:
                tasks["grades"] = pool.submit(_fetch_grades)
            if cfg.notify_gateway:
                tasks["gateway"] = pool.submit(portal.fetch_gateway_events, edu_id, 30)
            if cfg.notify_low_balance and reg_id:
                tasks["food"] = pool.submit(portal.fetch_food_accounts, reg_id)
            if cfg.notify_homework:
                tasks["homework"] = pool.submit(
                    portal.fetch_upcoming_lessons, edu_id, today_msk, cfg.homework_days_ahead
                )

            if "grades" in tasks:
                try:
                    res = tasks["grades"].result()
                    if res is not None:
                        pid, marks = res
                        outgoing.extend(evaluate_marks(cfg, stu_state, pid, marks, fetch_trusted=True))
                except Exception as exc:
                    errors.append(f"grades:{exc}")
                    log.error("Marks check failed for edu=%s: %s", edu_id, exc)

            if "gateway" in tasks:
                try:
                    events = tasks["gateway"].result()
                    outgoing.extend(
                        evaluate_gateway(stu_state, events, today_msk, str(stu.get("institution_name") or ""))
                    )
                except Exception as exc:
                    errors.append(f"gateway:{exc}")
                    log.error("Gateway check failed for edu=%s: %s", edu_id, exc)

            if "food" in tasks:
                try:
                    accounts = tasks["food"].result()
                    outgoing.extend(evaluate_low_balance(cfg, stu_state, accounts, today_msk))
                except Exception as exc:
                    errors.append(f"food:{exc}")
                    log.error("Food balance check failed for edu=%s: %s", edu_id, exc)

            if "homework" in tasks:
                try:
                    lessons = tasks["homework"].result()
                    outgoing.extend(evaluate_homework(stu_state, lessons, today_msk))
                except Exception as exc:
                    errors.append(f"homework:{exc}")
                    log.error("Homework check failed for edu=%s: %s", edu_id, exc)

        for msg in outgoing:
            try:
                bark.send(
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

    if portal.auth_changed or "auth" not in state:
        state["auth"] = portal.export_auth()
        portal.auth_changed = False
    save_state(cfg.state_path, state)

    elapsed_ms = int((time.monotonic() - t0) * 1000)
    log.info(
        "Poll cycle done in %dms (via=%s, pushes=%d, errors=%d).",
        elapsed_ms,
        portal.last_transport_used,
        total_pushes,
        len(errors),
    )
    return {"ok": len(errors) == 0, "pushes": total_pushes, "errors": errors, "elapsed_ms": elapsed_ms}


def run_doctor(cfg: Config, state: dict[str, Any]) -> int:
    ok = True
    try:
        t0 = time.monotonic()
        r = requests.get(f"{cfg.bark_server}/ping", timeout=10)
        ms = int((time.monotonic() - t0) * 1000)
        print(f"[OK] Bark {cfg.bark_server}/ping -> HTTP {r.status_code} ({ms}ms) {r.text.strip()[:80]}")
    except Exception as exc:
        ok = False
        print(f"[FAIL] Bark {cfg.bark_server}/ping -> {exc}")

    portal = DiaryPortalClient(cfg, state)
    try:
        # Test direct probe
        try:
            t0 = time.monotonic()
            r_dir = portal._send_raw(
                "GET",
                f"{PORTAL_BASE}/api/journal/esa/sso-key-url",
                params={"p_redirect_url": PORTAL_BASE},
                cookies={},
                headers={"Accept": "application/json, text/plain, */*", "X-Requested-With": "XMLHttpRequest"},
                timeout=8.0,
                force_via="direct",
            )
            ms = int((time.monotonic() - t0) * 1000)
            print(f"[OK] Direct dnevnik2.petersburgedu.ru -> HTTP {r_dir.status_code} ({ms}ms)")
        except Exception as exc:
            print(f"[WARN] Direct dnevnik2.petersburgedu.ru -> {exc}")
            if cfg.diary_transport == "direct":
                ok = False

        # Test Yandex relay probe if configured
        if cfg.diary_relay_url:
            try:
                t0 = time.monotonic()
                r_rel = portal._send_raw(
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
                    f"[OK] Yandex Relay ({urlparse(cfg.diary_relay_url).hostname}) -> HTTP {r_rel.status_code} ({ms}ms)"
                )
            except Exception as exc:
                print(f"[FAIL] Yandex Relay -> {exc}")
                if cfg.diary_transport == "relay":
                    ok = False

        exp = jwt_exp_ts(portal.jwt_token)
        rem = int(exp - time.time()) if exp else 0
        print(f"[INFO] Transport mode: {cfg.diary_transport}")
        print(f"[INFO] Rounding threshold: 4.{int(round(cfg.grade_cutoff * 100)):02d}")
        print(
            f"[INFO] BARK_DEVICE_KEY: "
            f"{'configured' if cfg.bark_key and not cfg.bark_key.startswith('PASTE_') else 'NOT SET'}"
        )
        print(
            f"[INFO] JWT token: {'present' if portal.jwt_token else 'MISSING'} "
            f"(exp={exp}, remaining={rem}s), ESA cookies: {'present' if portal.esa_cookies else 'MISSING'}"
        )
        if cfg.diary_shared_sqlite:
            print(
                f"[INFO] Shared SQLite: {cfg.diary_shared_sqlite} "
                f"(exists={Path(cfg.diary_shared_sqlite).exists()})"
            )
        print(f"[INFO] State file: {cfg.state_path} (exists={cfg.state_path.exists()})")
    finally:
        portal.close()

    return 0 if ok else 1


def main() -> int:
    parser = argparse.ArgumentParser(description="PaperlessDiary-iOS 24/7 Bark Push Relay v2")
    parser.add_argument("--env", default=".env", help="Path to .env file")
    parser.add_argument("--once", action="store_true", help="Run a single poll cycle and exit")
    parser.add_argument("--test", action="store_true", help="Send a test Bark push and exit")
    parser.add_argument("--test-title", default="PaperlessDiary Relay v2", help="Custom title for --test")
    parser.add_argument(
        "--test-body",
        default="Релей v2 запущен и готов доставлять оценки, проходную, питание и ДЗ.",
        help="Custom body for --test",
    )
    parser.add_argument("--doctor", action="store_true", help="Check Bark, direct/relay reachability, and auth")
    args = parser.parse_args()

    if Path(args.env).exists():
        load_dotenv(args.env)

    cfg = Config.from_env()
    state = load_state(cfg.state_path)

    if args.doctor:
        return run_doctor(cfg, state)

    bark = BarkClient(cfg)
    if args.test:
        try:
            bark.send(
                title=args.test_title,
                subtitle="Проверка доставки Bark",
                body=args.test_body,
                deep_link="paperlessdiary://grades",
                group=cfg.bark_group,
            )
            print("OK: test Bark push sent.")
            return 0
        finally:
            bark.close()

    if not cfg.bark_key:
        log.error("BARK_DEVICE_KEY is not configured in %s", args.env)
        bark.close()
        return 2

    stop_event = threading.Event()

    def _stop(_sig: int, _frame: Any) -> None:
        log.info("Received shutdown signal; stopping relay...")
        stop_event.set()

    signal.signal(signal.SIGINT, _stop)
    signal.signal(signal.SIGTERM, _stop)

    portal = DiaryPortalClient(cfg, state)
    log.info(
        "PaperlessDiary Bark Relay v2 started (transport=%s, poll=%ds/%ds, threshold=4.%02d, hw=%s).",
        cfg.diary_transport,
        cfg.poll_school_sec,
        cfg.poll_offhours_sec,
        int(round(cfg.grade_cutoff * 100)),
        "on" if cfg.notify_homework else "off",
    )

    try:
        while not stop_event.is_set():
            try:
                run_cycle(cfg, portal, bark, state)
            except Exception as exc:
                log.error("Poll cycle error: %s", exc)
            if args.once:
                break
            wait_sec = next_sleep_seconds(cfg)
            stop_event.wait(timeout=wait_sec)
    finally:
        portal.close()
        bark.close()

    return 0


if __name__ == "__main__":
    sys.exit(main())
