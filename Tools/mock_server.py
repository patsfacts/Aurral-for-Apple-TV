#!/usr/bin/env python3
"""A stand-in Aurral server for trying the app without a real library.

Usage: python3 Tools/mock_server.py [port]     Sign in as demo / demo.
Serves made-up albums of quiet test tones. Needs macOS's afconvert.
"""
import json, math, re, struct, subprocess, sys, tempfile, wave, zlib
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path
from urllib.parse import parse_qs, urlparse

PORT = int(sys.argv[1]) if len(sys.argv) > 1 else 3901
TOKEN = "demo-session"
WORK = Path(tempfile.mkdtemp(prefix="aurral-mock-"))

# Title, artist, year, [(sample rate, bit depth, seconds, format)]
ALBUMS = [
    ("Seamless", "The Test Tones", "2024", [(44100, 16, 12, "flac"), (44100, 16, 12, "flac"), (44100, 16, 60, "flac")]),
    ("High Resolution", "The Test Tones", "2023", [(96000, 24, 20, "flac"), (96000, 24, 20, "flac")]),
    ("Mixed Rates", "Various Artists", "2022", [(44100, 16, 8, "flac"), (96000, 24, 8, "flac"), (48000, 24, 8, "flac"), (44100, 16, 60, "m4a")]),
    ("Missing Pieces", "Lost Files", "2021", [(44100, 16, 30, "flac"), None, (44100, 16, 30, "flac")]),
]
ALBUMS += [(f"Filler {n}", "Page Filler", "1999", [(44100, 16, 30, "flac")]) for n in range(1, 140)]


def samples(album, index):
    """One continuous tone per album, so a gap or click between tracks is audible."""
    tracks = ALBUMS[album][3]
    rate, depth, seconds, _ = tracks[index]
    start = sum(t[2] for t in tracks[:index] if t)
    hz = 220 + 55 * (album % 8)
    peak = 0.05 * (2 ** (depth - 1))
    return rate, depth, (int(peak * math.sin(2 * math.pi * hz * (start + i / rate))) for i in range(rate * seconds))


