"""Loopback-only UI fixture. All mutations are in memory; no Windows/filesystem access."""
import json
import threading
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path
from urllib.parse import parse_qs, quote, urlsplit

ROOT = Path(__file__).resolve().parent.parent
PORT = 18765


def entry(name, folder=False, size=0):
    return dict(name=name, directory=folder, size=None if folder else size,
                modified="2026-12-20T12:00:00Z")


folders = {
    "/": [entry("Project files", True), entry("Family photos", True)],
    "/Project%20files/": [entry("Design assets", True), entry("Documents", True),
                        entry("Project brief.pdf", size=1240050), entry("Budget.xlsx", size=36100),
                        entry("Meeting notes.txt", size=3412), entry("Cover image.png", size=2541000)],
    "/Project%20files/Design%20assets/": [],
    "/Project%20files/Documents/": [],
    "/Family%20photos/": [entry("Vacation.jpg", size=8300200)],
}


class Handler(BaseHTTPRequestHandler):
    def log_message(self, *_):
        pass

    def reply(self, code, value, mime="application/json"):
        body = value if isinstance(value, bytes) else json.dumps(value).encode()
        self.send_response(code)
        self.send_header("Content-Type", mime)
        self.send_header("Content-Length", str(len(body)))
        self.send_header("Cache-Control", "no-store")
        self.end_headers()
        self.wfile.write(body)

    def do_GET(self):
        request = urlsplit(self.path)
        args = parse_qs(request.query)
        if request.path == "/__stop":
            self.reply(200, {})
            threading.Thread(target=self.server.shutdown).start()
        elif "asset" in args:
            name = args["asset"][0]
            if name not in ("WebApp.css", "WebApp.js"):
                return self.reply(404, {})
            self.reply(200, (ROOT / name).read_bytes(),
                       "text/css" if name.endswith(".css") else "text/javascript")
        elif request.path not in folders:
            self.reply(404, {"error": "Folder not found."})
        elif "list" in args:
            path = request.path
            is_root = path == "/"
            entries = [dict(item, url=path + quote(item["name"], safe="") +
                            ("/" if item["directory"] else "")) for item in folders[path]]
            self.reply(200, dict(name="Shared folders" if is_root else "Project files",
                                path=path, parent=None if is_root else "/",
                                share=None if is_root else "Project files",
                                canWrite=not is_root, csrf="ui-preview-only", entries=entries,
                                user="DEMO\\alex", truncated=False))
        else:
            self.reply(200, (ROOT / "WebApp.html").read_bytes(), "text/html; charset=utf-8")

    def do_POST(self):
        request = urlsplit(self.path)
        args = {key: values[0] for key, values in parse_qs(request.query).items()}
        body = self.rfile.read(int(self.headers.get("Content-Length", 0)))
        items = folders.get(request.path)
        if not items is not None or request.path == "/":
            return self.reply(403, {"error": "Choose a shared folder."})
        action, name = args.get("action"), args.get("name", "")
        target = next((item for item in items if item["name"] == name), None)
        if action in ("mkdir", "upload"):
            if target:
                return self.reply(409, {"error": "An item with that name already exists."})
            items.append(entry(name, action == "mkdir", len(body)))
            if action == "mkdir":
                folders[request.path + quote(name, safe="") + "/"] = []
        elif target and action == "rename":
            target["name"] = args["to"]
        elif target and action == "delete":
            items.remove(target)
        else:
            return self.reply(400, {"error": "Unknown item/action."})
        self.reply(200, {"ok": True})


if __name__ == "__main__":
    print(f"UI fixture at http://127.0.0.1:{PORT} (synthetic data only)", flush=True)
    with ThreadingHTTPServer(("127.0.0.1", PORT), Handler) as server:
        server.serve_forever()
