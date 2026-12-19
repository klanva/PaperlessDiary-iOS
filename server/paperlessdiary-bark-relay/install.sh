#!/usr/bin/env bash
set -euo pipefail

DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
cd "$DIR"

echo "==> PaperlessDiary-iOS Bark Relay installer"
command -v python3 >/dev/null || { echo "python3 is required"; exit 1; }

if [[ ! -d .venv ]]; then
  python3 -m venv .venv
fi
.venv/bin/pip install --upgrade pip >/dev/null
.venv/bin/pip install -r requirements.txt

if [[ ! -f .env ]]; then
  cp .env.example .env
  chmod 600 .env
  echo ""
  echo "Создан файл $DIR/.env"
  echo "Вставьте в него готовый конфиг из PaperlessDiary (Профиль -> Уведомления -> Сервер 24/7),"
  echo "затем проверьте отправку командой:"
  echo "  $DIR/.venv/bin/python $DIR/relay.py --test"
fi

SERVICE_NAME="paperlessdiary-bark-relay.service"
SERVICE_PATH="/etc/systemd/system/${SERVICE_NAME}"

if command -v systemctl >/dev/null && [[ -d /run/systemd/system ]]; then
  RUN_USER="${SUDO_USER:-$USER}"
  UNIT_CONTENT="[Unit]
Description=PaperlessDiary-iOS 24/7 Bark Push Relay
After=network-online.target
Wants=network-online.target

[Service]
Type=simple
User=${RUN_USER}
WorkingDirectory=${DIR}
ExecStart=${DIR}/.venv/bin/python ${DIR}/relay.py --env ${DIR}/.env
Restart=always
RestartSec=15

[Install]
WantedBy=multi-user.target
"
  if [[ "$EUID" -eq 0 ]]; then
    printf "%s" "$UNIT_CONTENT" > "$SERVICE_PATH"
    systemctl daemon-reload
    systemctl enable --now "$SERVICE_NAME"
    echo "Сервис ${SERVICE_NAME} запущен. Логи: journalctl -u ${SERVICE_NAME} -f"
  elif command -v sudo >/dev/null; then
    printf "%s" "$UNIT_CONTENT" | sudo tee "$SERVICE_PATH" >/dev/null
    sudo systemctl daemon-reload
    sudo systemctl enable --now "$SERVICE_NAME"
    echo "Сервис ${SERVICE_NAME} запущен. Логи: sudo journalctl -u ${SERVICE_NAME} -f"
  else
    echo "Запустите вручную или через screen/tmux: ${DIR}/.venv/bin/python ${DIR}/relay.py"
  fi
fi
