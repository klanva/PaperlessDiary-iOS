#!/usr/bin/env bash
set -euo pipefail

DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
cd "$DIR"

echo "==> PaperlessDiary-iOS Sync Hub v3 + Bark Relay installer"
command -v python3 >/dev/null || { echo "python3 is required"; exit 1; }

PYTHON_BIN="python3"
if [[ ! -d .venv ]]; then
  if python3 -m venv .venv 2>/dev/null; then
    .venv/bin/pip install --upgrade pip >/dev/null
    .venv/bin/pip install -r requirements.txt
    PYTHON_BIN="${DIR}/.venv/bin/python"
  elif python3 -c "import aiohttp" 2>/dev/null; then
    PYTHON_BIN="$(command -v python3)"
    echo "Используется системный ${PYTHON_BIN} (aiohttp уже установлен)."
  else
    python3 -m pip install --target "${DIR}/vendor" -r requirements.txt
    PYTHON_BIN="$(command -v python3)"
    echo "Зависимости установлены в ${DIR}/vendor."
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
  echo "Заполните BARK_DEVICE_KEY, SYNC_API_TOKEN и авторизацию dnevnik2, затем проверьте:"
  echo "  PYTHONPATH=${DIR}/vendor ${PYTHON_BIN} ${DIR}/relay.py --env ${DIR}/.env --doctor"
fi
