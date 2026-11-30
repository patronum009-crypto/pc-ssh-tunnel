---
name: PC Remote (Windows/WSL)
description: Check and use an owner-authorized Windows/WSL SSH connection through this repository's reverse tunnel. Run from the receiving server, using locally configured SSH credentials.
---

# Remote access to a Windows/WSL PC

Use this skill on the receiving server, only for a PC the user owns or is authorized to administer. The PC owner starts the Windows desktop shortcut manually. The management tunnel is independent of the extra forwards and listens on server loopback, port `2222` by default.

## Check and connect

1. From the receiving server, check the listener with `ss -ltn 'sport = :2222'` (replace `2222` if a different port was configured). Expect an IPv4 `127.0.0.1` listener. A listener alone does not confirm SSH works.
2. If there is no loopback listener, ask the owner to open the Windows tunnel shortcut and keep it open. Do not start or restart the tunnel yourself or try another access path.
3. Use `scripts/pc-exec.sh` from this skill directory. Read `PC_REMOTE_USER` and `PC_REMOTE_KEY` from the server's local environment; `PC_REMOTE_PORT` defaults to `2222`. If settings are missing, ask the operator to configure them locally. Do not ask the user to paste the private key. The verified WSL SSH host key must already be in the server operator's OpenSSH `known_hosts`; do not disable host-key verification to work around a mismatch.
4. With permission to check the connection, run `scripts/pc-exec.sh 'whoami; uname -s'`. If this succeeds, run only the requested commands.

For a single command, pass one quoted argument. For multiple commands, pass a Bash script on stdin:

```bash
scripts/pc-exec.sh <<'SH'
printf 'WSL user: '; whoami
pwd
SH
```

Windows files are usually available under `/mnt/c/`. For Windows commands from WSL, use PowerShell 7 (`pwsh.exe`) if installed and prefer noninteractive execution. Check the installation path rather than assuming one.

## Diagnostics and limits

- `NO_TUNNEL` (exit 3): the expected loopback listener is absent. Ask the owner to open the shortcut and retry after they confirm.
- `Connection refused` despite a listener, or an immediate disconnect: ask the owner to check WSL `sshd` and the launcher's output. `Permission denied (publickey)`: check the locally configured login and key authorization with the operator. An unknown or changed host key must be verified with the PC owner over a trusted channel.
- To check additional forwards, review the Desktop configuration and test the intended service through its specific server loopback port. Don't change the management tunnel or report a service as reachable based on the listener alone.
- Never print or copy SSH keys, private configuration, or authentication material. Do not change `sshd`, firewall rules, or tunnel configuration; use elevated permissions; delete files; install software; or restart processes without separate approval. Do not publish machine-specific administrative procedures in the public repository.
