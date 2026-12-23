"""Exercise the real shell workspace without contacting a model or changing CUAWright."""

import csv
import importlib
import importlib.metadata as metadata
import json
import os
from pathlib import Path
import platform
import subprocess
import sys

ROOT = Path("/app/workspace")
OUT = Path("/app/outputs")
DATA = [
    ("计算机学院", "李华", "教授", "自然语言处理", "li"),
    ("计算机学院", "张宁", "副教授", "信息检索", "zhang"),
    ("数学学院", "王明", "讲师", "数值分析", "wang"),
    ("数学学院", "陈雨", "教授", "微分方程", "chen"),
]
TASK = "从两个学院的演示页提取教师姓名、职称、研究方向和个人主页。"
FIXTURE = """<!doctype html><html lang="zh-CN"><meta charset="utf-8">
<title>示例大学</title><style>body {font: 20px "Noto Sans CJK SC", sans-serif;}
main {min-height: 1600px;} button, input {font: inherit;}</style>
<main><h1>教师名单</h1><label>查询 <input id="query"></label>
<nav><button onclick="show(0)">计算机学院</button><button onclick="show(1)">数学学院</button></nav>
<div id="faculty"></div></main><section id="profiles"></section>
<script>
const rows = __ROWS__;
document.querySelector('#profiles').innerHTML = rows.map(([d,n,t,i,p]) =>
    '<section id="'+p+'"><h2>'+n+'个人主页</h2><p>'+d+' · '+t+' · '+i+'</p></section>').join('');
function show(index) {
  document.querySelector('#faculty').innerHTML = rows.slice(2*index, 2*index+2)
    .map(([d,n,t,i,p]) => '<article><h2>'+d+'</h2><a href="#'+p+'">'+n+
    '</a> <b>'+t+'</b> <span>'+i+'</span></article>').join('');
}
show(0);
</script></html>"""

