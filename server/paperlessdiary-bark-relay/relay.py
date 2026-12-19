#!/usr/bin/env python3
"""
PaperlessDiary-iOS -> Bark 24/7 Push Relay for Linux VPS.

Polls dnevnik2.petersburgedu.ru for new/corrected grades, turnstile (ACS) entry/exit,
and low canteen card balance, then sends instant APNs pushes via Bark (`POST /push`)
with paperlessdiary:// deep links.
"""

from __future__ import annotations

import argparse
import base64
import json
import logging
import os
import re
import signal
import sys
import time
from dataclasses import dataclass
from datetime import date, datetime, timedelta, timezone
from decimal import Decimal, InvalidOperation
from http.cookies import SimpleCookie
from pathlib import Path
from typing import Any
from urllib.parse import quote, urlencode, urljoin, urlparse

import requests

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

SUMMARY_MARKERS = ("четверт", "полугод", "годов", "итогов", "триместр", "экзамен")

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
    if abs(val - round(val)) < 1e-6:
        return str(int(round(val)))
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
        if text.isdigit():
            val = int(text)
            if 1 <= val <= 5:
                return val
    return None


def is_period_summary_mark(item: dict[str, Any]) -> bool:
    code = str(item.get("estimate_type_code") or "").strip()
    if code.isdigit() and 3002 <= int(code) <= 3013:
        return True
    name = str(item.get("estimate_type_name") or "").lower()
    return any(marker in name for marker in SUMMARY_MARKERS)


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


def jwt_is_expired(token: str, leeway_seconds: int = 300) -> bool:
    parts = token.strip().split(".")
    if len(parts) < 2:
        return False
    payload = parts[1].replace("-", "+").replace("_", "/")
    payload += "=" * ((4 - len(payload) % 4) % 4)
    try:
        claims = json.loads(base64.b64decode(payload).decode("utf-8"))
        exp = claims.get("exp")
        if isinstance(exp, (int, float)):
            return time.time() + leeway_seconds >= float(exp)
    except Exception:
        return False
    return False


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
    diary_proxy: str
    diary_relay_url: str
    diary_relay_secret: str
    education_id: int | None
    grade_cutoff: float
    use_weights: bool
    low_balance_rub: int
    notify_grades: bool
    notify_gateway: bool
    notify_low_balance: bool
    poll_school_sec: int
    poll_offhours_sec: int
    state_path: Path

    @classmethod
    def from_env(cls) -> "Config":
        server, key = parse_bark_destination(
            os.getenv("BARK_SERVER_URL", "https://api.day.app"),
            os.getenv("BARK_DEVICE_KEY", ""),
        )
        raw_edu = (os.getenv("DIARY_EDUCATION_ID") or "").strip()
        edu_id = int(raw_edu) if raw_edu.isdigit() and int(raw_edu) > 0 else None
        cutoff = env_float("GRADE_CUTOFF", 0.60)
        if cutoff >= 4.0:
            cutoff -= 4.0
        cutoff = max(0.50, min(0.80, round(cutoff * 20) / 20))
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
            diary_proxy=(os.getenv("DIARY_PROXY") or "").strip(),
            diary_relay_url=(os.getenv("DIARY_RELAY_URL") or "").strip(),
            diary_relay_secret=(os.getenv("DIARY_RELAY_SECRET") or "").strip(),
            education_id=edu_id,
            grade_cutoff=cutoff,
            use_weights=env_bool("USE_WEIGHTS", True),
            low_balance_rub=env_int("LOW_BALANCE_RUB", 200, minimum=1),
            notify_grades=env_bool("NOTIFY_GRADES", True),
            notify_gateway=env_bool("NOTIFY_GATEWAY", True),
            notify_low_balance=env_bool("NOTIFY_LOW_BALANCE", True),
            poll_school_sec=env_int("POLL_SCHOOL_SECONDS", 120, minimum=30),
            poll_offhours_sec=env_int("POLL_OFFHOURS_SECONDS", 900, minimum=60),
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


