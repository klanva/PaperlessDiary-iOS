#!/usr/bin/env bash
set -euo pipefail

DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
cd "$DIR"

echo "==> PaperlessDiary-iOS Bark Relay v2 installer"
command -v python3 >/dev/null || { echo "python3 is required"; exit 1; }

PYTHON_BIN="python3"
if [[ ! -d .venv ]]; then
  if python3 -m venv .venv 2>/dev/null; then
    .venv/bin/pip install --upgrade pip >/dev/null
    .venv/bin/pip install -r requirements.txt
    PYTHON_BIN="${DIR}/.venv/bin/python"
  elif python3 -c "import requests" 2>/dev/null; then
    PYTHON_BIN="$(command -v python3)"
    echo "Используется системный ${PYTHON_BIN} (requests уже установлен)."
  else
    echo "Не удалось создать .venv и системный python3-requests не найден."
    exit 1
  fi
else
  PYTHON_BIN="${DIR}/.venv/bin/python"
  .venv/bin/pip install -r requirements.txt
fi

if [[ ! -f .env ]]; then
  cp .env.example .env
  chmod 600 .env
  echo ""
  echo "Создан файл $DIR/.env"
  echo "Заполните BARK_DEVICE_KEY и авторизацию dnevnik2, затем проверьте:"
  echo "  $DIR/.venv/bin/python $DIR/relay.py --env $DIR/.env --doctor"
  echo "  $DIR/.venv/bin/python $DIR/relay.py --env $DIR/.env --test"
fi

SERVICE_NAME="paperlessdiary-bark-relay.service"
SERVICE_PATH="/etc/systemd/system/${SERVICE_NAME}"

if command -v systemctl >/dev/null && [[ -d /run/systemd/system ]]; then
  RUN_USER="${SUDO_USER:-$USER}"
  UNIT_CONTENT="[Unit]
Description=PaperlessDiary-iOS 24/7 Bark Push Relay v2
After=network-online.target
Wants=network-online.target

[Service]
Type=simple
User=${RUN_USER}
WorkingDirectory=${DIR}
ExecStart=${PYTHON_BIN} -u ${DIR}/relay.py --env ${DIR}/.env
Restart=on-failure
RestartSec=10
TimeoutStopSec=5
MemoryMax=192M
NoNewPrivileges=true
PrivateTmp=true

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
    echo "Запустите вручную: ${DIR}/.venv/bin/python ${DIR}/relay.py --env ${DIR}/.env"
  fi
fi
