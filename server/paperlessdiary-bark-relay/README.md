# PaperlessDiary-iOS -> Bark 24/7 Push Relay v2

Быстрый исходящий Linux-демон (не открывает входящих портов) для мгновенных iOS-уведомлений через **Bark** (`id1403753865`) с прямыми диплинками `paperlessdiary://`.

## Возможности v2
- **Умный двойной транспорт (`DIARY_TRANSPORT=auto|direct|relay|proxy`)** — постоянный пул HTTP keep-alive соединений, прямой запрос с коротким таймаутом и автоматическим fallback на Yandex Cloud Function (с circuit-breaker backoff при геоблокировке/сбоях сети).
- **Надёжная сессия Петербургского дневника** — обработка HTTP 500 `{"data":null,...}` при истечении `X-JWT-Token`, тихий SSO-рефреш со строгой изоляцией кук (`esa_cookies` только на `esa.petersburgedu.ru`, свежие куки `dnevnik2` обратно на `dnevnik2.petersburgedu.ru`) и защита от отката JWT по `exp`.
- **Ноль батчинга (1 событие = 1 отдельный пуш)**:
  - **Новые, исправленные и удалённые оценки** — название предмета (группа `Оценки · <Предмет>`), тип работы и точный вес (`×1,0`..`×1,5`), точное изменение взвешенного среднего (`Средний: 4,71 → 4,50`), переход через порог округления (`DIARY_ROUNDING_THRESHOLD=4.6`) и защита от ложных удалений при сбоях API.
  - **Домашние задания** — новые и обновлённые задания на ближайшие уроки (`paperlessdiary://diary?date=YYYY-MM-DD`) без спама при первом запуске.
  - **Проходная (турникет)** (`paperlessdiary://gateway`) и **низкий баланс питания** (`paperlessdiary://food`).
- **Параллельный опрос эндпоинтов** и атомарная запись `state.json`.

## Быстрый запуск на Linux VPS
```bash
bash install.sh
nano .env
.venv/bin/python relay.py --env .env --doctor
.venv/bin/python relay.py --env .env --once
.venv/bin/python relay.py --env .env --test
sudo systemctl restart paperlessdiary-bark-relay
```

## Тесты
```bash
python3 -m unittest discover -s tests -v
```
