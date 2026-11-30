#!/usr/bin/env bash
# Run an authorized command (one quoted argument) or a Bash script on stdin.
set -euo pipefail

if (( $# > 1 )); then
    echo 'Usage: pc-exec.sh ["remote command"]  (no arguments: run Bash on stdin)' >&2
    exit 2
fi

port=${PC_REMOTE_PORT:-2222}
if [[ ! "$port" =~ ^[1-9][0-9]{0,4}$ ]] || (( port > 65535 )); then
    echo 'PC_REMOTE_PORT must be a valid TCP port.' >&2
    exit 2
fi

listeners=$(ss -H -ltn "sport = :$port")
if ! awk -v local_address="127.0.0.1:$port" '$4 == local_address { found=1 } END { exit !found }' <<< "$listeners"; then
    echo "NO_TUNNEL: no listener on 127.0.0.1:$port. Ask the PC owner to open the tunnel shortcut." >&2
    exit 3
fi

: "${PC_REMOTE_USER:?Set PC_REMOTE_USER to the WSL login on the PC}"
: "${PC_REMOTE_KEY:?Set PC_REMOTE_KEY to the path of the SSH identity file on the receiving server}"
if [[ ! -f "$PC_REMOTE_KEY" || ! -r "$PC_REMOTE_KEY" ]]; then
    echo 'PC_REMOTE_KEY must point to a readable key file.' >&2
    exit 2
fi

ssh_opts=(
    -F /dev/null -T -p "$port" -l "$PC_REMOTE_USER" -i "$PC_REMOTE_KEY"
    -o BatchMode=yes -o IdentitiesOnly=yes -o StrictHostKeyChecking=yes
    -o ConnectTimeout=10 -o ServerAliveInterval=15 -o ServerAliveCountMax=3
)

if (( $# == 1 )); then
    exec ssh "${ssh_opts[@]}" -- 127.0.0.1 "$1"
else
    exec ssh "${ssh_opts[@]}" -- 127.0.0.1 bash -s
fi
