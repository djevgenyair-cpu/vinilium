#!/usr/bin/env bash
# Installs or updates the VINILIUM server on Ubuntu 22.04 / 24.04 as a systemd service.
#
#   sudo ./install.sh                 install, or update the code keeping the login
#   sudo ./install.sh --reset-login   also set a new admin login and password
#
# Non-interactive: VINILIUM_ADMIN_USER=... VINILIUM_ADMIN_PASSWORD=... VINILIUM_PORT=8000 sudo -E ./install.sh
set -euo pipefail

APP_DIR=/opt/vinilium
DATA_DIR=/var/lib/vinilium
CONF_DIR=/etc/vinilium
ENV_FILE=$CONF_DIR/vinilium.env
SERVICE=vinilium
SRC_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

RESET_LOGIN=0
[[ "${1:-}" == "--reset-login" ]] && RESET_LOGIN=1

say() { printf '\n\033[1;33m==> %s\033[0m\n' "$*"; }
die() { printf '\033[1;31mОшибка: %s\033[0m\n' "$*" >&2; exit 1; }

[[ $EUID -eq 0 ]] || die "запустите через sudo: sudo ./install.sh"
[[ -f "$SRC_DIR/app/main.py" ]] || die "запускайте скрипт из папки server репозитория VINILIUM"

say "Устанавливаю системные пакеты"
export DEBIAN_FRONTEND=noninteractive
apt-get update -qq
apt-get install -y -qq python3 python3-venv python3-pip >/dev/null

say "Создаю пользователя и папки"
id -u vinilium >/dev/null 2>&1 || useradd --system --home "$DATA_DIR" --shell /usr/sbin/nologin vinilium
mkdir -p "$APP_DIR" "$DATA_DIR" "$CONF_DIR"
chown vinilium:vinilium "$DATA_DIR"
chmod 750 "$DATA_DIR"

say "Копирую сервер в $APP_DIR"
rm -rf "$APP_DIR/app"
cp -r "$SRC_DIR/app" "$APP_DIR/app"
cp "$SRC_DIR/requirements.txt" "$APP_DIR/"
find "$APP_DIR/app" -name __pycache__ -prune -exec rm -rf {} +

say "Ставлю зависимости Python"
[[ -x "$APP_DIR/venv/bin/python" ]] || python3 -m venv "$APP_DIR/venv"
"$APP_DIR/venv/bin/pip" install -q --upgrade pip
"$APP_DIR/venv/bin/pip" install -q -r "$APP_DIR/requirements.txt"

if [[ ! -f "$ENV_FILE" || $RESET_LOGIN -eq 1 ]]; then
  say "Настройка входа в админку"
  ADMIN_USER="${VINILIUM_ADMIN_USER:-}"
  ADMIN_PASS="${VINILIUM_ADMIN_PASSWORD:-}"
  PORT="${VINILIUM_PORT:-}"
  if [[ -f "$ENV_FILE" ]]; then
    PORT="${PORT:-$(sed -n 's/^VINILIUM_PORT=//p' "$ENV_FILE")}"
  fi
  while [[ -z "$ADMIN_USER" ]]; do
    read -rp "Логин администратора: " ADMIN_USER
  done
  while [[ -z "$ADMIN_PASS" ]]; do
    read -rsp "Пароль администратора (не меньше 8 символов): " p1; echo
    read -rsp "Повторите пароль: " p2; echo
    if [[ "$p1" != "$p2" ]]; then echo "Пароли не совпадают."; continue; fi
    if [[ ${#p1} -lt 8 ]]; then echo "Слишком короткий пароль."; continue; fi
    ADMIN_PASS="$p1"
  done
  if [[ -z "$PORT" ]]; then
    read -rp "Порт сервера [8000]: " PORT
    PORT="${PORT:-8000}"
  fi
  [[ "$PORT" =~ ^[0-9]+$ ]] || die "порт должен быть числом"

  HASH="$(printf '%s\n' "$ADMIN_PASS" | (cd "$APP_DIR" && "$APP_DIR/venv/bin/python" -m app.auth))"
  SECRET="$(head -c 32 /dev/urandom | od -An -tx1 | tr -d ' \n')"
  umask 077
  cat >"$ENV_FILE" <<EOF
# VINILIUM server settings. Change the login with: sudo ./install.sh --reset-login
VINILIUM_ADMIN_USER=$ADMIN_USER
VINILIUM_ADMIN_PASSWORD_HASH=$HASH
VINILIUM_SECRET_KEY=$SECRET
VINILIUM_DATA_DIR=$DATA_DIR
VINILIUM_PORT=$PORT
EOF
  chmod 600 "$ENV_FILE"
  umask 022
else
  say "Логин и пароль оставляю прежними (сменить: sudo ./install.sh --reset-login)"
fi
PORT="$(sed -n 's/^VINILIUM_PORT=//p' "$ENV_FILE")"

say "Настраиваю службу systemd"
cat >/etc/systemd/system/$SERVICE.service <<EOF
[Unit]
Description=VINILIUM album server
After=network-online.target
Wants=network-online.target

[Service]
User=vinilium
Group=vinilium
WorkingDirectory=$APP_DIR
EnvironmentFile=$ENV_FILE
ExecStart=$APP_DIR/venv/bin/uvicorn app.main:app --host 0.0.0.0 --port \${VINILIUM_PORT} --proxy-headers
Restart=on-failure
RestartSec=3
NoNewPrivileges=true
ProtectSystem=strict
ProtectHome=true
ReadWritePaths=$DATA_DIR
PrivateTmp=true

[Install]
WantedBy=multi-user.target
EOF
systemctl daemon-reload
systemctl enable --now $SERVICE >/dev/null 2>&1 || true
systemctl restart $SERVICE

if command -v ufw >/dev/null && ufw status 2>/dev/null | grep -q "Status: active"; then
  say "Открываю порт $PORT в ufw"
  ufw allow "$PORT/tcp" >/dev/null
fi

say "Проверяю, что сервер отвечает"
ok=0
for _ in $(seq 1 20); do
  if python3 -c "import urllib.request,sys; sys.exit(0 if urllib.request.urlopen('http://127.0.0.1:$PORT/api/health', timeout=2).status == 200 else 1)" 2>/dev/null; then
    ok=1; break
  fi
  sleep 1
done
[[ $ok -eq 1 ]] || die "сервер не запустился, смотрите: journalctl -u $SERVICE -n 50"

IP="$(hostname -I | awk '{print $1}')"
printf '\n\033[1;32mГотово!\033[0m\n'
echo "  Админка:          http://$IP:$PORT/admin"
echo "  Адрес для плеера: http://$IP:$PORT"
echo "  Файлы и база:     $DATA_DIR"
echo "  Логи:             journalctl -u $SERVICE -f"