class BarkClient:
    def __init__(self, cfg: Config) -> None:
        self.cfg = cfg
        self.http = requests.Session()

    def send(
        self,
        title: str,
        body: str,
        deep_link: str,
        subtitle: str | None = None,
        level: str | None = None,
    ) -> None:
        if not self.cfg.bark_key:
            raise RuntimeError("BARK_DEVICE_KEY is empty")
        payload: dict[str, Any] = {
            "device_key": self.cfg.bark_key,
            "title": title,
            "body": body,
            "url": deep_link,
            "level": level or self.cfg.bark_level,
            "group": self.cfg.bark_group,
            "isArchive": 1,
        }
        if subtitle:
            payload["subtitle"] = subtitle
        if self.cfg.bark_icon:
            payload["icon"] = self.cfg.bark_icon
        if self.cfg.bark_sound:
            payload["sound"] = self.cfg.bark_sound

        endpoint = f"{self.cfg.bark_server}/push"
        resp = self.http.post(endpoint, json=payload, timeout=15)
        try:
            data = resp.json()
        except Exception:
            data = {}
        if resp.status_code >= 300 or (isinstance(data, dict) and data.get("code") not in (None, 200)):
            raise RuntimeError(f"Bark push failed ({resp.status_code}): {data or resp.text[:200]}")
        log.info("Bark push delivered: %s -> %s", title, deep_link)


@dataclass
class PortalResponse:
    status_code: int
    headers: dict[str, str]
    set_cookies: list[str]
    text: str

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