def audio(album, index, kind):
    path = WORK / f"{album if album < 4 else 4}-{index}.{kind}"
    if not path.exists():
        rate, depth, values = samples(album, index)
        wav = path.with_suffix(f".{kind}.wav")
        with wave.open(str(wav), "wb") as out:
            out.setnchannels(2), out.setsampwidth(depth // 8), out.setframerate(rate)
            width = depth // 8
            out.writeframes(b"".join(v.to_bytes(width, "little", signed=True) * 2 for v in values))
        container, codec = {"flac": ("flac", "flac"), "mp4": ("mp4f", "flac"), "m4a": ("m4af", "aac")}[kind]
        part = path.with_suffix(f".part.{kind}")
        subprocess.run(["afconvert", "-f", container, "-d", codec, str(wav), str(part)], check=True)
        wav.unlink()
        part.rename(path)
    return path


def cover(album, side=600):
    """Two-colour circles, different for each album."""
    seed = zlib.crc32(ALBUMS[album][0].encode())
    back, front = [bytes((seed >> s & 0x7F) + b for s in (0, 8, 16)) for b in (0x10, 0x70)]
    rows = bytearray()
    for y in range(side):
        half = int(math.sqrt(max(0, 200 ** 2 - (y - 300) ** 2)))
        rows += b"\0" + back * (300 - half) + front * (2 * half) + back * (300 - half)
    def chunk(kind, data):
        return struct.pack(">I", len(data)) + kind + data + struct.pack(">I", zlib.crc32(kind + data))
    return (b"\x89PNG\r\n\x1a\n" + chunk(b"IHDR", struct.pack(">IIBBBBB", side, side, 8, 2, 0, 0, 0))
            + chunk(b"IDAT", zlib.compress(bytes(rows))) + chunk(b"IEND", b""))


def album_row(i):
    title, artist, year, _ = ALBUMS[i]
    return {"id": i + 1, "title": title, "albumArtist": artist, "releaseDate": f"{year}-01-01",
            "coverUrl": f"/api/library/albums/{i + 1}/cover?v=1"}


def track_row(album, i):
    spec = ALBUMS[album][3][i]
    files = [] if spec is None else [{
        "albumId": album + 1, "available": True, "format": spec[3], "durationMs": spec[2] * 1000,
        "quality": {"sampleRate": spec[0], "bitsPerSample": spec[1]}}]
    label = "No file" if spec is None else f"{spec[0] / 1000:g} kHz {spec[3].upper()}"
    return {"id": f"{album + 1}-{i}", "title": f"Part {i + 1}, {label}", "artistName": ALBUMS[album][1],
            "albums": [{"albumId": album + 1, "discNumber": 1, "trackNumber": i + 1}], "files": files}


# By track id. Anything else has none, and 3-1 fails.
LYRICS = {
    "1-0": {"synced": True, "lines": [{"start": 1000, "value": "The first song has two lines"},
                                      {"start": 6000, "value": "And this is the second"}]},
    "1-2": {"synced": True, "lines": [
        {"start": 6000, "value": "A line that comes after an intro"},
        {"start": 9000, "value": "This is the one being sung now"},
        {"start": 12000, "value": "A longer line wraps onto a second row when it has to, and still keeps the same size"},
        {"start": 16000, "value": "The last line before the break"},
        {"start": 19000, "value": ""},
        {"start": 28000, "value": "The first line after the break"},
        {"start": 31000, "value": "Una línea con traducción"}, {"start": 31000, "value": "A line with a translation"},
        {"start": 35000, "value": "Then the next line comes"}, {"start": 38000, "value": "And one more after that"},
        {"start": 42000, "value": "Nearly at the end"}, {"start": 46000, "value": "The last line"}, {"start": 50000, "value": ""}]},
    "2-0": {"synced": False, "lines": [{"value": v} for verse in range(1, 8) for v in
            (f"Verse {verse} of lyrics without timings", "Every line has the same weight", "Because nobody knows which is sung", "")]},
}


class Handler(BaseHTTPRequestHandler):
    protocol_version = "HTTP/1.1"

    def log_message(self, form, *args):
        print(re.sub(r"token=[^& ]+", "token=…", form % args), flush=True)

    def reply(self, status, body, kind="application/json"):
        data = body if isinstance(body, bytes) else json.dumps(body).encode()
        self.send_response(status)
        self.send_header("Content-Type", kind)
        self.send_header("Content-Length", str(len(data)))
        self.end_headers()
        self.wfile.write(data)

    def do_POST(self):
        body = self.rfile.read(int(self.headers.get("Content-Length") or 0))
        if self.path == "/api/auth/login":
            if json.loads(body) == {"username": "demo", "password": "demo"}:
                return self.reply(200, {"token": TOKEN, "expiresAt": 4102444800000,
                                        "user": {"id": 1, "username": "demo", "role": "user", "permissions": {}}})
            return self.reply(401, {"error": "Invalid username or password"})
        self.reply(200, {"success": True})

    def do_GET(self):
        url = urlparse(self.path)
        query = {k: v[0] for k, v in parse_qs(url.query).items()}
        path = url.path.removeprefix("/api")
        if path == "/health/bootstrap":
            return self.reply(200, {"status": "ok", "authRequired": True, "onboardingRequired": False,
                                    "appVersion": "mock", "api": {"version": 2, "features": []}})
        if TOKEN not in (query.get("token"), (self.headers.get("Authorization") or "").removeprefix("Bearer ")):
            return self.reply(401, {"error": "Unauthorized"})
        if path == "/library":
            return self.library(query)
        if path == "/lyrics":
            track = query.get("libraryTrackId")
            return self.reply(500, {"error": "Lyrics broke"}) if track == "3-1" else self.reply(200, {"lyrics": LYRICS.get(track)})
        if match := re.fullmatch(r"/library/albums/(\d+)/cover", path):
            return self.reply(200, cover(int(match[1]) - 1), "image/png")
        if match := re.fullmatch(r"/library/stream/(\d+)/\d+-(\d+)", path):
            album, index = int(match[1]) - 1, int(match[2])
            kind = query.get("format") or ALBUMS[album][3][index][3]
            return self.file(audio(album, index, kind), {"flac": "audio/flac"}.get(kind, "audio/mp4"))
        self.reply(404, {"error": "Not found"})

    def library(self, query):
        kind, page, size = query["kind"], int(query.get("page", 1)), int(query["pageSize"])
        if kind == "albums":
            rows = [album_row(i) for i in range(len(ALBUMS))]
            if query.get("sort") == "name":
                rows.sort(key=lambda r: r["title"])
        else:
            album = int(query["albumId"]) - 1
            rows = [track_row(album, i) for i in range(len(ALBUMS[album][3]))]
        shown = rows[(page - 1) * size:page * size]
        self.reply(200, {"kind": kind, "page": page, "pageSize": size, "total": len(rows),
                         "hasMore": page * size < len(rows), kind: shown})

    def file(self, path, kind):
        data = path.read_bytes()
        span = re.fullmatch(r"bytes=(\d+)-(\d*)", self.headers.get("Range") or "")
        first = int(span[1]) if span else 0
        last = min(int(span[2]) if span and span[2] else len(data) - 1, len(data) - 1)
        self.send_response(206 if span else 200)
        if span:
            self.send_header("Content-Range", f"bytes {first}-{last}/{len(data)}")
        self.send_header("Accept-Ranges", "bytes")
        self.send_header("Content-Type", kind)
        self.send_header("Content-Length", str(last - first + 1))
        self.end_headers()
        try:
            self.wfile.write(data[first:last + 1])
        except (BrokenPipeError, ConnectionResetError):
            pass


print(f"Mock Aurral on http://localhost:{PORT}  (demo / demo)", flush=True)
ThreadingHTTPServer(("127.0.0.1", PORT), Handler).serve_forever()
