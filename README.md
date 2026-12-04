# SimpleAGHJail

## Описание

Защита AdGuard Home от многократных ошибок TLS через Fail2Ban. Анализирует журнал systemd и автоматически блокирует адреса, превысившие установленный порог.

Порог блокировки: 60 событий за 180 секунд, бан на 2 часа с увеличением до 24 часов.

Поддерживаемые системы: Debian/Ubuntu; root, systemd, AdGuard Home.

## Установка

```bash
sudo bash -c 's=$(curl -fsSL https://raw.githubusercontent.com/sngvy/SimpleAGHJail/main/SimpleAGHJail.sh) && [[ -n $s ]] && bash <(printf "%s\n" "$s")'
```

## Настройка

Дополнительные настройки при установке не запрашиваются.

## Удаление

```bash
sudo bash -c 's=$(curl -fsSL https://raw.githubusercontent.com/sngvy/SimpleAGHJail/main/SimpleAGHJail.sh) && [[ -n $s ]] && bash <(printf "%s\n" "$s") --uninstall'
```

## Файлы и службы

| Путь | Назначение |
|---|---|
| `/etc/fail2ban/filter.d/agh-tls.conf` | Фильтр ошибок TLS |
| `/etc/fail2ban/jail.d/agh-tls.local` | Параметры блокировки |
| `/var/backups/adguardhome-protection/` | Временные резервные копии для отката при ошибках |

| Служба | Назначение |
|---|---|
| `fail2ban.service` | Анализ событий и блокировка адресов |

## Диагностика

```bash
# Состояние jail и блокировки
sudo fail2ban-client status agh-tls

# Настроенные действия блокировки
sudo fail2ban-client get agh-tls actions

# Журнал Fail2Ban
sudo journalctl -u fail2ban.service
```
