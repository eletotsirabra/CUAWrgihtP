"""Run the official doctor and capture versions without saving credentials."""
import importlib.metadata
from concurrent.futures import ThreadPoolExecutor
import json
import os
from pathlib import Path
import shutil
import subprocess
import sys
import httpx

from cuawright.webwright.run.doctor import CHECKS

out = Path("/app/outputs")
for folder in (".claude-plugin", ".codex-plugin"):
    manifest = Path(folder) / "plugin.json"
    manifest.parent.mkdir(exist_ok=False)
    shutil.copyfile(Path("/app") / manifest, manifest)
with (out / "doctor.txt").open("x", encoding="utf-8") as report:
    result = subprocess.run([sys.executable, "-m", "cuawright.webwright.run.cli", "doctor"],
                            text=True, capture_output=True, env=dict(os.environ, COLUMNS="145"))
    report.write(result.stdout + result.stderr)
    print(result.stdout + result.stderr)
# Upstream doctor returns 0 even when a row fails. Recheck each non-credential item.
checks = {name: check()[0] for name, check in CHECKS}
failed = [name for name, ok in checks.items() if not ok and name != "OpenAI Key"]
if not checks.get("OpenAI Key"):
    print("OpenAI Key: NOT TESTED (credentials intentionally excluded from diagnostics)")
versions = {d.name: d.version for d in importlib.metadata.distributions()}
measurements = {"python": sys.version, "executable": sys.executable, "packages": versions,
                "checks": checks, "doctor_exit": result.returncode}

# HTTP responses, even authentication errors, show transport only. Never send credentials.
def probe(url):
    try:
        return httpx.head(url, follow_redirects=True, timeout=12).status_code
    except httpx.HTTPError as error:
        return type(error).__name__


targets = {
    "github": "https://github.com/microsoft/CUAWright",
    "registry": "https://registry-1.docker.io/v2/",
    "pypi": "https://pypi.org/simple/playwright/",
    "browser_cdn": "https://cdn.playwright.dev/builds/cft/161.0.8219.4/linux64/chrome-headless-shell-linux64.zip",
    "example": "https://example.com",
    "openai_anonymous": "https://api.openai.com/v1/models",
}
with ThreadPoolExecutor(max_workers=4) as pool:
    measurements["transport_only"] = dict(zip(targets, pool.map(probe, targets.values())))
print("Container HTTP (no authentication):", measurements["transport_only"])
for path in ("debian-packages.txt", "freeze.txt", "requirements-linux.lock"):
    shutil.copyfile(Path("/opt/baseline") / path, out / path)
for folder in ("/opt/ms-playwright", "/usr/local/lib/python3.12/site-packages"):
    measurements[folder] = int(subprocess.check_output(["du", "-sB1", folder]).split()[0])
(out / "diagnostics.json").write_text(json.dumps(measurements, indent=2), encoding="utf-8")
sys.exit(result.returncode or int(bool(failed)))
