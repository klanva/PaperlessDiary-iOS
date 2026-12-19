# PaperlessDiary-iOS -> Bark 24/7 Push Relay

Мгновенные системные пуши на iPhone за 0 ₽ без платного Apple Developer аккаунта через официальный App Store клиент **Bark** (`id1403753865`).

## Что приходит в Bark
- **Новые и исправленные оценки** с весом работы, новым средним баллом и переходом через школьный порог (`4,60` по умолчанию). Тап по пушу открывает сразу нужную оценку: `paperlessdiary://grades?period=...&mark=...`.
- **Проходная (турникет)** — вход и выход за текущий день по МСК (`paperlessdiary://gateway`).
- **Низкий баланс карты питания** — 1 раз в день при падении ниже порога (`paperlessdiary://food`).

## Запуск на Linux VPS за 1 минуту
1. Установите **Bark** из App Store (`id1403753865`), откройте и скопируйте ссылку/ключ.
2. В **PaperlessDiary** откройте **Профиль → Уведомления → Доставка через Bark**, вставьте ключ, нажмите **Проверить пуш через Bark**, затем раскройте **Сервер 24/7 (Linux)** и скопируйте `.env`.
3. На сервере:
```bash
git clone -b diary/ios-2.4-bark --depth 1 https://github.com/klanva/PaperlessDiary-iOS.git ~/paperlessdiary-bark
cd ~/paperlessdiary-bark/server/paperlessdiary-bark-relay
bash install.sh
nano .env   # вставьте скопированный .env из приложения
.venv/bin/python relay.py --test
sudo systemctl restart paperlessdiary-bark-relay
```

## Собственный bark-server (по желанию)
Если не хочется использовать публичный `https://api.day.app`:
```bash
docker compose --profile selfhost-bark up -d
```
После этого укажите адрес своего сервера в приложении Bark и в `BARK_SERVER_URL`.
