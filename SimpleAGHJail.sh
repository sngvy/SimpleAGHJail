#!/bin/bash
# Главное меню: только при интерактивном запуске без аргументов.
if [[ $# == 0 && -t 0 ]]; then
    if [[ -t 1 && ${TERM:-dumb} != dumb && -z ${NO_COLOR+x} ]]; then
        printf '\033[1;36m%s\n%s\033[0m\n%s\n\033[1;36m%s\033[0m\n\n' '━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━' 'SimpleAGHJail' 'Защита AdGuard Home через Fail2Ban' '━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━'
    else
        printf '%s\n' '━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━' 'SimpleAGHJail' 'Защита AdGuard Home через Fail2Ban' '━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━' ''
    fi
    printf '%s\n' '  1. Установить / обновить' '  2. Удалить' '  0. Выход'
    read -r -p 'Выберите действие [0–2]: ' _ui_action || exit 1
    case "$_ui_action" in 1) ;; 2) set -- --uninstall ;; 0) exit 0 ;; *) printf '[ERROR] Неверный выбор.\n' >&2; exit 2 ;; esac
    unset _ui_action
fi
# Настройка защиты AdGuard Home через штатный Fail2Ban.
set -u
set -o pipefail
export LC_ALL=C PATH=/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin
umask 077
BOLD='\033[1m'; B_CYAN='\033[1;36m'; B_GREEN='\033[1;32m'; B_YELLOW='\033[1;33m'; B_RED='\033[1;31m'; NC='\033[0m'
if [[ ! -t 1 || ${TERM:-dumb} == dumb || -n ${NO_COLOR+x} ]]; then
    BOLD=''; B_CYAN=''; B_GREEN=''; B_YELLOW=''; B_RED=''; NC=''
fi
info(){ printf '%b\n' "${B_CYAN}[INFO]${NC} $*"; }
ok(){ printf '%b\n' "${B_GREEN}[OK]${NC} $*"; }
warn(){ printf '%b\n' "${B_YELLOW}[WARN]${NC} $*" >&2; }
die(){ printf '%b\n' "${B_RED}[ERROR]${NC} $*" >&2; exit 1; }
FILTER=/etc/fail2ban/filter.d/agh-tls.conf
JAIL=/etc/fail2ban/jail.d/agh-tls.local
BACKUP_ROOT=/var/backups/adguardhome-protection
UNIT=AdGuardHome.service
WORK=''; BACKUP=''; CHANGED=0; APPLIED=0; WAS_ACTIVE=0; HAD_JAIL=0

