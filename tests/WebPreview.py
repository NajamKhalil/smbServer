# SMB Share Manager | WebPreview.py
# Author: Najam Khalil
# Serve the local web app test environment.

"""Loopback-only UI fixture. All mutations are in memory; no Windows/filesystem access."""
import json
import base64
import re
import threading
import io
import wave
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path
from urllib.parse import parse_qs, quote, urlsplit

from media_fixtures import TINY_MP4, TINY_WEBM

ROOT = Path(__file__).resolve().parent.parent
PORT = 18765
CSP = re.search(r'Headers\["Content-Security-Policy"\] = "([^"]+)"',
                (ROOT / "BrowserServer.cs").read_text()).group(1)


def sample_pdf():
    stream = b"BT /F1 24 Tf 72 720 Td (LAN Drive PDF preview) Tj ET"
    objects = [b"<< /Type /Catalog /Pages 2 0 R >>",
               b"<< /Type /Pages /Kids [3 0 R 6 0 R] /Count 2 >>",
               b"<< /Type /Page /Parent 2 0 R /MediaBox [0 0 612 792] /Resources << /Font << /F1 4 0 R >> >> /Contents 5 0 R >>",
               b"<< /Type /Font /Subtype /Type1 /BaseFont /Helvetica >>",
               b"<< /Length " + str(len(stream)).encode() + b" >>\nstream\n" + stream + b"\nendstream",
               b"<< /Type /Page /Parent 2 0 R /MediaBox [0 0 612 792] /Resources << /Font << /F1 4 0 R >> >> /Contents 5 0 R >>"]
    result = b"%PDF-1.4\n"
    offsets = [0]
    for index, obj in enumerate(objects, 1):
        offsets.append(len(result))
        result += str(index).encode() + b" 0 obj\n" + obj + b"\nendobj\n"
    xref = len(result)
    result += b"xref\n0 7\n0000000000 65535 f \n"
    result += b"".join(f"{offset:010d} 00000 n \n".encode() for offset in offsets[1:])
    return result + f"trailer\n<< /Size 7 /Root 1 0 R >>\nstartxref\n{xref}\n%%EOF".encode()


audio = io.BytesIO()
with wave.open(audio, "wb") as wav:
    wav.setparams((1, 2, 8000, 0, "NONE", "not compressed"))
    wav.writeframes(b"\0\0" * 8000)
TINY_WAV = audio.getvalue()
TINY_OPUS = base64.b64decode("T2dnUwACAAAAAAAAAACb5/mcAAAAALJhpGMBE09wdXNIZWFkAQE4AYC7AAAAAABPZ2dTAAAAAAAAAAAAAJvn+ZwBAAAAgdt5owE+T3B1c1RhZ3MNAAAATGF2ZjYyLjEyLjEwNAEAAAAdAAAAZW5jb2Rlcj1MYXZjNjIuMjguMTA0IGxpYm9wdXNPZ2dTAACAuwAAAAAAAJvn+ZwCAAAAPDlnLTIDAwMDAwMDAwMDAwMDAwMDAwMDAwMDAwMDAwMDAwMDAwMDAwMDAwMDAwMDAwMDAwMDA/j//vj//vj//vj//vj//vj//vj//vj//vj//vj//vj//vj//vj//vj//vj//vj//vj//vj//vj//vj//vj//vj//vj//vj//vj//vj//vj//vj//vj//vj//vj//vj//vj//vj//vj//vj//vj//vj//vj//vj//vj//vj//vj//vj//vj//vj//vj//vj//vj//vj//k9nZ1MABLi8AAAAAAAAm+f5nAMAAADI2XJCAQP4//4=")

files = {
    "/Project%20files/Cover%20image.png": base64.b64decode("iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mP8/x8AAwMCAO+aX1sAAAAASUVORK5CYII="),
    "/Project%20files/Project%20brief.pdf": sample_pdf(),
    "/Project%20files/Meeting%20notes.txt": "Meeting notes\nUnicode: café ✓\n<script>alert('must stay text')</script>".encode(),
    "/Project%20files/Clip.mp4": TINY_MP4,
    "/Project%20files/Old%20recording.avi": b"conversion source placeholder",
    "/Project%20files/Song.wav": TINY_WAV,
    "/Project%20files/Voice.wma": b"audio conversion source placeholder",
}

# Number of status polls served per path; conversion is simulated without FFmpeg.
media_polls = {}
media_lock = threading.Lock()


def entry(name, folder=False, size=0):
    return dict(name=name, directory=folder, size=None if folder else size,
                modified="2026-12-20T12:00:00Z")


