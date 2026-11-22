#!/usr/bin/env python3
"""Optional reverse forwards; independent from the SSH management tunnel."""
import json, pathlib, subprocess, time, signal, sys, os, fcntl
if len(sys.argv) != 2 or not sys.argv[1]:
    sys.exit(f'Usage: {sys.argv[0]} SSH_HOST')
ssh_target = f'root@{sys.argv[1]}'
config = pathlib.Path('/mnt/c/Users/user/Desktop/tunnel-ports.json')
lock_path = pathlib.Path('/tmp/reverse-extra-forwards.lock')
lock = open(lock_path, 'a+')
try:
    fcntl.flock(lock, fcntl.LOCK_EX | fcntl.LOCK_NB)
except BlockingIOError:
    lock.seek(0)
    previous = lock.read().strip()
    if previous.isdigit():
        pid = int(previous)
        try:
            cmdline = pathlib.Path(f'/proc/{pid}/cmdline').read_bytes().replace(b'\0', b' ')
            if b'reverse-extra-forwards.py' in cmdline:
                os.kill(pid, signal.SIGTERM)
        except (FileNotFoundError, ProcessLookupError):
            pass
    fcntl.flock(lock, fcntl.LOCK_EX)
lock.seek(0)
lock.truncate()
lock.write(str(os.getpid()))
lock.flush()
child = None
running = True
def stop(*_):
    global running
    running = False
    if child and child.poll() is None:
        child.terminate()
signal.signal(signal.SIGTERM, stop)
signal.signal(signal.SIGINT, stop)
while running:
    try:
        data = json.loads(config.read_text(encoding='utf-8-sig'))
        forwards = data['forwards']
        if not isinstance(forwards, list): raise ValueError('forwards must be a list')
        route = subprocess.check_output(['ip','-4','route','show','default'], text=True).split()
        gateway = route[route.index('via') + 1]
        args = []
        used = set()
        for item in forwards:
            if not item.get('enabled', True): continue
            a, b = item['server_port'], item['target_port']
            host = item.get('target_host', '127.0.0.1')
            if type(a) is not int or type(b) is not int or not 1 <= a <= 65535 or not 1 <= b <= 65535 or a == 2222 or a in used: raise ValueError('Invalid, reserved or duplicate port')
            if host == 'windows-host': host = gateway
            if host not in ('127.0.0.1', gateway): raise ValueError('target_host must be windows-host or 127.0.0.1')
            used.add(a)
            args += ['-R', f'127.0.0.1:{a}:{host}:{b}']
        if not args:
            time.sleep(5); continue
        command = ['ssh','-N','-T','-i',str(pathlib.Path.home()/'.ssh/id_ed25519_server'),'-p','22','-o','BatchMode=yes','-o','IdentitiesOnly=yes','-o','ExitOnForwardFailure=yes','-o','ServerAliveInterval=20','-o','ServerAliveCountMax=3'] + args + [ssh_target]
        snapshot = config.read_bytes()
        # Free only explicitly configured extra ports, never the management port.
        ports = ' '.join(str(port) for port in sorted(used))
        cleanup = r'''for port in ''' + ports + r'''; do
  for pid in $(ss -H -ltnp "sport = :$port" | grep -oP 'pid=\K[0-9]+' | sort -u); do
    echo "Releasing configured port $port (pid=$pid)"
    kill "$pid" 2>/dev/null || true
  done
done'''
        result = subprocess.run(['ssh','-i',str(pathlib.Path.home()/'.ssh/id_ed25519_server'),'-p','22','-o','BatchMode=yes','-o','IdentitiesOnly=yes','-o','ConnectTimeout=8',ssh_target,cleanup], timeout=15, check=False)
        if result.returncode != 0: raise RuntimeError('Could not inspect configured ports on server')
        child = subprocess.Popen(command)
        while running and child.poll() is None and config.exists() and config.read_bytes() == snapshot: time.sleep(2)
        if child.poll() is None:
            child.terminate()
            try: child.wait(timeout=5)
            except subprocess.TimeoutExpired: child.kill(); child.wait()
        child = None
    except Exception as exc:
        print(f'[extra-forwards] {exc}', file=sys.stderr, flush=True)
    if running: time.sleep(5)
