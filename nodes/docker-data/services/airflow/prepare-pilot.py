#!/usr/bin/env python3
"""Create separate credentials once for the empty Portainer pilot database."""
import base64
import os
from pathlib import Path
import secrets
import socket

if os.geteuid() != 0 or socket.gethostname().split('.')[0] != 'docker-data':
    raise SystemExit('Run as root on docker-data')
root = Path('/srv/airflow/.secrets/pilot')
os.umask(0o077)
root.mkdir()
agent = root / 'agent'
agent.mkdir()
password = secrets.token_hex(32)
for path, uid, value in (
    (root / 'postgres', 999, password),
    (agent / 'password', 50000, password),
    (agent / 'fernet', 50000, base64.urlsafe_b64encode(secrets.token_bytes(32)).decode()),
    (agent / 'jwt', 50000, secrets.token_hex(32)),
):
    path.write_text(value)
    os.chown(path, uid, 0)
os.chown(agent, 50000, 0)
