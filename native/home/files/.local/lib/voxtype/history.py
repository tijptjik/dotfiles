#!/usr/bin/python3
"""Keep Runtjik voice history in the existing user-private format."""
import datetime
import json
import os
import sys
import tempfile
from pathlib import Path

text = sys.stdin.read()
sys.stdout.write(text)
if text.strip():
    folder = Path(os.getenv("XDG_STATE_HOME", Path.home()/".local/state"))/"voxtype/history"
    folder.mkdir(mode=0o700, parents=True, exist_ok=True)
    now = datetime.datetime.now(datetime.timezone.utc)
    with tempfile.NamedTemporaryFile(mode="w", dir=folder, prefix=now.strftime("%Y%m%dT%H%M%S.%f-"), delete=False) as f:
        json.dump({"created":now.isoformat(), "text":text.strip()}, f, ensure_ascii=False)
    os.rename(f.name, f.name+".json")