folders = {
    "/": [entry("Project files", True), entry("Family photos", True)],
    "/Project%20files/": [entry("Design assets", True), entry("Documents", True),
                        entry("Project brief.pdf", size=1240050), entry("Budget.xlsx", size=36100),
                        entry("Meeting notes.txt", size=3412), entry("Cover image.png", size=2541000),
                        entry("Clip.mp4", size=len(TINY_MP4)), entry("Old recording.avi", size=31),
                        entry("Song.wav", size=len(TINY_WAV)), entry("Voice.wma", size=35)],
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
        self.send_header("Content-Security-Policy", CSP)
        self.send_header("X-Content-Type-Options", "nosniff")
        self.send_header("X-Frame-Options", "DENY")
        self.end_headers()
        try:
            self.wfile.write(body)
        except (BrokenPipeError, ConnectionResetError, ConnectionAbortedError):
            # Filtering or switching files cancels outstanding thumbnails and previews.
            if "media=thumbnail" not in self.path and "preview=1" not in self.path:
                raise

    def media_reply(self, body, mime):
        start, end = 0, len(body) - 1
        partial = False
        header = self.headers.get("Range")
        if header and header.startswith("bytes="):
            first, _, last = header[6:].split(",")[0].strip().partition("-")
            if first:
                start = int(first)
                if last:
                    end = min(int(last), len(body) - 1)
            elif last:
                start = max(0, len(body) - int(last))
            if start > end or start >= len(body):
                self.send_response(416)
                self.send_header("Content-Range", f"bytes */{len(body)}")
                self.send_header("Content-Length", "0")
                self.end_headers()
                return
            partial = True
        chunk = body[start:end + 1]
        self.send_response(206 if partial else 200)
        self.send_header("Content-Type", mime)
        self.send_header("Accept-Ranges", "bytes")
        if partial:
            self.send_header("Content-Range", f"bytes {start}-{end}/{len(body)}")
        self.send_header("Content-Length", str(len(chunk)))
        self.send_header("Cache-Control", "no-store")
        self.send_header("Content-Security-Policy", CSP)
        self.send_header("X-Content-Type-Options", "nosniff")
        self.end_headers()
        self.wfile.write(chunk)

    def do_GET(self):
        request = urlsplit(self.path)
        args = parse_qs(request.query)
        drive = request.path.rstrip("/").lower() == "/mydrive"
        if drive:
            request = request._replace(path="/")
        if request.path == "/__stop":
            self.reply(200, {})
            threading.Thread(target=self.server.shutdown).start()
        elif request.path == "/__tests":
            self.reply(200, (ROOT / "tests" / "WebPreview.Tests.js").read_bytes(), "text/javascript")
        elif "asset" in args:
            name = args["asset"][0]
            if name not in ("Launcher.js", "WebApp.css", "WebApp.js", "OfficePreview.mjs", "PdfRenderer.mjs", "PdfWorker.mjs"):
                return self.reply(404, {})
            self.reply(200, (ROOT / name).read_bytes(),
                       "text/css" if name.endswith(".css") else "text/javascript")
        elif request.path.rstrip("/").lower() in ("/myphotos", "/mytube", "/mymusic"):
            self.reply(200, (ROOT / "WebApp.html").read_bytes(), "text/html; charset=utf-8")
        elif not drive and request.path == "/" and "list" not in args:
            self.reply(200, (ROOT / "Launcher.html").read_bytes(), "text/html; charset=utf-8")
        elif request.path in files and "media" in args:
            media = args["media"][0]
            convertible = request.path.endswith((".avi", ".wma"))
            if media == "thumbnail":
                self.reply(200, files["/Project%20files/Cover%20image.png"], "image/png")
            elif media == "status":
                if not convertible:
                    self.reply(200, {"state": "error", "percent": 0, "message": "Playable directly."})
                else:
                    with media_lock:
                        media_polls[request.path] = media_polls.get(request.path, 0) + 1
                        polls = media_polls[request.path]
                    state = {"state": "working", "percent": 40, "message": ""} if polls == 1 else {"state": "ready", "percent": 100, "message": ""}
                    self.reply(200, state)
            elif media == "converted":
                if convertible:
                    if request.path.endswith(".wma"):
                        self.media_reply(TINY_OPUS, "audio/ogg")
                    else:
                        self.media_reply(TINY_WEBM, "video/webm")
                else:
                    self.reply(409, {"error": "Not ready."})
            else:
                body = files[request.path]
                self.media_reply(body, "audio/wav" if request.path.endswith(".wav") else "video/mp4" if request.path.endswith(".mp4") else "application/octet-stream")
        elif request.path in files:
            self.reply(200, files[request.path], "application/octet-stream")
        elif request.path not in folders:
            self.reply(404, {"error": "Folder not found."})
        elif "list" in args:
            path = request.path
            is_root = path == "/"
            entries = [dict(item, url=path + quote(item["name"], safe="") +
                            ("/" if item["directory"] else "")) for item in folders[path]]
            if "summary" in args and not is_root:
                audio = self.headers.get("X-Library-Type") == "audio"
                videos = (".mp4", ".avi")
                extensions = (".wav", ".wma") if audio else videos + (".jpg", ".png")
                media = [e["name"] for e in entries if not e["directory"] and e["name"].endswith(extensions)]
                return self.reply(200, dict(entries=[e for e in entries if e["directory"]],
                                            files=len(media), videos=sum(n.endswith(videos) for n in media),
                                            saved=True, reused=False))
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
