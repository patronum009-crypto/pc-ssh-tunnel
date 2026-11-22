#!/usr/bin/env bash
# ==========================================================================
#  Обратный SSH-туннель: сервер 127.0.0.1:2222  ->  sshd внутри WSL :2222
#
#  Туннель живёт, пока открыто окно. Закрыли окно -> ssh убит -> проброс снят.
#  Переподключение автоматическое, пока окно открыто.
# ==========================================================================
set -u

SCRIPT_DIR=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd) || exit 1
SSH_HOST_FILE="$SCRIPT_DIR/ssh-host.local"
if (( $# > 1 )); then
    echo "Использование: $0 [адрес_сервера]" >&2
    exit 2
fi
if (( $# == 1 )); then
    SSH_HOST=$1
else
    if [[ ! -r "$SSH_HOST_FILE" ]] || ! SSH_HOST=$(<"$SSH_HOST_FILE"); then
        echo "Укажите адрес сервера в $SSH_HOST_FILE или передайте его первым аргументом." >&2
        exit 2
    fi
    SSH_HOST=${SSH_HOST%$'\r'}
fi
if [[ ! "$SSH_HOST" =~ ^[A-Za-z0-9][A-Za-z0-9.-]*$ ]]; then
    echo "Укажите один IPv4-адрес или DNS-имя сервера без схемы и порта." >&2
    exit 2
fi
SSH_PORT="22"
SSH_USER="root"
SSH_KEY="$HOME/.ssh/id_ed25519_server"

REMOTE_BIND="127.0.0.1"   # на сервере слушаем только loopback
REMOTE_PORT="2222"        # порт на сервере
LOCAL_HOST="127.0.0.1"    # внутри WSL
LOCAL_PORT="2222"         # порт sshd в WSL
RETRY_DELAY="5"

export LANG="${LANG:-C.UTF-8}"

# USER_CONFIGURED_EXTRA_FORWARDS
# Additional tunnels run independently; their failure never blocks SSH access.
python3 "$SCRIPT_DIR/reverse-extra-forwards.py" "$SSH_HOST" &
EXTRA_FORWARD_PID=$!

c_cyan=$'\e[36m'; c_green=$'\e[32m'; c_yellow=$'\e[33m'; c_red=$'\e[31m'; c_grey=$'\e[90m'; c_off=$'\e[0m'

ts() { date +%H:%M:%S; }

if [[ ! -f "$SSH_KEY" ]]; then
    echo "${c_red}[ОШИБКА]${c_off} Ключ не найден: $SSH_KEY" >&2
    echo "         Ожидаемый ключ: /home/user/.ssh/id_ed25519_server" >&2
    read -r -p "Нажмите Enter для выхода..."
    exit 1
fi

# sshd внутри WSL должен слушать локальный порт
if ! ss -tln 2>/dev/null | grep -q ":${LOCAL_PORT} "; then
    echo "${c_yellow}[ВНИМАНИЕ]${c_off} sshd в WSL не слушает 127.0.0.1:${LOCAL_PORT}."
    echo "            Туннель поднимется, но зайти на ПК не получится."
    echo "            Включить: sudo bash ~/wsl-sshd-setup.sh"
    echo
fi

echo "${c_grey}==================================================================${c_off}"
echo "  Обратный SSH-туннель (WSL)"
echo "  Сервер :  ${SSH_USER}@${SSH_HOST}:${SSH_PORT}"
echo "  Проброс:  ${SSH_HOST}:${REMOTE_BIND}:${REMOTE_PORT}  -->  ${LOCAL_HOST}:${LOCAL_PORT} (sshd WSL)"
echo
printf "  %sОкно открыто = туннель работает.%s\n" "$c_green" "$c_off"
printf "  %sЗакрыли окно = туннель закрыт.%s\n" "$c_green" "$c_off"
echo "${c_grey}==================================================================${c_off}"
echo

# Правило «новое окно закрывает предшествущее» без пинг-понга:
#  убиваем только того, кто держал порт ДО старта этого окна (с допуском
#  GRACE сек — это наши же свежие сессии при реконнекте). Сессия НОВЕЕ нас —
#  это более новое окно-приемник, его не трогаем (иначе два окна будут
#  убивать друг друга бесконечно).
GRACE=15
OUR_START=$(date +%s)

NEWER_HINT=0   # подсказка про второе окно печатается только один раз

cleanup_stale_forward() {
    local cutoff=$((OUR_START + GRACE))
    local cmd out2
    cmd='for pid in $(ss -tlnp | grep ":'"$REMOTE_PORT"' " | grep -oP "pid=\K[0-9]+" | sort -u); do
 st=$(date -d "$(ps -o lstart= -p "$pid" 2>/dev/null)" +%s 2>/dev/null)
 if [ -n "$st" ] && [ "$st" -lt "'"$cutoff"'" ]; then
   ppid=$(ps -o ppid= -p "$pid" 2>/dev/null | tr -d " ")
   echo "kill pid=$pid (сессия старше этого окна — преемник или зомби)"
   kill "$pid" 2>/dev/null
   [ -n "$ppid" ] && kill "$ppid" 2>/dev/null
 else
   echo "NEWER pid=$pid"
 fi
done'
    if ! out2=$(ssh -i "$SSH_KEY" -p "$SSH_PORT" \
                  -o BatchMode=yes -o IdentitiesOnly=yes \
                  -o ConnectTimeout=10 \
                  "${SSH_USER}@${SSH_HOST}" "$cmd" 2>&1); then
        printf '%s\n' "$out2"
        echo "  ${c_red}Не удалось проверить/убрать держателя порта.${c_off}"
        return 1
    fi
    if [[ "$out2" == *"NEWER pid="* ]]; then
        if (( ! NEWER_HINT )); then
            NEWER_HINT=1
            printf "%s[%s]%s " "$c_yellow" "$(ts)" "$c_off"
            echo "Порт занят сессией НОВЕЕ этого окна — открыто второе окно туннеля."
            echo "  ${c_grey}Это окно уступает и ждёт, пока новое окно не закроют.${c_off}"
        fi
        return 1
    fi
    if [[ -n "$out2" ]]; then
        printf '%s\n' "$out2"
        echo "  ${c_grey}Держатель порта убран, пробую подключиться.${c_off}"
    else
        echo "  ${c_grey}Порт свободен, пробую подключиться.${c_off}"
    fi
    return 0
}

# При запуске: сразу закрываем проброс предшествующего окна (если есть),
# чтобы это окно подключилось с первой же попытки.
cleanup_stale_forward || true
echo

BIND_FAIL_LIMIT=3
attempt=0
bind_fail=0

SSH_LOG=$(mktemp -t tunnel-ssh.XXXXXX)
trap 'kill "$EXTRA_FORWARD_PID" 2>/dev/null || true; rm -f "$SSH_LOG"' EXIT

# Ждём, пока туннель реально поднимется: ssh жив и TCP-связь с сервером есть.
# Возвращает 0 — туннель поднят, 1 — процесс умер (ошибка подключения).
wait_for_tunnel() {
    local pid=$1 i
    for (( i = 0; i < 6; i++ )); do
        sleep 1
        kill -0 "$pid" 2>/dev/null || return 1
        if ss -tn 2>/dev/null | grep -q "pid=$pid,"; then
            (( i >= 2 )) && return 0      # жив и соединён >= 3 секунд
        fi
    done
    kill -0 "$pid" 2>/dev/null && return 0   # жив — считаем поднятым
    return 1
}

while true; do
    attempt=$((attempt + 1))
    printf "%s[%s]%s Подключаюсь к %s ...\n" "$c_cyan" "$(ts)" "$c_off" "$SSH_HOST"

    : > "$SSH_LOG"
    ssh -N -T \
        -i "$SSH_KEY" -p "$SSH_PORT" \
        -o BatchMode=yes \
        -o IdentitiesOnly=yes \
        -o ExitOnForwardFailure=yes \
        -o ServerAliveInterval=20 \
        -o ServerAliveCountMax=3 \
        -o TCPKeepAlive=yes \
        -o StrictHostKeyChecking=accept-new \
        -R "${REMOTE_BIND}:${REMOTE_PORT}:${LOCAL_HOST}:${LOCAL_PORT}" \
        "${SSH_USER}@${SSH_HOST}" > "$SSH_LOG" 2>&1 &
    ssh_pid=$!

    if wait_for_tunnel "$ssh_pid"; then
        printf "%s[%s]%s %sТуннель запущен успешно.%s " \
            "$c_green" "$(ts)" "$c_off" "$c_green" "$c_off"
        printf "%s(%s:%s -> %s:%s)%s\n" "$c_grey" \
            "$SSH_HOST" "$REMOTE_PORT" "$LOCAL_HOST" "$LOCAL_PORT" "$c_off"
    fi

    wait "$ssh_pid" 2>/dev/null
    rc=$?
    out=$(cat "$SSH_LOG")
    [[ -n "$out" ]] && printf '%s\n' "$out"
    echo

    # 3 ошибки "port forwarding failed" подряд -> уборка держателя порта
    if (( rc != 0 )) && [[ "$out" == *"remote port forwarding failed"* ]]; then
        bind_fail=$((bind_fail + 1))
        if (( bind_fail >= BIND_FAIL_LIMIT )); then
            bind_fail=0
            if cleanup_stale_forward; then
                continue   # держатель убран — немедленная попытка без паузы
            fi
            # держатель новее этого окна — просто ждём обычным циклом
        fi
    else
        bind_fail=0
    fi

    printf "%s[%s]%s Туннель закрыт (код %s). Повтор через %s сек.\n" \
        "$c_yellow" "$(ts)" "$c_off" "$rc" "$RETRY_DELAY"
    if (( attempt >= 3 )) && (( rc != 0 )); then
        echo "  ${c_grey}Код 255 — обычно ключ/доступ или занятый порт ${REMOTE_PORT} на сервере.${c_off}"
    fi
    echo "  ${c_grey}Для выхода закройте окно или нажмите Ctrl+C.${c_off}"
    echo
    sleep "$RETRY_DELAY"
done
