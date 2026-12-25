# PaperlessDiary-iOS Sync Hub v3 + Bark 24/7 Push Relay

Асинхронный (`asyncio` + `aiohttp`) Linux-хаб на **SQLite WAL** с мгновенным HTTPS Sync & Proxy API для iOS-приложения и 24/7 APNs-уведомлениями через **Bark** (`id1403753865`).

## Возможности v3
- **True Async (`asyncio` + `aiohttp`) + IPv4-pinned Keep-Alive пулы (`AF_INET`, `ttl_dns_cache=300`)**: полностью исключает 5-секундные IPv6 DNS-таймауты для Yandex Cloud Function и Bark APNs.
- **SQLite WAL (`hub.db`)**: хранит KV-состояние, прогретый снапшот + ETag (с предсжатым `gzip`) и постоянный 24/7 журнал изменений оценок (`grade_changes`: добавленные, исправленные, удалённые).
- **Аутентифицированный HTTPS Sync & Proxy API (`0.0.0.0:443`)**:
  - `GET /v1/health` — статус демона, время и задержка последнего опроса, транспорт, срок TLS-сертификата.
  - `GET /v1/snapshot` — прогретый снапшот всех данных дневника (`If-None-Match` → `304`, `gzip`).
  - `POST /v1/refresh` — single-flight принудительный опрос портала.
  - `GET /v1/changes?limit=200` — журнал изменений оценок 24/7.
  - `POST /v1/proxy` — безопасный прокси с allowlist (`dnevnik2.petersburgedu.ru`, `esa.petersburgedu.ru`) и серверной сессией.
  - `404` stealth на `/` и неизвестных путях; `401` без валидного `Authorization: Bearer <token>`; горячая перезагрузка TLS-сертификата по `SIGHUP` (`paperlessdiary-cert-sync.path`).
- **Ноль батчинга (1 событие = 1 пуш)**: отдельные пуши в Bark для новых, исправленных и удалённых оценок (с точным коэффициентом `×1,0`..`×1,5`, изменением взвешенного среднего и порогом округления), проходной, баланса питания и нового/обновлённого ДЗ.

## Тесты
```bash
python3 -m unittest discover -s tests -v
```
