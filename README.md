# Home PC reverse SSH tunnel

Snapshot of the existing WSL helper and launcher script. `reverse-tunnel.sh`
is invoked by the Windows desktop shortcut «Туннель ПК (SSH)»; the
Windows `.lnk` itself is not needed in Git. `reverse-extra-forwards.py`
reloads `tunnel-ports.json` from the Windows desktop. The main management
forward (2222) is separate; extra forwards use loopback on the server.

On restoration place the scripts at `/home/user/`, make `reverse-tunnel.sh`
executable, put the JSON on the Windows desktop, and recreate the shortcut
to run `wsl.exe -d Ubuntu-26.04 -- bash /home/user/reverse-tunnel.sh`.
Create `/home/user/ssh-host.local` next to the scripts and put only the server's
IPv4 address or DNS name in it, on a single line. This file is ignored by Git. For a
manual launch, you can override the file with the first argument, for example
`bash /home/user/reverse-tunnel.sh ssh.example.net`. The launcher passes the
same address to the extra-forward helper.

Review host/user/ports first. Create a new key pair and verify host keys;
private SSH keys, `known_hosts`, logs and service tokens are not in this repo.

This is a snapshot of the live scripts, not a hardened installer. The current
helper tries to clear listeners on configured remote ports before reconnecting.
Review port ownership before adding or reusing a port. Editing the JSON reloads
the whole extra-forward connection and can briefly interrupt those services.
The ZONOS3 API forward is `127.0.0.1:19191` on both ends.

## OpenCode: remote PC access

The [PC Remote skill](.opencode/skills/pc-remote-tunnel/SKILL.md) covers using
the management tunnel **from the receiving server**. In OpenCode, open this
checkout and load `@pc-remote-tunnel`. The skill's helper requires the WSL
login (`PC_REMOTE_USER`), a local SSH identity file (`PC_REMOTE_KEY`), and a
previously verified WSL host key in `known_hosts`. Keep deployment settings and
keys outside Git. The helper only connects over IPv4 loopback and never starts
the tunnel itself.