# Emulate a generated program, including its shell redirection and return channel.
GENERATED = r'''
import json, os, sys
from pathlib import Path
import pandas as pd
from PIL import Image
from playwright.sync_api import sync_playwright

def require(ok, what):
    if not ok:
        raise RuntimeError(what)

def memory():
    f = Path("/sys/fs/cgroup/memory.current")
    return int(f.read_text()) if f.is_file() else None

def inspect_fixture(page):
    page.goto(Path("faculty.html").resolve().as_uri())
    require(page.title() == "示例大学", "local title")
    heading = page.locator("h1").inner_text()
    require(heading == "教师名单", "local DOM")
    session = page.context.new_cdp_session(page)
    tree = session.send("Accessibility.getFullAXTree")["nodes"]
    require(any(n["role"]["value"] == "heading" and n.get("name", {}).get("value") == heading
                for n in tree), "Chinese heading absent from accessibility tree")
    session.send("DOM.enable")
    session.send("CSS.enable")
    root = session.send("DOM.getDocument")["root"]["nodeId"]
    node = session.send("DOM.querySelector", {"nodeId": root, "selector": "h1"})["nodeId"]
    page.evaluate("document.fonts.ready")
    fonts = session.send("CSS.getPlatformFontsForNode", {"nodeId": node})["fonts"]
    require(any("CJK" in f["familyName"] and f["glyphCount"] >= len(heading)
                for f in fonts), "Chromium did not use a CJK font for all heading glyphs")
    page.locator("#query").click()
    page.keyboard.type("abc")
    page.keyboard.press("Backspace")
    page.keyboard.insert_text("中文")
    require(page.locator("#query").input_value() == "ab中文", "keyboard input")
    page.mouse.wheel(0, 650)
    page.wait_for_function("scrollY > 0")
    offset = page.evaluate("scrollY")
    page.evaluate("scrollTo(0, 0)")
    rows = []
    for department in ["计算机学院", "数学学院"]:
        page.get_by_role("button", name=department).click()
        page.locator("article h2").first.wait_for()
        for article in page.locator("article").all():
            require(article.locator("h2").inner_text() == department, "navigation")
            link = article.locator("a")
            profile = page.locator(link.get_attribute("href"))
            require(link.inner_text() in profile.inner_text(), "profile target")
            rows.append(dict(department=department, name=link.inner_text(),
                             title=article.locator("b").inner_text(),
                             research=article.locator("span").inner_text(),
                             profile=link.evaluate("a => a.href")))
    frame = pd.DataFrame(rows)
    require(len(frame) == 4 and frame.name.nunique() == 4, "row count or duplicates")
    out = Path("/app/outputs")
    frame.to_json(out / "教师名单.json", orient="records", force_ascii=False, indent=2)
    frame.to_csv(out / "教师名单.csv", index=False, encoding="utf-8")
    return dict(title=page.title(), heading=heading, ax_nodes=len(tree), fonts=fonts,
                scroll_y=offset, rows=len(rows), keyboard=page.locator("#query").input_value())

def inspect_public(page):
    response = page.goto("https://example.com/", timeout=30000, wait_until="domcontentloaded")
    require(response and response.ok, "example.com HTTP status")
    require(page.title() == "Example Domain", "public page title")
    href = page.locator("a").first.get_attribute("href")
    require(href, "missing public link")
    return dict(status_code=response.status, title=page.title(), href=href)

require(os.environ["BROWSER_MODE"] == "local", "workspace browser mode")
require(Path.cwd() == Path(os.environ["WORKSPACE_DIR"]), "workspace path")
public = sys.argv[1:] == ["public"]
shot = Path("screenshots") / ("example.png" if public else "教师名单.png")
with sync_playwright() as pw:
    browser = pw.chromium.launch(headless=True)
    try:
        page = browser.new_page(locale="zh-CN")
        page.set_default_timeout(10000)
        result = inspect_public(page) if public else inspect_fixture(page)
        page.screenshot(path=shot)
        with Image.open(shot) as image:
            require(image.format == "PNG", "screenshot format")
            image.verify()
        result.update(browser=browser.version, executable=sys.executable, active_cgroup_bytes=memory())
    finally:
        browser.close()
    require(not browser.is_connected(), "Chromium did not close")
    print(json.dumps(dict(result, closed=True), ensure_ascii=False))
'''


def require(ok, what):
    if not ok:
        raise RuntimeError(what)


def python_check():
    deps = {
        "cuawright": "cuawright", "playwright": "playwright.sync_api", "pandas": "pandas",
        "beautifulsoup4": "bs4", "lxml": "lxml.etree", "openpyxl": "openpyxl",
        "requests": "requests", "pillow": "PIL.Image", "pymupdf": "pymupdf",
        "httpx": "httpx", "jinja2": "jinja2", "pydantic": "pydantic", "PyYAML": "yaml",
        "rich": "rich", "typer": "typer", "python-dotenv": "dotenv", "platformdirs": "platformdirs",
    }
    require(sys.version_info[:2] == (3, 12), "Expected Python 3.12")
    require(os.geteuid() != 0, "Expected non-root runtime")
    for module in deps.values():
        importlib.import_module(module)
    source = Path(sys.modules["cuawright"].__file__).resolve()
    require(source.is_relative_to("/app/src"), "Import did not come from the mounted source")
    subprocess.run([sys.executable, "-m", "pip", "check"], check=True, capture_output=True)
    return dict(python=platform.python_version(), executable=sys.executable, source=str(source),
                uid=os.geteuid(), versions={name: metadata.version(name) for name in deps})


def setup():
    from cuawright.webwright.environments.local_workspace import LocalWorkspaceEnvironment

    require(not any((ROOT / file).exists() for file in ("task.json", "faculty.html", "final_script.py")),
            "Existing task in workspace")
    fixture = ROOT / "faculty.html"
    fixture.write_text(FIXTURE.replace("__ROWS__", json.dumps(DATA, ensure_ascii=False)), encoding="utf-8")
    env = LocalWorkspaceEnvironment(output_dir=ROOT, shell="/bin/bash", browser_mode="local",
                                    command_timeout_seconds=120)
    env.prepare(task=TASK, start_url=fixture.as_uri(), task_id="smoke")
    require(json.loads((ROOT / "task.json").read_text(encoding="utf-8"))["task"] == TASK,
            "Task metadata round trip")
    return env


