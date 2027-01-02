"""Local Safari transfer regression. Only synthetic school data is used."""
import functools
from http.server import SimpleHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path
import threading
from playwright.sync_api import sync_playwright

ROOT = Path(__file__).resolve().parents[2]
PWA = ROOT / "pwa"


class Local(SimpleHTTPRequestHandler):
    def log_message(self, *args):
        pass

    def guess_type(self, path):
        return "text/javascript" if path.endswith(".mjs") else super().guess_type(path)

    def copyfile(self, source, output):
        try:
            super().copyfile(source, output)
        except (ConnectionAbortedError, BrokenPipeError, ConnectionResetError):
            pass  # Browsers can cancel a request during navigation.


def check(engine, base):
    browser = engine.launch()
    opts = dict(user_agent="Mozilla/5.0 (iPhone; CPU iPhone OS 18_6 like Mac OS X) Version/18.6 Mobile Safari/604.1",
                viewport={"width": 375, "height": 812}, is_mobile=True, has_touch=True)
    fixture = (ROOT / "test/zhengfang_parser_test.dart").read_text("utf8").split("'''")[1]
    title = "2026-2027学年第1学期"
    school = browser.new_page(**opts)
    school.route("**/*", lambda route: route.fulfill(content_type="text/html", body="<html></html>"))
    school.goto("http://10.134.240.60/xskbcx.aspx")
    script = (PWA / "shortcut.txt").read_text("utf8")
    def share(header):
        school.set_content(fixture.replace(title, header))
        return school.evaluate("() => new Promise(completion => {" + script + "\n})")
    form = '<select name="xnd"><option selected>2026-2027</option></select><select name="xqd"><option>1</option><option selected>2</option></select>'
    assert share(title + form) is None
    assert "2026-2027" in share(form)
    old = share("")
    assert old.startswith("https://fususususu.github.io/-newclass-cuc/#take=")
    errors = []
    def page(standalone):
        p = browser.new_page(**opts)
        p.on("pageerror", lambda err: errors.append(str(err)))
        p.set_default_timeout(9000)
        p.add_init_script("""Object.defineProperty(navigator,'standalone',{value:%s});
          Object.defineProperty(navigator,'clipboard',{value:{
            writeText:async text=>window.clip=text,readText:async()=>window.clip}})""" % str(standalone).lower())
        return p
    safari = page(False)
    safari.goto(base + "#" + old.split("#", 1)[1])
    safari.wait_for_selector("#useTable")
    assert "#" not in safari.url and "34 次课" in safari.inner_text("#summary")
    for n, monday in [(2, "2027-02-22"), (1, "2026-08-31")]:
        safari.select_option("#importTerm", label=f"2026-2027学年第{n}学期")
        safari.wait_for_function(f"document.querySelector('#weekOne').value=='{monday}'")
    safari.fill("#weekOne", "2026-09-07")
    safari.locator("#weekOne").blur()
    safari.wait_for_function("document.querySelector('#range').textContent.startsWith('2026-09-07')")
    safari.wait_for_selector("#copyCampus")
    safari.click("#copyCampus")
    clip = safari.evaluate("window.clip")
    assert clip.startswith("协和课表 · 第一周 2026-09-07\n" + title)
    app = page(True)
    app.goto(base)
    app.evaluate("s=>window.clip=s",clip)
    app.click("#pasteHome")
    app.wait_for_selector("#useTable")
    assert app.input_value("#weekOne") == "2026-09-07"
    assert app.is_hidden("#importTerm") and app.is_hidden("#copyCampus")
    assert app.evaluate("document.documentElement.scrollWidth <= innerWidth")
    app.click("#useTable")
    app.wait_for_function("JSON.parse(localStorage.cucSchedule).rows.length===34")
    stored = app.evaluate("localStorage.cucSchedule")
    app.click("#manage")
    app.click("#pasteUpdate")
    app.click("#useTable")
    assert "没有变化" in app.inner_text("#status")
    app.evaluate("s=>window.clip=s",clip.replace("2026-09-07", "2026-08-31"))
    app.click("#manage")
    app.click("#pasteUpdate")
    alerts = []
    def cancel(d):
        alerts.append(d.message)
        d.dismiss()
    app.once("dialog",cancel)
    app.click("#useTable")
    assert len(alerts)==1 and "替换" in alerts[0]
    assert app.evaluate("localStorage.cucSchedule") == stored
    if engine.name == "chromium":
        app.evaluate("navigator.serviceWorker.ready.then(()=>true)")
        app.wait_for_function("!!navigator.serviceWorker.controller")
        app.context.set_offline(True)
    app.reload()
    app.wait_for_selector("#list button")
    assert app.evaluate("localStorage.cucSchedule") == stored
    assert not errors, errors
    print(engine.name, "PASS: share, term, clipboard, save, duplicate, cancel, reload", "offline" if engine.name=="chromium" else "", flush=True)
    browser.close()


if __name__ == "__main__":
    with ThreadingHTTPServer(("127.0.0.1",0),functools.partial(Local,directory=str(PWA))) as server:
        threading.Thread(target=server.serve_forever, daemon=True).start()
        try:
            with sync_playwright() as pw:
                for engine in [pw.webkit,pw.chromium]:
                    check(engine, f"http://127.0.0.1:{server.server_port}/")
        finally:
            server.shutdown()