class DiaryPortalClient:
    def __init__(self, cfg: Config, state: dict[str, Any]) -> None:
        self.cfg = cfg
        self.http = requests.Session()
        self.http.headers.update({"User-Agent": USER_AGENT})
        if cfg.diary_proxy and not cfg.diary_relay_url:
            self.http.proxies.update({"http": cfg.diary_proxy, "https": cfg.diary_proxy})
        self.relay_http = requests.Session()
        saved_auth = state.get("auth") or {}
        self.jwt_token: str = saved_auth.get("jwt_token") or cfg.jwt_token
        self.sso_key: str = saved_auth.get("sso_key") or cfg.sso_key
        self.extra_cookies: dict[str, str] = dict(saved_auth.get("extra_cookies") or {})
        self.auth_changed = False

    def export_auth(self) -> dict[str, Any]:
        return {
            "jwt_token": self.jwt_token,
            "sso_key": self.sso_key,
            "extra_cookies": self.extra_cookies,
        }

    def _cookie_header(self) -> str:
        pairs: list[str] = []
        if self.jwt_token:
            pairs.append(f"X-JWT-Token={self._safe_cookie(self.jwt_token)}")
        if self.sso_key:
            pairs.append(f"sso-key={self._safe_cookie(self.sso_key)}")
        for k, v in sorted(self.extra_cookies.items()):
            if k.lower() in {"x-jwt-token", "sso-key"} or not v:
                continue
            pairs.append(f"{k}={self._safe_cookie(v)}")
        return "; ".join(pairs)

    @staticmethod
    def _safe_cookie(val: str) -> str:
        val = val.strip()
        if "%" in val:
            return val
        return quote(val, safe="-._~!$&'()*+/:@?")

    def _absorb_cookies(self, resp: PortalResponse) -> None:
        for raw_cookie in resp.set_cookies:
            jar = SimpleCookie()
            try:
                jar.load(raw_cookie)
            except Exception:
                continue
            for name, morsel in jar.items():
                val = morsel.value
                if not val:
                    continue
                if name == "X-JWT-Token":
                    self.jwt_token = val
                    self.auth_changed = True
                elif name == "sso-key":
                    self.sso_key = val
                    self.auth_changed = True
                else:
                    self.extra_cookies[name] = val
                    self.auth_changed = True
        hdr_jwt = resp.header("X-JWT-Token")
        if hdr_jwt and hdr_jwt.strip().startswith("eyJ"):
            self.jwt_token = hdr_jwt.strip()
            self.auth_changed = True

    def _send_raw(
        self,
        method: str,
        url: str,
        *,
        params: dict[str, Any] | list[tuple[str, Any]] | None = None,
        headers: dict[str, str] | None = None,
        json_body: dict[str, Any] | None = None,
        form_data: dict[str, Any] | None = None,
        timeout: int = 20,
        allow_redirects: bool = False,
    ) -> PortalResponse:
        full_url = url
        if params:
            sep = "&" if "?" in full_url else "?"
            full_url = f"{full_url}{sep}{urlencode(params, doseq=True)}"

        req_headers = {"User-Agent": USER_AGENT, **(headers or {})}
        body_str: str | None = None
        if json_body is not None:
            body_str = json.dumps(json_body, ensure_ascii=False)
            req_headers.setdefault("Content-Type", "application/json; charset=utf-8")
        elif form_data is not None:
            body_str = urlencode(form_data, doseq=True)
            req_headers.setdefault("Content-Type", "application/x-www-form-urlencoded; charset=utf-8")

        if self.cfg.diary_relay_url:
            relay_payload: dict[str, Any] = {
                "method": method.upper(),
                "url": full_url,
                "headers": req_headers,
                "timeout": min(max(float(timeout), 5.0), 25.0),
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
                        timeout=timeout + 8,
                    )
                    if rr.status_code in (429, 502, 503, 504) and attempt < 2:
                        time.sleep(1.0 * (attempt + 1))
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
                    )
                except Exception as exc:
                    last_exc = exc
                    if attempt < 2:
                        self.relay_http.close()
                        self.relay_http = requests.Session()
                        time.sleep(1.0 * (attempt + 1))
                        continue
                    raise
            raise last_exc or RuntimeError("Relay request failed")

        r = self.http.request(
            method.upper(),
            full_url,
            headers=req_headers,
            data=body_str.encode("utf-8") if body_str is not None else None,
            allow_redirects=allow_redirects,
            timeout=timeout,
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
        )

    def login_with_email(self) -> bool:
        if not self.cfg.email or not self.cfg.password:
            return False
        log.info("Logging into dnevnik2.petersburgedu.ru via email/password...")
        resp = self._send_raw(
            "POST",
            f"{PORTAL_BASE}/api/user/auth/login",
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
        self._absorb_cookies(resp)
        try:
            body = resp.json()
            data = body.get("data") if isinstance(body, dict) else None
            if isinstance(data, dict):
                tok = data.get("token") or data.get("jwt")
                if isinstance(tok, str) and tok.strip():
                    self.jwt_token = tok.strip()
                    self.auth_changed = True
        except Exception:
            pass
        return resp.status_code == 200 and bool(self.jwt_token)

    def refresh_sso(self) -> bool:
        if not self.jwt_token and not self.sso_key:
            return False
        log.info("Attempting silent SSO token refresh...")
        old_jwt = self.jwt_token

        resp = self._send_raw(
            "GET",
            f"{PORTAL_BASE}/api/journal/esa/sso-key-url",
            params={"p_redirect_url": PORTAL_BASE},
            headers={
                "Accept": "application/json, text/plain, */*",
                "X-Requested-With": "XMLHttpRequest",
                "Cookie": self._cookie_header(),
                **({"X-JWT-Token": self.jwt_token} if self.jwt_token else {}),
            },
            allow_redirects=False,
            timeout=20,
        )
        self._absorb_cookies(resp)
        next_url = None
        try:
            data = resp.json()
            next_url = (data.get("data") or {}).get("url")
        except Exception:
            m = re.search(r'"url"\s*:\s*"([^"]+)"', resp.text)
            if m:
                next_url = m.group(1).replace("\\/", "/")
        if not next_url:
            return False

        for _ in range(10):
            parsed = urlparse(next_url)
            if "gosuslugi.ru" in (parsed.hostname or "").lower():
                break
            hop = self._send_raw(
                "GET",
                next_url,
                headers={"Cookie": self._cookie_header()},
                allow_redirects=False,
                timeout=20,
            )
            self._absorb_cookies(hop)
            if self.jwt_token and self.jwt_token != old_jwt and not jwt_is_expired(self.jwt_token, 60):
                log.info("Silent SSO refresh succeeded.")
                return True
            loc = hop.header("Location")
            if 300 <= hop.status_code < 400 and loc:
                next_url = urljoin(next_url, loc)
            else:
                break
        return bool(self.jwt_token and self.jwt_token != old_jwt)

    def ensure_session(self) -> None:
        if self.jwt_token and not jwt_is_expired(self.jwt_token):
            return
        if self.refresh_sso():
            return
        if self.login_with_email():
            return
        if not self.jwt_token:
            raise RuntimeError("No valid dnevnik2 session. Set DIARY_EMAIL/DIARY_PASSWORD or DIARY_JWT_TOKEN.")

    def api_get(self, path: str, params: dict[str, Any] | list[tuple[str, Any]] | None = None) -> dict[str, Any]:
        self.ensure_session()
        url = f"{PORTAL_BASE}{path}"
        for attempt in range(2):
            headers = {
                "Accept": "application/json, text/plain, */*",
                "X-Requested-With": "XMLHttpRequest",
                "Cookie": self._cookie_header(),
                "X-JWT-Token": self.jwt_token,
            }
            resp = self._send_raw("GET", url, params=params, headers=headers, timeout=22)
            self._absorb_cookies(resp)
            if resp.status_code in (401, 403) and attempt == 0:
                if self.refresh_sso() or self.login_with_email():
                    continue
                raise PermissionError("Portal session expired (401/403)")
            resp.raise_for_status()
            return resp.json()
        raise PermissionError("Portal session expired")

    def get_all_pages(self, path: str, base_params: list[tuple[str, Any]], max_pages: int = 10) -> list[dict[str, Any]]:
        items: list[dict[str, Any]] = []
        page = 1
        while page <= max_pages:
            params = list(base_params) + [("p_page", str(page))]
            body = self.api_get(path, params=params)
            data = body.get("data") or {}
            chunk = data.get("items") or []
            if isinstance(chunk, list):
                items.extend(chunk)
            last = data.get("last") or data.get("total_pages") or 1
            if not chunk or page >= int(last):
                break
            page += 1
        return items

    def fetch_students(self) -> list[dict[str, Any]]:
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
        return active or profiles

    def fetch_periods(self, group_id: int) -> list[dict[str, Any]]:
        return self.get_all_pages(
            "/api/group/group/get-list-period",
            [("p_group_ids[]", str(group_id)), ("p_limit", "500")],
        )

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
        self.ensure_session()
        resp = self._send_raw(
            "POST",
            f"{PORTAL_BASE}/fps/api/netrika/mobile/v1/accounts/",
            form_data={"RegId": reg_id},
            headers={
                "Accept": "application/json, text/plain, */*",
                "X-Requested-With": "XMLHttpRequest",
                "Cookie": self._cookie_header(),
                "X-JWT-Token": self.jwt_token,
            },
            timeout=20,
        )
        resp.raise_for_status()
        body = resp.json()
        if isinstance(body, dict):
            return body.get("accounts") or (body.get("data") or {}).get("accounts") or []
        return []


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


def subject_average(marks: list[dict[str, Any]], use_weights: bool) -> float | None:
    total_w = 0.0
    total_s = 0.0
    for m in marks:
        val = parse_numeric_mark(m)
        if val is None or is_period_summary_mark(m):
            continue
        w = weight_for_type(m.get("estimate_type_name")) if use_weights else 1.0
        total_w += w
        total_s += val * w
    return (total_s / total_w) if total_w > 0 else None


def evaluate_marks(
    cfg: Config,
    stu_state: dict[str, Any],
    period_id: int,
    raw_marks: list[dict[str, Any]],
) -> list[dict[str, str]]:
    period_key = f"p_{period_id}"
    seen_map: dict[str, list[int]] = stu_state.setdefault("mark_baselines", {})
    val_map: dict[str, dict[str, int]] = stu_state.setdefault("mark_values", {})

    # Deduplicate and filter valid current numeric marks
    marks: list[dict[str, Any]] = []
    seen_in_batch: set[int] = set()
    for m in raw_marks:
        mid = int(m.get("id") or 0)
        val = parse_numeric_mark(m)
        if mid <= 0 or val is None or is_period_summary_mark(m) or mid in seen_in_batch:
            continue
        seen_in_batch.add(mid)
        marks.append(m)

    prev_ids = set(seen_map.get(period_key) or [])
    prev_vals = {int(k): int(v) for k, v in (val_map.get(period_key) or {}).items()}

    observed = dict(prev_vals)
    for m in marks:
        observed[int(m["id"])] = parse_numeric_mark(m)  # type: ignore[assignment]
    val_map[period_key] = {str(k): v for k, v in observed.items()}

    if period_key not in seen_map:
        seen_map[period_key] = sorted(seen_in_batch)
        log.info("Established silent baseline for %s (%d marks).", period_key, len(seen_in_batch))
        return []

    corrections = {
        mid: old_val
        for mid, old_val in prev_vals.items()
        if mid in prev_ids and mid in seen_in_batch and observed.get(mid) != old_val
    }
    changed = [m for m in marks if int(m["id"]) not in prev_ids or int(m["id"]) in corrections]
    seen_map[period_key] = sorted(prev_ids | seen_in_batch)
    if not changed:
        return []

    def label_val(m: dict[str, Any]) -> str:
        mid = int(m["id"])
        val = parse_numeric_mark(m)
        if mid in corrections:
            return f"{corrections[mid]} → {val}"
        return str(val)

    # Collapse 3+ simultaneous marks into 1 digest push
    if len(changed) >= 3:
        parts = [f"{str(m.get('subject_name') or 'Предмет').split()[0]} {label_val(m)}" for m in changed[:6]]
        if len(changed) > 6:
            parts.append(f"+{len(changed) - 6}")
        return [
            {
                "title": f"Новые оценки ({len(changed)})",
                "subtitle": "Дневник обновился",
                "body": " · ".join(parts),
                "url": "paperlessdiary://grades",
            }
        ]

    # Group by subject
    by_subject: dict[str, list[dict[str, Any]]] = {}
    for m in changed:
        subj = str(m.get("subject_name") or "Предмет").strip()
        by_subject.setdefault(subj, []).append(m)

    pushes: list[dict[str, str]] = []
    for subj, sub_changed in by_subject.items():
        all_subj_marks = [m for m in marks if str(m.get("subject_name") or "").strip() == subj]
        changed_ids = {int(m["id"]) for m in sub_changed}

        # Reconstruct previous marks for delta calculation
        before_marks: list[dict[str, Any]] = []
        for m in all_subj_marks:
            mid = int(m["id"])
            if mid not in changed_ids:
                before_marks.append(m)
            elif mid in corrections:
                cloned = dict(m)
                cloned["estimate_value_code"] = str(corrections[mid])
                cloned["estimate_value_name"] = str(corrections[mid])
                before_marks.append(cloned)

        after_avg = subject_average(all_subj_marks, cfg.use_weights)
        before_avg = subject_average(before_marks, cfg.use_weights)

        if len(sub_changed) == 1:
            m = sub_changed[0]
            val_str = label_val(m)
            w = weight_for_type(m.get("estimate_type_name"))
            w_tag = f" (×{fmt_coef(w)})" if cfg.use_weights and w > 1.0 else ""
            title = f"Новая оценка: {subj}" if int(m["id"]) not in corrections else f"{subj} · {val_str}"
            work_type = str(m.get("estimate_type_name") or "").strip()
            comment = str(m.get("estimate_comment") or "").strip()
            subtitle = " — ".join(p for p in (work_type, comment) if p) or None
            if after_avg is not None and before_avg is not None:
                before_g = cfg.rounded_grade(before_avg)
                after_g = cfg.rounded_grade(after_avg)
                if after_g > before_g:
                    body = f"{val_str}{w_tag} — вышел на «{after_g}»! Средний {fmt_avg(before_avg)} → {fmt_avg(after_avg)}"
                elif after_g < before_g:
                    body = f"{val_str}{w_tag} — балл снизился до «{after_g}»: {fmt_avg(before_avg)} → {fmt_avg(after_avg)}"
                else:
                    body = f"{val_str}{w_tag} — средний балл {fmt_avg(after_avg)}"
            elif after_avg is not None:
                body = f"{val_str}{w_tag} — средний балл {fmt_avg(after_avg)}"
            else:
                body = f"Оценка {val_str}{w_tag}"
            link = f"paperlessdiary://grades?period={period_id}&mark={int(m['id'])}"
        else:
            vals = ", ".join(label_val(m) for m in sub_changed)
            title = f"{subj} · {vals}"
            subtitle = None
            body = f"Средний балл {fmt_avg(after_avg)}" if after_avg is not None else "Обновление оценок"
            link = f"paperlessdiary://grades?subject={quote(subj)}"

        pushes.append({"title": title, "subtitle": subtitle or "", "body": body, "url": link})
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
                }
            )
        else:
            pushes.append(
                {
                    "title": f"Вышел из школы · {hm}",
                    "subtitle": school_name,
                    "body": "Отметка на турникете проходной.",
                    "url": "paperlessdiary://gateway",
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
        }
    ]


