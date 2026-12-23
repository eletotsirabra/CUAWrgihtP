"""Verify the host source mount without writing to upstream files."""
import importlib
import json
import os
from pathlib import Path
import re
import sys

name = sys.argv[1]
if not re.fullmatch(r"cua_probe_[0-9a-f]{32}", name):
    raise ValueError("Unexpected probe name")
module = importlib.import_module(name)
source = Path(module.__file__).resolve()
if module.VALUE != name or source.parent != Path("/app/src"):
    raise RuntimeError("Unexpected source mapping")
for path in ("/app/src", "/app/scripts", "/app/configs", "/app/data"):
    if not os.statvfs(path).f_flag & os.ST_RDONLY:
        raise RuntimeError(f"Expected read-only mount at {path}")
if Path("/app/outputs/smoke.json").exists():
    raise RuntimeError("Previous run exposed")
Path("/app/outputs/probe.json").write_text(json.dumps({"status": "PASSED", "module": name}), encoding="utf-8")
