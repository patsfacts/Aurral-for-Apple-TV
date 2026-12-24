#!/usr/bin/env python3
"""A stand-in Aurral server for trying the app without a real library.

Usage: python3 Tools/mock_server.py [port]     Sign in as demo / demo.
Serves made-up albums of quiet test tones. Needs macOS's afconvert.
"""
import json, math, random, re, struct, subprocess, sys, tempfile, wave, zlib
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
ALBUMS += [(f"Filler {n}", f"Band {n % 30 + 1:02}", str(1970 + n % 50), [(44100, 16, 30, "flac")]) for n in range(1, 140)]


WORDS = ("Amber Breeze Cinder Dawn Ember Fathom Glass Harbor Island Juniper Kestrel Lantern Meadow "
         "Northern Orchard Paper Quarry River Saffron Thunder Umber Velvet Willow Xenon Yonder Zephyr").split()
ARTISTS = sorted({a[1] for a in ALBUMS})
PLAYS = []       # Track ids, newest last.
STARRED = {"album:album-key:2", "song:song-key:1-2"}
PLAYLISTS = [("mix", "Road trip", 1766000000000, ["1-0", "5-0", None, "2-1", "3-3", "1-2"]),
             ("focus", "Focus", 1766400000000, [f"{n}-0" for n in range(5, 45)])]
FLOWS = [("weekly", "Weekly discovery", ["9-0", "10-0", "11-0"])]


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
            "artistId": ARTISTS.index(artist) + 1, "identityKey": f"album-key:{i + 1}",
            "userFavorite": f"album:album-key:{i + 1}" in STARRED,
            "coverUrl": f"/api/library/albums/{i + 1}/cover?v=1"}


def artist_row(i):
    albums = [a for a in ALBUMS if a[1] == ARTISTS[i]]
    return {"id": i + 1, "name": ARTISTS[i], "identityKey": f"artist-key:{i + 1}", "albumCount": len(albums),
            "trackCount": sum(len(a[3]) for a in albums), "userFavorite": f"artist:artist-key:{i + 1}" in STARRED,
            "coverUrl": f"/api/library/artists/{i + 1}/cover?v=1"}


def song_title(album, i):
    spec = ALBUMS[album][3][i]
    if album >= 4:
        return f"{WORDS[album % 26]} Song {album - 3}"
    return f"Part {i + 1}, " + ("No file" if spec is None else f"{spec[0] / 1000:g} kHz {spec[3].upper()}")


def queue_track(track):
    """A playable song as the queue endpoint sends it. None when it has no file."""
    album, i = (int(n) for n in track.split("-"))
    title, artist, _, specs = ALBUMS[album - 1]
    spec = specs[i]
    return spec and {"id": track, "title": song_title(album - 1, i), "artist": artist, "album": title,
                     "streamPath": f"/library/stream/{album}/{track}", "streamFormat": spec[3], "quality": None,
                     "durationMs": spec[2] * 1000, "artistMbid": None, "albumMbid": None, "trackMbid": None,
                     "libraryTrackId": track, "libraryAlbumId": album, "libraryArtistId": ARTISTS.index(artist) + 1,
                     "artworkUrl": f"/api/library/albums/{album}/cover?v=1", "artworkSource": "album"}


def all_songs():
    return [q for a in range(len(ALBUMS)) for i in range(len(ALBUMS[a][3])) if (q := queue_track(f"{a + 1}-{i}"))]


def ordered(rows, sort, direction, name, artist, plays):
    """The server's sorts. Rows start out newest first."""
    if sort == "name": rows = sorted(rows, key=lambda r: name(r).lower())
    if sort == "artist": rows = sorted(rows, key=lambda r: artist(r).lower())
    if sort == "plays": rows = sorted(rows, key=lambda r: -plays(r)[0])
    if sort == "played": rows = sorted(rows, key=lambda r: -plays(r)[1])
    if sort == "random": rows = random.sample(rows, len(rows))
    return rows[::-1] if direction == "desc" else rows


def plays_of(match):
    hits = [n for n, track in enumerate(PLAYS) if match(track)]
    return len(hits), (hits[-1] + 1 if hits else 0)