def load_state(path: Path) -> dict[str, Any]:
    if not path.exists():
        return {"students": {}}
    try:
        return json.loads(path.read_text(encoding="utf-8"))
    except Exception as exc:
        log.warning("Could not parse %s (%s); starting fresh state.", path, exc)
        return {"students": {}}


def save_state(path: Path, state: dict[str, Any]) -> None:
    tmp = path.with_suffix(".json.tmp")
    tmp.write_text(json.dumps(state, ensure_ascii=False, indent=2), encoding="utf-8")
    tmp.replace(path)


def next_sleep_seconds(cfg: Config) -> int:
    now = datetime.now(MOSCOW_TZ)
    # Mon..Sat 07:30..20:30 MSK -> active school window
    minutes = now.hour * 60 + now.minute
    if now.weekday() < 6 and (7 * 60 + 30) <= minutes <= (20 * 60 + 30):
        return cfg.poll_school_sec
    return cfg.poll_offhours_sec


def run_cycle(cfg: Config, bark: BarkClient, state: dict[str, Any]) -> None:
    portal = DiaryPortalClient(cfg, state)
    today_msk = datetime.now(MOSCOW_TZ).date()

    students = portal.fetch_students()
    if not students:
        log.warning("Portal returned no students.")
        return

    if cfg.education_id:
        selected = [s for s in students if s["education_id"] == cfg.education_id] or [students[0]]
    else:
        selected = [students[0]]

    students_state = state.setdefault("students", {})
    for stu in selected:
        edu_id = stu["education_id"]
        stu_state = students_state.setdefault(str(edu_id), {})
        outgoing: list[dict[str, str]] = []

        if cfg.notify_grades:
            try:
                periods = portal.fetch_periods(stu["group_id"])
                current = pick_current_period(periods, today_msk)
                if current:
                    pid = int((current.get("identity") or {}).get("id") or 0)
                    marks = portal.fetch_period_marks(edu_id, current["date_from"], current["date_to"])
                    outgoing.extend(evaluate_marks(cfg, stu_state, pid, marks))
            except Exception as exc:
                log.error("Marks check failed for edu=%s: %s", edu_id, exc)

        if cfg.notify_gateway:
            try:
                events = portal.fetch_gateway_events(edu_id, limit=30)
                outgoing.extend(evaluate_gateway(stu_state, events, today_msk, stu.get("institution_name", "")))
            except Exception as exc:
                log.error("Gateway check failed for edu=%s: %s", edu_id, exc)

        if cfg.notify_low_balance and stu.get("reg_id"):
            try:
                accounts = portal.fetch_food_accounts(stu["reg_id"])
                outgoing.extend(evaluate_low_balance(cfg, stu_state, accounts, today_msk))
            except Exception as exc:
                log.error("Food balance check failed for edu=%s: %s", edu_id, exc)

        for msg in outgoing:
            try:
                bark.send(
                    title=msg["title"],
                    body=msg["body"],
                    deep_link=msg["url"],
                    subtitle=msg.get("subtitle") or None,
                )
            except Exception as exc:
                log.error("Failed to send Bark push '%s': %s", msg["title"], exc)

    if portal.auth_changed:
        state["auth"] = portal.export_auth()
    save_state(cfg.state_path, state)