def execute(env, command):
    result = env.execute({"command": command})
    obs = result["observation"]
    require(result["returncode"] == 0 and obs["success"],
            f"Workspace step failed ({result['returncode']}). Check workspace/logs and steps.")
    require(result["output"].strip() == obs["command_output"].strip(), "Observation mismatch")
    return obs


def interpreters(env):
    obs = execute(env, """command -v python && python -c 'import sys; print(sys.executable)'""")
    bash, child = obs["command_output"].splitlines()
    require(sys.executable == bash == child, "Main, Bash and subprocess interpreters differ")
    return dict(main=sys.executable, bash=bash, child=child)


def browser(env, mode):
    obs = execute(env, "python final_script.py " + mode)
    evidence = json.loads(obs["command_output"])
    require(evidence["executable"] == sys.executable, "Generated script interpreter")
    shot = "example.png" if mode == "public" else "教师名单.png"
    require("screenshots/" + shot in obs["recent_screenshots"], "Missing screenshot in observation")
    return evidence


def verify_files():
    rows = json.loads((OUT / "教师名单.json").read_text(encoding="utf-8"))
    with (OUT / "教师名单.csv").open(encoding="utf-8", newline="") as handle:
        csv_rows = list(csv.DictReader(handle))
    expected = [dict(department=d, name=n, title=t, research=i,
                     profile=(ROOT / "faculty.html").as_uri() + "#" + p) for d, n, t, i, p in DATA]
    require(rows == csv_rows == expected, "Extracted JSON or CSV differs from fixture")
    return dict(rows=len(rows), encoding="utf-8")


def verify_image(env):
    shot = ROOT / "screenshots/教师名单.png"
    obs = execute(env, f"python -m cuawright.webwright.tools.image_read --path {shot}")
    attachment, = obs["image_attachments"]
    require(attachment["media_type"] == "image/png", "image_read media type")
    return attachment


def main():
    checks = {key: {"status": "BLOCKED"} for key in (
        "python", "workspace", "interpreters", "generation", "local", "extraction", "image_read", "public"
    )}

    def check(key, function, *args):
        try:
            value = function(*args)
            checks[key] = dict(status="PASSED", evidence=value if isinstance(value, dict) else True)
            return value
        except Exception as exc:
            checks[key] = dict(status="FAILED", error=f"{type(exc).__name__}: {str(exc)[:320]}")
            return None

    def generate(env):
        command = "cat > \"$FINAL_SCRIPT_PATH\" <<'PY'\n" + GENERATED + "\nPY"
        obs = execute(env, command)
        require(obs["final_script_exists"] and obs["final_script_preview"], "Missing final script")
        return dict(path=obs["final_script_path"], simulated=True)

    report = OUT / "smoke.json"
    require(not any(p.exists() for p in (report, OUT / "教师名单.csv", OUT / "教师名单.json")),
            "Use a fresh smoke task directory")
    check("python", python_check)
    env = check("workspace", setup)
    if env:
        try:
            check("interpreters", interpreters, env)
            if check("generation", generate, env):
                if check("local", browser, env, "local"):
                    check("extraction", verify_files)
                    check("image_read", verify_image, env)
                check("public", browser, env, "public")
        finally:
            env.close()
    passed = all(item["status"] == "PASSED" for item in checks.values())
    result = dict(status="PASSED" if passed else "FAILED", checks=checks)
    payload = json.dumps(result, ensure_ascii=False, indent=2)
    with report.open("x", encoding="utf-8") as handle:
        handle.write(payload + "\n")
    print(payload)
    return 0 if passed else 1


if __name__ == "__main__":
    sys.exit(main())
