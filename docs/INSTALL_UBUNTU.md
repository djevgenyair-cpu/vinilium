# Установка сервера VINILIUM на Ubuntu 22.04

Инструкция для чистой виртуальной машины с Ubuntu 22.04 (подойдёт и 24.04).
Установка занимает пару минут. Сервер ставится как служба systemd и сам
запускается после перезагрузки.

## Что понадобится

- Виртуальная машина с Ubuntu 22.04, от 1 ГБ памяти. Место на диске зависит
  от размера музыки.
- Доступ по SSH под пользователем с правами `sudo`.
- Открытый входящий порт сервера (по умолчанию 8000) в настройках облака или
  гипервизора, если они есть.

## 1. Подключитесь к машине

```bash
ssh ваш_пользователь@IP_машины
```

## 2. Скачайте сервер

Вариант А, через git:

```bash
sudo apt-get update && sudo apt-get install -y git
git clone https://github.com/djevgenyair-cpu/vinilium.git
cd vinilium/server
```

Вариант Б, без git, из последнего релиза:

```bash
curl -L -o vinilium-server.tar.gz \
  https://github.com/djevgenyair-cpu/vinilium/releases/latest/download/vinilium-server.tar.gz
tar xzf vinilium-server.tar.gz
cd vinilium-server
```

## 3. Запустите установку

```bash
sudo ./install.sh
```

Скрипт спросит:

1. **Логин администратора** — с ним вы будете входить в админку.
2. **Пароль администратора** — не короче 8 символов, вводится дважды.
   На сервере хранится только хэш пароля, а не сам пароль.
3. **Порт** — Enter оставит 8000.

В конце скрипт проверит, что сервер отвечает, и покажет адреса:

```
Готово!
  Админка:          http://10.0.0.5:8000/admin
  Адрес для плеера: http://10.0.0.5:8000
```

## 4. Проверьте

- Откройте в браузере адрес админки. Появится страница входа: введите логин
  и пароль из шага 3.
- В приложении на телефоне откройте Настройки, введите «Адрес для плеера»
  и нажмите «Сохранить и проверить».

Если машина в облаке, в адресах будет внутренний IP. Снаружи используйте
публичный IP машины и не забудьте открыть порт в правилах сети
(security group или firewall провайдера). Если на машине включён `ufw`,
скрипт сам откроет в нём порт.

## Полезные команды

| Что сделать | Команда |
|---|---|
| Статус службы | `sudo systemctl status vinilium` |
| Логи в реальном времени | `sudo journalctl -u vinilium -f` |
| Перезапустить | `sudo systemctl restart vinilium` |
| Сменить логин или пароль | `cd vinilium/server && sudo ./install.sh --reset-login` |
| Обновить сервер | `cd vinilium && git pull && cd server && sudo ./install.sh` |

При обновлении логин, пароль и все загруженные пластинки сохраняются.

## Где что лежит

| Путь | Что там |
|---|---|
| `/opt/vinilium` | код сервера и окружение Python |
| `/var/lib/vinilium` | база и загруженные файлы, это и нужно бэкапить |
| `/etc/vinilium/vinilium.env` | логин, хэш пароля, порт (доступен только root) |

Бэкап одной командой:

```bash
sudo tar czf vinilium-backup-$(date +%F).tar.gz /var/lib/vinilium
```

## Установка без вопросов

Логин, пароль и порт можно передать переменными, например для автоматизации:

```bash
sudo VINILIUM_ADMIN_USER=evgenii VINILIUM_ADMIN_PASSWORD='надёжный-пароль' VINILIUM_PORT=8000 ./install.sh
```

## HTTPS (по желанию)

Для доступа из интернета лучше поставить перед сервером nginx или Caddy
с сертификатом и добавить в `/etc/vinilium/vinilium.env` строку
`VINILIUM_SECURE_COOKIES=1`, чтобы cookie входа передавалась только по HTTPS.
Пример с Caddy при наличии домена:

```bash
sudo apt-get install -y caddy
echo 'music.example.com {
  reverse_proxy 127.0.0.1:8000
  request_body { max_size 2GB }
}' | sudo tee /etc/caddy/Caddyfile
sudo systemctl reload caddy
```