def main() -> int:
    parser = argparse.ArgumentParser(description="PaperlessDiary-iOS 24/7 Bark Push Relay")
    parser.add_argument("--env", default=".env", help="Path to .env file")
    parser.add_argument("--once", action="store_true", help="Run a single poll cycle and exit")
    parser.add_argument("--test", action="store_true", help="Send a test Bark push and exit")
    parser.add_argument("--doctor", action="store_true", help="Check Bark and dnevnik2 reachability")
    args = parser.parse_args()

    if Path(args.env).exists():
        load_dotenv(args.env)

    cfg = Config.from_env()
    bark = BarkClient(cfg)

    if args.doctor:
        ok = True
        try:
            r = requests.get(f"{cfg.bark_server}/ping", timeout=10)
            print(f"[OK] Bark {cfg.bark_server}/ping -> HTTP {r.status_code} {r.text.strip()[:80]}")
        except Exception as exc:
            ok = False
            print(f"[FAIL] Bark {cfg.bark_server}/ping -> {exc}")

        portal_probe = DiaryPortalClient(cfg, {})
        via = (
            f" via Yandex Cloud relay ({urlparse(cfg.diary_relay_url).hostname})"
            if cfg.diary_relay_url
            else (f" via {cfg.diary_proxy}" if cfg.diary_proxy else " (direct)")
        )
        try:
            r = portal_probe._send_raw(
                "GET",
                f"{PORTAL_BASE}/api/journal/esa/sso-key-url",
                params={"p_redirect_url": PORTAL_BASE},
                headers={"Accept": "application/json, text/plain, */*", "X-Requested-With": "XMLHttpRequest"},
                timeout=12,
            )
            print(f"[OK] Portal dnevnik2.petersburgedu.ru{via} -> HTTP {r.status_code}")
        except Exception as exc:
            ok = False
            print(f"[FAIL] Portal dnevnik2.petersburgedu.ru{via} -> {exc}")

        print(f"[INFO] BARK_DEVICE_KEY: {'configured' if cfg.bark_key and not cfg.bark_key.startswith('PASTE_') else 'NOT SET'}")
        has_auth = bool((cfg.email and cfg.password and not cfg.email.startswith('your_')) or cfg.jwt_token)
        print(f"[INFO] Portal auth: {'configured' if has_auth else 'NOT SET'}")
        return 0 if ok else 1

    if args.test:
        bark.send(
            title="Новая оценка: Физика",
            subtitle="Тест Linux-релея · Контрольная",
            body="5 за контрольную — средний балл 4,68",
            deep_link="paperlessdiary://grades",
        )
        print("OK: test Bark push sent.")
        return 0

    if not cfg.bark_key:
        log.error("BARK_DEVICE_KEY is not configured in %s", args.env)
        return 2

    stopping = False

    def _stop(_sig: int, _frame: Any) -> None:
        nonlocal stopping
        stopping = True
        log.info("Shutting down relay...")

    signal.signal(signal.SIGINT, _stop)
    signal.signal(signal.SIGTERM, _stop)

    state = load_state(cfg.state_path)
    log.info(
        "PaperlessDiary Bark Relay started (server=%s, level=%s, cutoff=4.%02d).",
        cfg.bark_server,
        cfg.bark_level,
        int(round(cfg.grade_cutoff * 100)),
    )

    while not stopping:
        try:
            run_cycle(cfg, bark, state)
        except Exception as exc:
            log.error("Poll cycle error: %s", exc)
        if args.once:
            break
        wait_sec = next_sleep_seconds(cfg)
        for _ in range(wait_sec):
            if stopping:
                break
            time.sleep(1)

    return 0


if __name__ == "__main__":
    sys.exit(main())
