"""Run unmodified Webwright with a per-task, loopback-only Responses relay."""
import base64
import json
import os
import re
import secrets
import subprocess
import sys
import threading
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path

import httpx
import yaml
from cuawright.core.responses import responses_url
from cuawright.webwright.config import get_config_from_spec
from cuawright.webwright.utils.serialize import recursive_merge

OUT = Path("/app/outputs")


class Handler(BaseHTTPRequestHandler):
    def log_message(self, *args):
        pass

    def do_POST(self):
        if (self.path != "/v1/responses" or
                self.headers.get("Authorization") != "Bearer " + self.server.token):
            self.send_error(403)
            return
        try:
            size = int(self.headers.get("Content-Length", 0))
            if not 0 < size <= 100 * 1024 * 1024:
                raise ValueError
            data = self.rfile.read(size)
            if json.loads(data).get("model") != self.server.model:
                raise ValueError
        except (ValueError, AttributeError):
            self.send_error(400)
            return
        try:
            response = httpx.post(
                self.server.endpoint, content=data,
                headers={"Authorization": "Bearer " + self.server.key,
                         "Content-Type": "application/json"},
                timeout=self.server.deadline, follow_redirects=False,
            )
            status = response.status_code
            body = response.content
            if status >= 300:
                body = b'{"error":"Upstream request failed. Check provider status."}'
            elif self.server.key.encode() in body:
                status, body = 400, b'{"error":"Provider returned a credential in its response"}'
        except httpx.HTTPError:
            status, body = 502, b'{"error":"Provider transport error"}'
        self.send_response(status)
        if status == 429 and response.headers.get("retry-after", "").isdigit():
            self.send_header("Retry-After", response.headers["retry-after"])
        self.send_header("Content-Type", "application/json")
        self.send_header("Content-Length", str(len(body)))
        self.end_headers()
        self.wfile.write(body)


def specs(options):
    name = options["config"]
    if not re.fullmatch(r"[A-Za-z0-9_-]+\.ya?ml", name):
        raise ValueError("Invalid config filename")
    result = ["base.yaml", "model_openai.yaml", "/app/configs/" + name]
    for option, field in (
        ("model", "model.model_name"), ("steps", "agent.step_limit"),
        ("timeout", "environment.command_timeout_seconds"),
        ("request", "model.request_timeout_seconds"), ("tokens", "model.max_output_tokens"),
        ("reasoning", "model.reasoning_effort"), ("screenshots", "model.attach_observation_screenshot"),
        ("debug", "agent.debug_log"),
    ):
        value = options.get(option)
        if value is not None and value != "":
            result.append(field + "=" + json.dumps(value, ensure_ascii=False))
    return result


def run_child():
    # Only the ephemeral relay token is inherited by generated programs.
    from cuawright.webwright.run.cli import run_one

    options = json.load(sys.stdin)
    url = options["relay"]
    config = specs(options) + ["model.openai_endpoint=" + url, "model.responses_url=" + url]
    result = run_one(task=options["task"], task_id=options["id"],
                     start_url=options.get("start") or None, config_spec=config,
                     resolved_output_dir=OUT)
    status = result.get("exit_status", "Unknown")
    (OUT / "run_status.json").write_text(
        json.dumps({"exit_status": status, "response": result.get("final_response", "")},
                   ensure_ascii=False, indent=2), encoding="utf-8")
    print("Webwright:", status)
    return 0 if status == "Submitted" else 2


def validate_public_configs(directory):
    """Reject private fields even in quoted, nested and flow-style YAML."""
    for path in directory.iterdir():
        if (path.is_symlink() or not path.is_file()
                or not re.fullmatch(r"[A-Za-z0-9_-]+\.ya?ml", path.name)):
            raise ValueError("Only public YAML is allowed in configs")
        pending = [yaml.safe_load(path.read_text(encoding="utf-8"))]
        seen = set()
        while pending:
            item = pending.pop()
            if id(item) in seen:
                continue
            seen.add(id(item))
            if isinstance(item, list):
                pending.extend(item)
            elif isinstance(item, dict):
                for field, value in item.items():
                    name = re.sub(r"[^a-z0-9]", "", str(field).lower())
                    if (value not in (None, "") and name.endswith(
                            ("apikey", "credentialsfile", "password", "secret", "accesstoken"))):
                        raise ValueError("Private configuration field")
                    pending.append(value)


def launch(options):
    validate_public_configs(Path("/app/configs"))
    key = options.pop("key")
    endpoint = responses_url(options.pop("endpoint") or "https://api.openai.com/v1/responses")
    if not endpoint.startswith("https://") or not key or any(c.isspace() for c in key):
        raise ValueError("HTTPS endpoint and a nonempty API key required")
    config = recursive_merge(*(get_config_from_spec(s) for s in specs(options)))
    model = config["model"]
    env = config["environment"]
    if (model["model_class"] != "openai" or model["response_mode"] != "run_command_tool"
            or env["environment_class"] != "local_workspace" or env["browser_mode"] != "local"
            or env["shell"] != "/bin/bash" or not config["agent"]["require_self_reflection_success"]
            or env.get("credentials_file") or any("key" in k.lower() for k in model)):
        raise ValueError("Use the original local script workflow and credential-free YAML.")
    with ThreadingHTTPServer(("127.0.0.1", 0), Handler) as server:
        server.key, server.endpoint, server.model = key, endpoint, model["model_name"]
        server.token = secrets.token_urlsafe(32)
        server.deadline = int(model["request_timeout_seconds"])
        if server.deadline < 1:
            raise ValueError("Invalid request timeout")
        options["relay"] = f"http://127.0.0.1:{server.server_port}/v1/responses"
        threading.Thread(target=server.serve_forever, daemon=True).start()
        try:
            child = subprocess.run(
                [sys.executable, __file__, "inner"],
                input=json.dumps(options).encode(), env=dict(os.environ, OPENAI_API_KEY=server.token),
                check=False,
            )
            return child.returncode
        finally:
            server.shutdown()


if __name__ == "__main__":
    if sys.argv[1:] == ["inner"]:
        sys.exit(run_child())
    try:
        packet = json.loads(base64.b64decode(sys.stdin.buffer.readline().strip(), validate=True))
        sys.exit(launch(packet))
    except Exception as exc:
        print("Launch failed:", type(exc).__name__, "- check endpoint, configuration and input.", file=sys.stderr)
        sys.exit(1)