trusted_dir(){
    local mode owner
    [[ -d $1 && ! -L $1 ]] || return 1
    owner=$(stat -c %u -- "$1") && mode=$(stat -c %a -- "$1") || return 1
    [[ $owner == 0 ]] && (( (8#$mode & 0022) == 0 ))
}
safe_file(){
    local owner mode links
    [[ ! -L $1 ]] || return 1
    [[ -e $1 ]] || return 0
    [[ -f $1 ]] || return 1
    owner=$(stat -c %u -- "$1") && mode=$(stat -c %a -- "$1") && links=$(stat -c %h -- "$1") || return 1
    [[ $owner == 0 && $links == 1 ]] && (( (8#$mode & 0022) == 0 ))
}
# Замена файла внутри целевого каталога, без записи через символическую ссылку.
atomic_install(){
    local src=$1 dst=$2 tmp
    trusted_dir "${dst%/*}" && safe_file "$dst" || return 1
    tmp=$(mktemp "${dst}.XXXXXXXX") || return 1
    if ! cp -p -- "$src" "$tmp" || ! mv -fT -- "$tmp" "$dst"; then
        rm -f -- "$tmp"; return 1
    fi
}
restore_file(){
    local dst=$1 src=$2
    trusted_dir "${dst%/*}" && safe_file "$dst" || return 1
    if [[ -f $src ]]; then atomic_install "$src" "$dst"; else rm -f -- "$dst"; fi
}
cleanup(){
    local rc=$? rollback=0
    trap - EXIT INT TERM
    if ((rc!=0 && CHANGED)); then
        warn 'Восстанавливаю предыдущую конфигурацию agh-tls.'
        restore_file "$FILTER" "$BACKUP/filter.conf" || rollback=1
        restore_file "$JAIL" "$BACKUP/jail.local" || rollback=1
        if ((APPLIED && rollback==0)); then
            if ((WAS_ACTIVE)); then
                if ((HAD_JAIL)); then
                    fail2ban-client reload || rollback=1
                else
                    # Общая перечитка удалит только новый jail, если его не было прежде.
                    fail2ban-client reload || rollback=1
                fi
            else
                systemctl stop fail2ban.service || rollback=1
            fi
        fi
        ((rollback==0)) || warn 'Автоматический откат не завершён; проверьте Fail2Ban вручную.'
    fi
    if ((rc!=0)) && [[ -n $BACKUP ]]; then warn "Резервные копии: $BACKUP"; fi
    [[ -z $WORK ]] || rm -rf -- "$WORK"
    exit "$rc"
}

[[ $EUID == 0 ]] || die 'Запустите от имени root.'
[[ $# == 0 || ( $# == 1 && $1 == --uninstall ) ]] || die 'Использование: SimpleAGHJail.sh [--uninstall]'
for cmd in systemctl journalctl flock mktemp stat grep awk cmp cp mv install; do
    command -v "$cmd" >/dev/null || die "Не найдена команда $cmd."
done
[[ -d /run/systemd/system ]] || die 'Требуется работающий systemd.'
exec 9>/run/lock/adguardhome-protection.lock || die 'Не удалось открыть блокировку.'
flock -n 9 || die 'Другой экземпляр установщика уже работает.'

WORK=$(mktemp -d) || die 'Не удалось создать временный каталог.'
trap cleanup EXIT; trap 'exit 130' INT; trap 'exit 143' TERM
# Экран установки.
if [[ -t 1 && ${TERM:-dumb} != dumb && -z ${NO_COLOR+x} ]]; then
    printf '\033[1;36m%s\n%s\033[0m\n%s\n\033[1;36m%s\033[0m\n\n' '━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━' 'SimpleAGHJail' 'Защита AdGuard Home через Fail2Ban' '━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━'
else
    printf '%s\n' '━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━' 'SimpleAGHJail' 'Защита AdGuard Home через Fail2Ban' '━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━' ''
fi

# Учитываем реальное имя службы, включая установку с именем в нижнем регистре.
no_mount_tree(){ local p=$1; [[ -r /proc/self/mountinfo ]] && awk -v p="$p" '$5==p || index($5,p "/")==1 {found=1} END{exit found?1:0}' /proc/self/mountinfo; }
if [[ ${1:-} == --uninstall ]]; then
    if [[ -e $BACKUP_ROOT || -L $BACKUP_ROOT ]]; then trusted_dir "$BACKUP_ROOT" && no_mount_tree "$BACKUP_ROOT" || die 'Небезопасный каталог копий.'; fi
    if [[ ! -e $FILTER && ! -L $FILTER && ! -e $JAIL && ! -L $JAIL ]]; then
        if [[ ! -e $BACKUP_ROOT ]]; then ok 'SimpleAGHJail не установлен.'; exit 0; fi
        read -r -p 'Удалить оставшиеся резервные копии SimpleAGHJail [y/N]: ' answer || die 'Ввод прерван.'
        [[ $answer == y || $answer == Y ]] || exit 0
        rm -rf --one-file-system -- "$BACKUP_ROOT" || die 'Не удалось удалить копии.'
        ok 'Остаточные копии удалены.'; exit 0
    fi
    for d in /etc/fail2ban "${FILTER%/*}" "${JAIL%/*}"; do trusted_dir "$d" || die "Небезопасный каталог $d."; done
    safe_file "$FILTER" && safe_file "$JAIL" || die 'Небезопасные файлы.'
    source_file=$JAIL; [[ -f $source_file ]] || source_file=$FILTER
    UNIT=$(awk -F= '/^journalmatch = _SYSTEMD_UNIT=/{print $3}' "$source_file") || die 'Не удалось прочитать источник журнала.'
    [[ $UNIT == AdGuardHome.service || $UNIT == adguardhome.service ]] || die 'Не подтверждён источник журнала.'
else
if [[ $(systemctl show -p LoadState --value "$UNIT" 2>/dev/null) != loaded ]]; then
    UNIT=adguardhome.service
    [[ $(systemctl show -p LoadState --value "$UNIT" 2>/dev/null) == loaded ]] || die 'Служба AdGuard Home не найдена.'
fi
UNIT=$(systemctl show -p Id --value "$UNIT") || die 'Не удалось определить имя службы.'
[[ $UNIT =~ ^[A-Za-z0-9_.@:-]+\.service$ ]] || die 'Некорректное имя службы AdGuard Home.'
systemctl is-active --quiet "$UNIT" || warn "$UNIT сейчас не запущена."
fi

# Используем уже установленный Fail2Ban и не меняем его firewall-action.
packages=()
if ! command -v fail2ban-client >/dev/null || ! command -v fail2ban-regex >/dev/null; then
    packages+=(fail2ban)
fi
if ! /usr/bin/python3 -c 'from systemd import journal' >/dev/null 2>&1; then
    packages+=(python3-systemd)
fi
if ((${#packages[@]})) && [[ ${1:-} != --uninstall ]]; then
    info 'Установка недостающих компонентов...'
    DEBIAN_FRONTEND=noninteractive apt-get update -qq && \
        DEBIAN_FRONTEND=noninteractive apt-get install -y -- "${packages[@]}" || die 'Не удалось установить зависимости.'
fi
command -v fail2ban-client >/dev/null || die 'Fail2Ban не найден.'
[[ ${1:-} == --uninstall ]] || command -v fail2ban-regex >/dev/null || die 'Fail2Ban regex не найден.'
for d in /etc/fail2ban "${FILTER%/*}" "${JAIL%/*}"; do trusted_dir "$d" || die "Небезопасный каталог $d."; done
safe_file "$FILTER" && safe_file "$JAIL" || die 'Небезопасный целевой файл конфигурации.'

# Не добавляем datepattern в боевой фильтр: backend systemd передаёт время события сам.
# Допускаем старый и новый текстовый формат AGH, а также префикс системного журнала.
cat > "$WORK/filter.conf" <<EOF
[Definition]
failregex = ^\s*(?:[^\s]+\s+(?i:AdGuardHome)(?:\[\d+\])?:\s*)?(?:\d{4}/\d{2}/\d{2}\s+\d{2}:\d{2}:\d{2}(?:\.\d+)?\s+)?(?:\d+#\d+\s+)?(?:\[(?:debug|info|warn|warning|error|fatal)\]\s+)?(?:web:\s+(?:https?:\s+)?)?http: TLS handshake error from <ADDR>:\d+:\s*.*$
ignoreregex =
journalmatch = _SYSTEMD_UNIT=$UNIT
EOF
cat > "$WORK/jail.local" <<EOF
[agh-tls]
enabled = true
port = 443,853,53,3000,4000
protocol = tcp
filter = agh-tls
backend = systemd
journalmatch = _SYSTEMD_UNIT=$UNIT
findtime = 180
maxretry = 60
bantime = 2h
bantime.increment = true
bantime.factor = 4
bantime.maxtime = 24h
usedns = no
EOF
chmod 644 "$WORK/filter.conf" "$WORK/jail.local" || die 'Не удалось установить права файлов.'

if [[ ${1:-} == --uninstall ]]; then
    { [[ ! -f $FILTER ]] || cmp -s "$WORK/filter.conf" "$FILTER"; } && { [[ ! -f $JAIL ]] || cmp -s "$WORK/jail.local" "$JAIL"; } || die 'Файлы отличаются от штатных. Не удаляю пользовательские изменения.'
    info 'Удаляются только фильтр и jail agh-tls. Общий Fail2Ban и AdGuard Home сохраняются; собственные копии удаляются.'
    read -r -p 'Подтвердите удаление [y/N]: ' answer || die 'Ввод прерван.'
    [[ $answer == y || $answer == Y ]] || { info 'Удаление отменено.'; exit 0; }
    if [[ ! -e $BACKUP_ROOT && ! -L $BACKUP_ROOT ]]; then mkdir -m 700 -- "$BACKUP_ROOT" || die 'Не удалось создать каталог копий.'; fi
    trusted_dir "$BACKUP_ROOT" && no_mount_tree "$BACKUP_ROOT" || die 'Небезопасный каталог копий.'
    BACKUP=$(mktemp -d "$BACKUP_ROOT/uninstall.XXXXXXXX") || die 'Не удалось создать копию.'
    [[ ! -f $FILTER ]] || cp -a -- "$FILTER" "$BACKUP/filter.conf" || die 'Не удалось сохранить фильтр.'
    [[ ! -f $JAIL ]] || cp -a -- "$JAIL" "$BACKUP/jail.local" || die 'Не удалось сохранить jail.'
    if systemctl is-active --quiet fail2ban.service; then
        WAS_ACTIVE=1; fail2ban-client ping >/dev/null || die 'Fail2Ban не отвечает.'
        if fail2ban-client status agh-tls >/dev/null 2>&1; then HAD_JAIL=1; fi
    fi
    CHANGED=1
    rm -f -- "$JAIL" "$FILTER" || die 'Не удалось удалить конфигурацию.'
    fail2ban-client -t || die 'Конфигурация Fail2Ban не прошла проверку.'
    if ((WAS_ACTIVE)); then
        APPLIED=1
        fail2ban-client reload || die 'Не удалось перечитать Fail2Ban.'
        fail2ban-client ping >/dev/null || die 'Fail2Ban не отвечает.'
        if fail2ban-client status agh-tls >/dev/null 2>&1; then die 'Jail остался активным: возможно, существует другая конфигурация.'; fi
    fi
    CHANGED=0
    trusted_dir "$BACKUP_ROOT" && ! mountpoint -q "$BACKUP_ROOT" && rm -rf --one-file-system -- "$BACKUP_ROOT" || die 'Не удалось удалить собственные резервные копии.'
    ok 'SimpleAGHJail удалён.'
    exit 0
fi
# Синтетическая проверка IPv4, IPv6 и посторонних строк. Время строго в начале.
now=$(date +%s) || die 'Не удалось определить время.'
cat > "$WORK/sample" <<EOF
$now host AdGuardHome[123]: 2026/01/01 00:00:00 [error] http: TLS handshake error from 192.0.2.1:12345: EOF server=https
$now host AdGuardHome[123]: 2026/01/01 00:00:00.123456 123#4 [debug] web: https: http: TLS handshake error from [2001:db8::1]:12345: tls: bad certificate
$now http: TLS handshake error from 198.51.100.1:12345: tls: first record does not look like a TLS handshake
$now host AdGuardHome[123]: ready
$now host AdGuardHome[123]: [info] request: http: TLS handshake error from 203.0.113.1:12345: EOF
$now host AdGuardHome[123]: [error] http: TLS handshake error from example.org:12345: EOF
EOF
if ! fail2ban-regex --usedns=no --datepattern='{^LN-BEG}EPOCH' "$WORK/sample" "$WORK/filter.conf" > "$WORK/test.out" 2>&1; then
    cat "$WORK/test.out" >&2; die 'Проверка фильтра не пройдена.'
fi
if ! grep -Eq 'Lines: *6 lines, *0 ignored, *3 matched, *3 missed' "$WORK/test.out"; then
    cat "$WORK/test.out" >&2; die 'Неожиданный результат проверки фильтра.'
fi
ok 'Проверка фильтра IPv4/IPv6 пройдена.'

# Реальный журнал проверяется только ограниченной выборкой. Отсутствие ошибок нормально.
if journalctl -q "_SYSTEMD_UNIT=$UNIT" -n 1000 -o short-unix --no-pager > "$WORK/journal"; then
    if [[ -s $WORK/journal ]]; then
        if fail2ban-regex --usedns=no --datepattern='{^LN-BEG}EPOCH' "$WORK/journal" "$WORK/filter.conf" > "$WORK/journal.out" 2>&1; then
            grep -E '^Lines:' "$WORK/journal.out" || :
            if ! grep -Eq 'Lines:.*[ ,][1-9][0-9]* matched' "$WORK/journal.out"; then warn 'В последних 1000 событиях нет подтверждённых TLS-ошибок. Продолжаю.'; fi
        else warn 'Диагностика реального журнала не выполнена; проверьте формат сообщений.'; fi
    else warn 'Журнал AdGuard Home пуст. Проверьте источник логирования.'; fi
else warn 'Не удалось прочитать журнал AdGuard Home.'; fi

if [[ ! -e $BACKUP_ROOT ]]; then mkdir -m 700 -- "$BACKUP_ROOT" || die 'Не удалось создать каталог копий.'; fi
trusted_dir "$BACKUP_ROOT" && chmod 700 -- "$BACKUP_ROOT" || die 'Небезопасный каталог копий.'
BACKUP=$(mktemp -d "$BACKUP_ROOT/install.XXXXXXXX") || die 'Не удалось создать резервную копию.'
if [[ -f $FILTER ]]; then cp -a -- "$FILTER" "$BACKUP/filter.conf" || die 'Ошибка копирования фильтра.'; fi
if [[ -f $JAIL ]]; then cp -a -- "$JAIL" "$BACKUP/jail.local" || die 'Ошибка копирования jail.'; fi
if systemctl is-active --quiet fail2ban.service; then
    WAS_ACTIVE=1
    fail2ban-client ping >/dev/null || die 'Работающий Fail2Ban не отвечает.'
    if fail2ban-client status agh-tls >/dev/null 2>&1; then HAD_JAIL=1; fi
fi
if ! cmp -s "$WORK/filter.conf" "$FILTER" || ! cmp -s "$WORK/jail.local" "$JAIL"; then
    CHANGED=1
    atomic_install "$WORK/filter.conf" "$FILTER" && atomic_install "$WORK/jail.local" "$JAIL" || die 'Не удалось установить конфигурацию.'
fi
fail2ban-client -t || die 'Конфигурация Fail2Ban не прошла проверку.'
info 'Применение настроек agh-tls...'
APPLIED=1
if ((WAS_ACTIVE)); then
    if ((HAD_JAIL)); then
        if ((CHANGED)); then fail2ban-client reload --restart agh-tls || die 'Не удалось перезапустить jail.'
        else fail2ban-client reload agh-tls || die 'Не удалось перечитать jail.'; fi
    else fail2ban-client reload || die 'Не удалось подключить новый jail.'; fi
else systemctl start fail2ban.service || die 'Не удалось запустить Fail2Ban.'; fi

# Проверяем реально работающий jail, а не только активность процесса.
status=''
for ((i=0;i<15;i++)); do
    if status=$(fail2ban-client status agh-tls 2>/dev/null) && grep -Fq "_SYSTEMD_UNIT=$UNIT" <<< "$status"; then break; fi
    sleep 1
done
systemctl is-active --quiet fail2ban.service && grep -Fq "_SYSTEMD_UNIT=$UNIT" <<< "$status" || die 'Jail не запущен или использует другой источник журнала.'
for pair in 'findtime 180' 'maxretry 60' 'bantime 7200'; do
    read -r setting expected <<< "$pair"
    actual=$(fail2ban-client get agh-tls "$setting") || die "Не удалось проверить $setting."
    [[ $actual == "$expected" ]] || die "Параметр $setting переопределён: $actual (ожидалось $expected)."
done
actions=$(fail2ban-client get agh-tls actions) || die 'Не удалось проверить action.'
[[ -n $actions ]] || die 'Jail не имеет action.'
if grep -qi 'allports' <<< "$actions"; then warn 'Действующий action allports может блокировать все порты, несмотря на параметр port.'; fi
systemctl enable fail2ban.service || die 'Не удалось включить автозапуск Fail2Ban.'
systemctl is-enabled --quiet fail2ban.service || die 'Автозапуск Fail2Ban не подтверждён.'
CHANGED=0
ok 'Защита AdGuard Home успешно настроена!'
printf '%s\n' "$status" "$actions"
info "Источник: journalctl _SYSTEMD_UNIT=$UNIT"
rm -rf --one-file-system -- "$BACKUP" || die 'Не удалось удалить временную копию.'
info 'Проверка: fail2ban-client status agh-tls'