def album_plays(row):
    return plays_of(lambda t: t.split("-")[0] == str(row["id"]))


def track_row(album, i):
    spec = ALBUMS[album][3][i]
    files = [] if spec is None else [{
        "albumId": album + 1, "available": True, "format": spec[3], "durationMs": spec[2] * 1000,
        "quality": {"sampleRate": spec[0], "bitsPerSample": spec[1]}}]
    return {"id": f"{album + 1}-{i}", "title": song_title(album, i), "artistName": ALBUMS[album][1],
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
        path = self.path.removeprefix("/api")
        if TOKEN != (self.headers.get("Authorization") or "").removeprefix("Bearer "):
            return self.reply(401, {"error": "Unauthorized"})
        body = json.loads(body or b"{}")
        if path == "/library/tracks/queue":
            return self.queue(body)
        if path == "/library/favorites":
            (STARRED.update if body["starred"] else STARRED.difference_update)(body["ids"])
            return self.reply(200, {"changedIds": body["ids"]})
        if path == "/play-events/now-playing":
            print("now playing", body["title"], flush=True)
            return self.reply(202, b"")
        if path == "/play-events":
            print("played", body["title"], flush=True)
            PLAYS.append(body["trackId"])
            return self.reply(201, {"event": body})
        self.reply(200, {"success": True})

    def queue(self, body):
        rows = all_songs()
        if artist := body.get("artistId"):
            rows = [r for r in rows if str(r["libraryArtistId"]) == str(artist)]
        if body.get("favorite"):
            rows = [r for r in rows if f"song:song-key:{r['id']}" in STARRED]
        limit, skip = body.get("limit", 50), set(body.get("exclude") or [])
        if body.get("shuffle"):
            rows = [r for r in rows if r["id"] not in skip]
            shown = random.sample(rows, min(limit, len(rows)))
            return self.reply(200, {"tracks": shown, "hasMore": len(rows) > limit})
        rows = ordered(rows, body.get("sort"), body.get("direction"), lambda r: r["title"], lambda r: r["artist"],
                       lambda r: plays_of(lambda t: t == r["id"]))
        start = body.get("offset", 0)
        self.reply(200, {"tracks": rows[start:start + limit], "hasMore": start + limit < len(rows)})

    def home(self):
        rows = [album_row(i) for i in range(len(ALBUMS))]
        rail = lambda sort: [r["id"] for r in ordered(rows, sort, "asc", lambda r: r["title"], lambda r: r["albumArtist"], album_plays)[:20]]
        played = [r["id"] for r in ordered(rows, "played", "asc", None, None, album_plays) if album_plays(r)[0]][:20]
        plays = [r["id"] for r in ordered(rows, "plays", "asc", None, None, album_plays) if album_plays(r)[0]][:20]
        rails = {"played": played, "plays": plays, "newest": rail("newest"), "random": rail("random"),
                 "released": [r["id"] for r in sorted(rows, key=lambda r: r["releaseDate"], reverse=True)[:20]]}
        used = {i for ids in rails.values() for i in ids}
        self.reply(200, {"rails": rails, "artists": [], "albums": [r for r in rows if r["id"] in used], "genres": [], "total": len(rows)})

    def playlist_jobs(self, tracks):
        jobs = []
        for n, track in enumerate(tracks):
            q = track and queue_track(track)
            job = {"id": f"job-{n}-{track or 'wanted'}", "trackName": q["title"] if q else "Still downloading",
                   "artistName": q["artist"] if q else "Someone New", "albumName": q["album"] if q else None,
                   "status": "done" if q else "downloading", "artistMbid": None, "albumMbid": None, "trackMbid": None}
            if q:
                job |= {"streamFormat": q["streamFormat"], "durationMs": q["durationMs"],
                        "libraryTrackId": track, "libraryAlbumId": q["libraryAlbumId"]}
            jobs.append(job)
        self.reply(200, jobs)

    def search(self, text):
        text = text.lower()
        songs = [q | {"artistName": q["artist"], "albumTitle": q["album"], "coverUrl": q["artworkUrl"]}
                 for q in all_songs() if text in q["title"].lower()]
        artists = [artist_row(i) for i in range(len(ARTISTS)) if text in ARTISTS[i].lower()]
        albums = [album_row(i) for i in range(len(ALBUMS)) if text in ALBUMS[i][0].lower()]
        self.reply(200, {"query": text, "tracks": songs[:20],
                         "artists": [{"id": a["id"], "libraryId": str(a["id"]), "name": a["name"], "image": a["coverUrl"]} for a in artists[:20]],
                         "albums": [{"libraryId": str(a["id"]), "title": a["title"], "artistName": a["albumArtist"],
                                     "releaseDate": a["releaseDate"], "coverUrl": a["coverUrl"]} for a in albums[:20]],
                         "playlists": [{"id": p[0], "name": p[1], "trackCount": len(p[3]), "sourceFlowId": None}
                                       for p in PLAYLISTS if text in p[1].lower()]})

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
        if path == "/library/home":
            return self.home()
        if path == "/library/favorites/tracks":
            return self.reply(200, {t: {"id": f"song:song-key:{t}", "active": f"song:song-key:{t}" in STARRED} for t in query["ids"].split(",")})
        if path == "/search/library":
            return self.search(query["q"])
        if path == "/playlists/status":
            return self.reply(200, {
                "staticPlaylists": [{"id": i, "name": n, "trackCount": len(t), "updatedAt": u, "recordHistory": True} for i, n, u, t in PLAYLISTS],
                "flows": [{"id": i, "name": n, "enabled": True, "size": 30, "lastRunAt": 1766300000000, "recordHistory": False} for i, n, _ in FLOWS],
                "flowStats": {i: {"total": len(t), "done": len(t)} for i, _, t in FLOWS}})
        if match := re.fullmatch(r"/playlists/jobs/(.+)", path):
            tracks = {i: t for i, _, _, t in PLAYLISTS} | {i: t for i, _, t in FLOWS}
            return self.playlist_jobs(tracks[match[1]]) if match[1] in tracks else self.reply(404, {"error": "Playlist not found"})
        if match := re.fullmatch(r"/playlists/artwork/(.+)", path):
            return self.reply(200, cover(zlib.crc32(match[1].encode()) % len(ALBUMS)), "image/png")
        if match := re.fullmatch(r"/playlists/stream/job-\d+-(\d+)-(\d+)", path):
            album, index = int(match[1]) - 1, int(match[2])
            kind = query.get("format") or ALBUMS[album][3][index][3]
            return self.file(audio(album, index, kind), {"flac": "audio/flac"}.get(kind, "audio/mp4"))
        if match := re.fullmatch(r"/library/artists/(\d+)/cover", path):
            return self.reply(200, cover(next(n for n, a in enumerate(ALBUMS) if a[1] == ARTISTS[int(match[1]) - 1])), "image/png")
        if match := re.fullmatch(r"/library/albums/(\d+)/cover", path):
            return self.reply(200, cover(int(match[1]) - 1), "image/png")
        if match := re.fullmatch(r"/library/stream/(\d+)/\d+-(\d+)", path):
            album, index = int(match[1]) - 1, int(match[2])
            kind = query.get("format") or ALBUMS[album][3][index][3]
            return self.file(audio(album, index, kind), {"flac": "audio/flac"}.get(kind, "audio/mp4"))
        self.reply(404, {"error": "Not found"})

    def library(self, query):
        kind, page, size = query["kind"], int(query.get("page", 1)), int(query["pageSize"])
        order = query.get("sort"), query.get("direction")
        if kind == "albums":
            rows = [album_row(i) for i in range(len(ALBUMS))]
            if artist := query.get("artistId"):
                rows = [r for r in rows if str(r["artistId"]) == artist]
            rows = ordered(rows, *order, lambda r: r["title"], lambda r: r["albumArtist"], album_plays)
        elif kind == "artists":
            rows = ordered([artist_row(i) for i in range(len(ARTISTS))], *order, lambda r: r["name"], lambda r: r["name"], lambda r: (0, 0))
        elif "albumId" not in query:
            rows = all_songs()
        else:
            album = int(query["albumId"]) - 1
            rows = [track_row(album, i) for i in range(len(ALBUMS[album][3]))]
        if query.get("favorite"):
            rows = [r for r in rows if r.get("userFavorite")]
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
