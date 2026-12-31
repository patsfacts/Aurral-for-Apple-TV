#!/usr/bin/env python3
"""A stand-in Aurral server for trying the app without a real library.

Usage: python3 Tools/mock_server.py [port]     Sign in as demo / demo, alex / alex or jo.reed / jo.reed.
Serves made-up albums of quiet test tones. Needs macOS's afconvert.
"""
import base64, hashlib, json, math, os, random, re, socket, struct, subprocess, sys, tempfile, threading, time, uuid, wave, zlib
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path
from urllib.parse import parse_qs, quote, unquote, urlparse

PORT = int(sys.argv[1]) if len(sys.argv) > 1 else 3901
HOST = os.environ.get("HOST", "127.0.0.1")   # Another of this Mac's addresses lets a real Apple TV in.
NOTES = os.environ.get("NOTES")  # Where soak.py keeps what the app says, and what it's told.
TOKEN = "demo-session"
# Whose session is whose. Each signs in with their name as the password.
PEOPLE = {TOKEN: (1, os.environ.get("FIRST_NAME", "demo")), "alex-session": (2, "alex"), "jo.reed-session": (3, "jo.reed")}
SLOWLY = {}              # Seconds to wait, as in /api/mock/slowly?cover=9&queue=3&radio=5&fav-demo=14.
HEARTS, STARS = [], {}   # What was liked and by whom, for /api/mock/hearts.
ENDED = set()            # Sessions that are over, until the next sign-in or /mock/reset.
SEEN = {}                # How often each session asked who it belongs to.
HEARD_BY = []            # Titles, with who played them.
ONLY = os.environ.get("ONLY_ALBUM")  # Deals shuffled songs from one album, to try the quiz with those.
WORK = Path(tempfile.mkdtemp(prefix="aurral-mock-"))

# Title, artist, year, [(sample rate, bit depth, seconds, format)]
ALBUMS = [
    ("Seamless", "The Test Tones", "2024", [(44100, 16, 12, "flac"), (44100, 16, 12, "flac"), (44100, 16, 60, "flac")]),
    ("High Resolution", "The Test Tones", "2023", [(96000, 24, 20, "flac"), (96000, 24, 20, "flac")]),
    ("Mixed Rates", "Various Artists", "2022", [(44100, 16, 8, "flac"), (96000, 24, 8, "flac"), (48000, 24, 8, "flac"), (44100, 16, 60, "m4a")]),
    ("Missing Pieces", "Lost Files", "2021", [(44100, 16, 30, "flac"), None, (44100, 16, 30, "flac")]),
]
ALBUMS += [(f"Filler {n}", f"Band {n % 30 + 1:02}", str(1970 + n % 50), [(44100, 16, int(os.environ.get("SONG_SECONDS", 30)), "flac")]) for n in range(1, 140)]

# Songs that bring their own weather. Kept at the end, so the other ids don't move.
WEATHER = ["Let It Snow", "Purple Rain", "Here Comes the Rain Again", "Space Oddity", "Monster Mash", "99 Luftballons", "Auld Lang Syne", "Ordinary Song", "Dancing Queen", "Yellow Submarine", "Fireflies", "Here Comes the Sun", "Ring of Fire"]
ALBUMS += [("Seasons", "The Forecasters", "2020", [(44100, 16, 120, "flac")] * len(WEATHER))]


WORDS = ("Amber Breeze Cinder Dawn Ember Fathom Glass Harbor Island Juniper Kestrel Lantern Meadow "
         "Northern Orchard Paper Quarry River Saffron Thunder Umber Velvet Willow Xenon Yonder Zephyr").split()
ARTISTS = sorted({a[1] for a in ALBUMS})
SIGN_IN = {}
DELAY = [0]            # Seconds for each page of the library, one after another, as Aurral reads its database.
QUEUED = threading.Lock()
NO_RADIO = [0]       # /api/mock/radio?status=503 answers that to whoever asks for more songs. 0 is fine again.
COMPLETE = [False]   # /api/mock/complete makes the library look like no album misses a track.
VERSION = ["mock"]   # /api/mock/version?is=3.4.1 makes it look like an older server.
HEARD = []       # The same, with when.
PLAYS = []       # Track ids, newest last.
STARRED = {"album:album-key:2", "song:song-key:1-2"}
PLAYLISTS = [("mix", "Road trip", 1766000000000, ["1-0", "5-0", None, "2-1", "3-3", "1-2"]),
             ("focus", "Focus", 1766400000000, [f"{n}-0" for n in range(5, 45)])]
FLOWS = [("weekly", "Weekly discovery", ["9-0", "10-0", "11-0"]), ("finds", "Fresh finds", ["12-0", "13-0", "14-0", "15-0", "16-0"])]
FETCHED = {}             # When the missing tracks of a Flow were asked for.
EXCLUDED = []    # Kept out of the taste profile. /api/mock/taste shows it, with each play's list, and ?is=broken refuses changes.
HEARD_FROM = []
REFUSED = []             # Statuses for the next plays that are reported. /api/mock/plays?refuse=400,429 sets them, and shows what was heard.
TASTE_BROKEN = [False]
NO_SOURCE = [False]      # /api/mock/source?is=none refuses downloads.


FIRST_PLAYLISTS = [(i, n, u, list(t)) for i, n, u, t in PLAYLISTS]


# Music outside the library. Name, genre, and releases as title, kind, date.
CATALOG = {
    "Paper Lanterns": ("Dream pop", [("Slow Weather", "Album", "2019-03-08"), ("Hollow Moon", "Album", "2022-10-14"), ("Lamplight", "EP", "2016-05-20"),
                                     ("Next Year's Record", "Album", "2027-02-19"), ("Tinder", "Single", "2022-08-01")]),
    "Cold Harbor": ("Electronic", [("Signal Fires", "Album", "2026-11-20"), ("Broken Signal", "Album", "2018-01-26"), ("Needs a Look", "EP", "2014-09-09")]),
    "The Long Field": ("Folk", [("Hedgerow", "Album", "2011-04-04"), ("Stone and Straw", "Album", "2015-06-12")]),
    "Night Ferry": ("Jazz", [("Crossings", "Album", "2004-02-17"), ("Live at the Pier", "Album", "2008-07-01")]),
    "Glass Arcade": ("Synth-pop", [("Coin Slot", "Album", "2021-09-03")]),
    "Ada Voss": ("Singer-songwriter", [("Kitchen Songs", "Album", "2026-12-04")]),
    "Low Tide": ("Ambient", [("Estuary", "Album", "1998-01-01")]),
}
SONGS = ["Opening", "A Longer Way Round", "Nobody Can Find This One", "Second Wind", "Interlude", "The Last Train Home"]
TOPICS = [("genre-dream-pop", "Dream pop"), ("genre-electronic", "Electronic"), ("genre-jazz", "Jazz"), ("genre-folk", "Folk")]
MOODS = [("mood-focus", "Focus"), ("mood-late-night", "Late night"), ("mood-sunday", "Sunday morning")]
OWNED = len(ALBUMS)       # Anything after these was added while running.
ADDED = {}                # Album mbid to its download.
FOLLOWED, SAVED = set(), {}
PAUSED = {"since": None}  # When downloads were paused.
REVIEWED = {}             # Track ids that were reviewed, to when.
LEAKS = []                # Requests that carried the session to another server.
WAIT, STEP = 4, 2.5       # Seconds before a download starts, then for each song.


def mbid(*names):
    return str(uuid.uuid5(uuid.NAMESPACE_URL, "/".join(names)))


def catalog_albums():
    return {mbid(a, t): (a, t, kind, date) for a, (_, releases) in CATALOG.items() for t, kind, date in releases}


def library_mbids():
    return {mbid(a[1], a[0]): i for i, a in enumerate(ALBUMS)}


def start_download(album):
    artist, title, _, date = catalog_albums()[album]
    if album not in ADDED:
        if artist not in ARTISTS:
            ARTISTS.append(artist)
        ALBUMS.append((title, artist, date[:4], [None] * len(SONGS)))
        ADDED[album] = {"index": len(ALBUMS) - 1}
    ADDED[album] |= {"start": time.time(), "cancelled": False}


def refresh():
    """Moves every download along, one song at a time."""
    for album, job in ADDED.items():
        title = ALBUMS[job["index"]][0]
        songs = ALBUMS[job["index"]][3]
        if job["cancelled"] or title in ("Broken Signal", "Next Year's Record"):
            continue
        done = max(0, int((downloading_until() - job["start"] - WAIT) / STEP))
        for i in range(min(done, len(songs))):
            if songs[i] is None and is_stuck(job, i) is False:
                songs[i] = (44100, 16, 30, "flac")
                job.setdefault("added", {})[i] = time.time()


def downloading_until():
    return PAUSED["since"] or time.time()


def is_stuck(job, i):
    """The last two tracks of one album wait for a review."""
    if ALBUMS[job["index"]][0] != "Needs a Look" or i < 4:
        return False
    return time.time() < REVIEWED.get(f"{job['index']}-{i}", math.inf)


def track_jobs():
    """Every download, as Activity shows it."""
    now, items = downloading_until(), []
    for album, job in ADDED.items():
        title, artist, _, songs = ALBUMS[job["index"]]
        if title == "Next Year's Record":
            continue
        reached = (now - job["start"] - WAIT) / STEP
        for i, name in enumerate(SONGS):
            stuck, progress, subtitle = is_stuck(job, i), None, artist
            job_id = f"{job['index']}-{i}"
            if songs[i]: status, label = "completed", "Downloaded"
            elif job["cancelled"]: status, label = "cancelled", "Cancelled"
            elif title == "Broken Signal" and reached > 1: status, label, subtitle = "failed", "Not found", "No download source had this track."
            elif stuck and job_id in REVIEWED: status, label = "processing", "Searching"
            elif stuck and reached >= i:
                status, label, subtitle = "blocked", "Review", "blocked-duration-mismatch:actualDurationMs=258000,expectedDurationMs=241000" if i == 4 else "blocked-title-mismatch"
            elif i <= reached < i + 1: status, label, progress = "processing", "Downloading", int((reached - i) * 100)
            else: status, label = "pending", "Queued"
            stamp = job.get("added", {}).get(i) or job["start"]
            items.append({"id": f"aurral-track_download-{job_id}", "source": "aurral", "type": "activity", "title": f"{label} {name}", "subtitle": subtitle, "status": status,
                          "statusLabel": label, "requestedAt": time.strftime("%Y-%m-%dT%H:%M:%S.000Z", time.gmtime(stamp)), "kind": "track_download", "jobId": job_id,
                          "trackName": name, "artistName": artist, "albumName": title, "albumMbid": album, "libraryAlbumId": str(job["index"] + 1),
                          "requestedBy": {"id": 1, "username": "demo"}, "sourceFilename": f"{i + 1:02} - {name} (extended).flac" if status == "blocked" else None, "upgrade": None,
                          "cause": {"kind": "monitoring" if mbid(artist) in FOLLOWED else "request", "name": None, "syncedFrom": None}, "progress": progress, "jobRemoved": False,
                          "canControl": True, "canReview": status == "blocked", "group": f"request:{album}", "stamp": stamp})
    return items


ACTIVE = ("pending", "processing")


def album_status(album):
    job = ADDED[album]
    title, _, _, songs = ALBUMS[job["index"]]
    done, waited = sum(map(bool, songs)), time.time() - job["start"]
    message = None
    if done == len(songs): state = "complete"
    elif job["cancelled"]: state = "cancelled"
    elif title == "Next Year's Record": state = "unreleased"
    elif any(j["status"] == "blocked" for j in track_jobs() if j["albumMbid"] == album) and not any(j["status"] in ACTIVE for j in track_jobs() if j["albumMbid"] == album):
        state, message = "blocked", "Some tracks need review before they can be added to the library."
    elif waited < WAIT: state = "queued"
    elif title == "Broken Signal" and waited > WAIT + STEP: state, message = "failed", "No download source could provide the missing tracks."
    else: state = "downloading"
    return {"libraryId": str(job["index"] + 1), "status": state, "counts": {"total": len(songs), "available": done},
            "recovery": message and {"code": "x", "message": message, "action": "x"}, "canCancel": state in ("queued", "downloading")}


def artist_card(name):
    return {"id": mbid(name), "navigateTo": mbid(name), "name": name, "image": f"/api/artists/{mbid(name)}/image", "tags": [CATALOG[name][0]],
            "matchedTags": [CATALOG[name][0]], "inLibrary": name in ARTISTS}


def release_group(artist, title, kind, date):
    return {"id": mbid(artist, title), "title": title, "first-release-date": date, "primary-type": kind, "secondary-types": [],
            "coverUrl": None, "artist-credit": [{"name": artist, "artist": {"id": mbid(artist), "name": artist}}]}


def catalog_song(artist, title, song, name="trackName"):
    return {name: song, "artistName": artist, "albumName": title, "durationMs": 241000, "artworkUrl": None, "preview_url": None, "deezerAlbumId": None,
            "artistMbid": mbid(artist), "albumMbid": mbid(artist, title), "trackMbid": mbid(artist, title, song), "owned": None}


# Provider, id, name, description, songs: a library track id, or an artist outside it.
BROWSE = [("mix", "on-repeat", "On Repeat", "Songs you've played most this month", ["1-0", "2-0", "3-3", "5-0"]),
          ("mix", "rediscover", "Rediscover", "Old favorites", ["9-0", "12-0"]),
          ("mix", "blend:a/b", "Sunday Blend", None, ["20-0", "21-0"]),
          ("discovery", "new-to-you", "New to You", "Top songs from artists you might like", list(CATALOG)),
          ("discovery", "dream-pop-essentials", "Dream Pop Essentials", None, ["Paper Lanterns", "7-0", "Glass Arcade"]),
          ("discovery", "deep-focus", "Deep Focus", "Quiet, and mostly without words", ["Low Tide", "Cold Harbor", "8-0"]),
          ("deezer", "3155776842", "Top Worldwide", None, ["Glass Arcade", "Ada Voss", "Cold Harbor"])]


def browse_card(entry):
    provider, i, name, about, tracks = entry
    return {"provider": provider, "id": i, "name": name, "description": about, "curator": "Aurral", "trackCount": len(tracks),
            "artworkUrl": f"/api/discover/playlists/{provider}/{quote(i, safe='')}/cover?v=1"}


def browse_tracks(entry):
    rows = []
    for t in entry[4]:
        if t in CATALOG:
            rows.append(catalog_song(t, CATALOG[t][1][0][0], SONGS[0]))
        else:
            q = queue_track(t)
            rows.append({"trackName": q["title"], "artistName": q["artist"], "albumName": q["album"], "durationMs": q["durationMs"], "artworkUrl": q["artworkUrl"], "owned": q})
    return rows


def samples(album, index):
    """One continuous tone per album, so a gap or click between tracks is audible."""
    tracks = ALBUMS[album][3]
    rate, depth, seconds, _ = tracks[index]
    start = sum(t[2] for t in tracks[:index] if t)
    hz = 220 + 55 * (album % 8)
    peak = 0.05 * (2 ** (depth - 1))
    return rate, depth, (int(peak * math.sin(2 * math.pi * hz * (start + i / rate))) for i in range(rate * seconds))


MAKING = threading.Lock()


def audio(album, index, kind):
    # Two requests for the same song mustn't write the same file.
    with MAKING:
        return made_audio(album, index, kind)


def made_audio(album, index, kind):
    path = WORK / f"{album if album < 4 else f'{ALBUMS[album][3][index][2]}s'}-{index}.{kind}"
    if not path.exists():
        rate, depth, values = samples(album, index)
        wav = path.with_suffix(f".{kind}.wav")
        with wave.open(str(wav), "wb") as out:
            out.setnchannels(2), out.setsampwidth(depth // 8), out.setframerate(rate)
            width = depth // 8
            # A little to the left, so it isn't mono.
            out.writeframes(b"".join(v.to_bytes(width, "little", signed=True) + int(v * 0.6).to_bytes(width, "little", signed=True) for v in values))
        container, codec = {"flac": ("flac", "flac"), "mp4": ("mp4f", "flac"), "m4a": ("m4af", "aac")}[kind]
        part = path.with_suffix(f".part.{kind}")
        subprocess.run(["afconvert", "-f", container, "-d", codec, str(wav), str(part)], check=True)
        wav.unlink()
        part.rename(path)
    return path


def cover(album, side=600):
    """Two-colour circles, different for each album or name."""
    seed = zlib.crc32((album if isinstance(album, str) else ALBUMS[album][0]).encode())
    # Another server can have other pictures at the same addresses.
    if os.environ.get("RED"): seed = 0x00007F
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
    return {"id": i + 1, "title": title, "albumArtist": artist, "releaseDate": year + (time.strftime("-%m-%d") if i in (30, 55, 82) else "-01-01"),
            "artistId": ARTISTS.index(artist) + 1, "identityKey": f"album-key:{i + 1}", "releaseGroupMbid": mbid(artist, title),
            "userFavorite": f"album:album-key:{i + 1}" in STARRED,
            "coverUrl": f"/api/library/albums/{i + 1}/cover?v=1"}


def artist_row(i):
    albums = [a for a in ALBUMS if a[1] == ARTISTS[i]]
    return {"id": i + 1, "name": ARTISTS[i], "identityKey": f"artist-key:{i + 1}", "mbid": mbid(ARTISTS[i]), "albumCount": len(albums),
            "trackCount": sum(len(a[3]) for a in albums), "userFavorite": f"artist:artist-key:{i + 1}" in STARRED,
            "coverUrl": f"/api/library/artists/{i + 1}/cover?v=1"}


def song_title(album, i):
    spec = ALBUMS[album][3][i]
    if album >= OWNED:
        return SONGS[i]
    if ALBUMS[album][0] == "Seasons":
        return WEATHER[i]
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


def album_rows():
    """Newest first. Albums still waiting for their first song aren't listed."""
    return [album_row(i) for i in [*range(len(ALBUMS) - 1, OWNED - 1, -1), *range(OWNED)] if any(ALBUMS[i][3])]


def has_status(album, status):
    if status == "missing": return not COMPLETE[0] and None in ALBUMS[album][3]
    return (album % 3 == 0) == (status == "monitored")


def ordered(rows, sort, direction, name, artist, plays):
    """The server's sorts. Rows start out newest first."""
    if sort == "name": rows = sorted(rows, key=lambda r: name(r).lower())
    if sort == "artist": rows = sorted(rows, key=lambda r: artist(r).lower())
    if sort == "plays": rows = sorted(rows, key=lambda r: -plays(r)[0])
    if sort == "played": rows = sorted(rows, key=lambda r: -plays(r)[1])
    if sort == "released": rows = sorted(rows, key=lambda r: r.get("releaseDate") or "", reverse=True)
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
    return {"id": f"{album + 1}-{i}", "title": song_title(album, i), "artistName": ALBUMS[album][1], "metadata": {"genres": ["Rock"]},
            "mbid": mbid(ALBUMS[album][1], ALBUMS[album][0], song_title(album, i)), "albums": [{"albumId": album + 1, "discNumber": 1, "trackNumber": i + 1}], "files": files}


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
    "144-0": {"synced": True, "lines": [{"start": 1000 + n * 4000, "value": f"A test line about the weather, number {n + 1}"} for n in range(28)]},
    "2-0": {"synced": False, "lines": [{"value": v} for verse in range(1, 8) for v in
            (f"Verse {verse} of lyrics without timings", "Every line has the same weight", "Because nobody knows which is sung", "")]},
}


def flow_state(flow, n):
    """Fresh finds has two tracks that were never downloaded, until they're asked for."""
    if flow != "finds" or n not in (2, 4): return "done"
    if flow not in FETCHED: return "saved"
    gone = time.time() - FETCHED[flow] - 1 - (4 if n == 4 else 0)
    return "saved" if time.time() - FETCHED[flow] < 1 else "pending" if gone < 0 else "downloading" if gone < 4 else "done"


def playlist_entries(tracks):
    """What each place in a playlist is called. It stays the same when others move."""
    return [f"job-{tracks[:n].count(track)}-{track or 'wanted'}" for n, track in enumerate(tracks)]


def words(track):
    """Made-up words for some of the filler, timed to its half minute."""
    album = int(track.split("-")[0]) if track else 0
    if not 60 <= album < 140: return None
    lines = ["Down the {} road at night", "Counting every {} light", "Someone left the {} on", "Now the {} days are gone", "Tell me what the {} knows", "Where the quiet {} goes", "I was only {} then", "Never {} again", "Hold the {} close to me", "Out beyond the {} sea"]
    return {"synced": True, "lines": [{"start": 1000 + n * 2600, "value": line.format(WORDS[(album + n * 7) % 26].lower())} for n, line in enumerate(lines)]}


def person(span):
    """Made-up listening, more of it over a longer time."""
    more, pick = {"30d": 1, "6m": 6, "all": 31}[span], random.Random(3)
    week = [int(more * max(0, pick.gauss(9 if (day < 5 and 17 <= hour < 23) or (day >= 5 and 9 <= hour < 24) else 3 if 7 <= hour < 17 else 0, 2))) for day in range(7) for hour in range(24)]
    names = list(CATALOG)
    stats = {"plays": sum(week), "minutes": sum(week) * 3.8, "artists": 48 * more, "hours": [0] * 24, "uniqueTracks": 260 * more, "streakDays": 9 + more, "albumPlayRate": 0.4, "heatmap": week,
             "genres": [{"key": n, "name": n, "share": s} for n, s in (("indie rock", 0.31), ("dream pop", 0.22), ("jazz", 0.14), ("ambient", 0.09), ("soul", 0.05))],
             "decades": [{"decade": d, "share": s} for d, s in ((1970, 0.08), (1980, 0.14), (1990, 0.31), (2000, 0.12), (2010, 0.2), (2020, 0.15))]}
    if span != "all": stats["discoveryRate"] = 0.18
    return {"id": 1, "username": "demo", "playlists": [], "topPlays": {
        "artists": [{"name": n, "plays": more * (60 - i * 7), "mbid": mbid(n), "artworkUrl": f"/api/library/artists/{i + 1}/cover"} for i, n in enumerate(names)],
        "albums": [{"title": CATALOG[n][1][0][0], "artist": n, "plays": more * (44 - i * 5), "mbid": mbid(n, CATALOG[n][1][0][0]), "artworkUrl": f"/api/library/albums/{i + 9}/cover"} for i, n in enumerate(names)],
        "tracks": [{"title": q["title"], "artist": q["artist"], "plays": more * (20 - i), "mbid": None, "albumMbid": None, "owned": q if i != 2 else None} for i, q in enumerate(all_songs()[20:28])], "stats": stats}}


def wrapped():
    """A made-up year. Fixed, so pictures of it can be compared."""
    pick, colors = random.Random(7), ["#E4572E", "#17255A", "#F5E2C8", "#2E6F57", "#D81E5B", "#F3A712", "#5B2A86", "#0B4F6C"]
    def entry(n, name, artist, album, i, plays, **more):
        return {"key": f"{name}-{n}", "name": name, "artist": artist, "album": album, "plays": plays, "minutes": plays * 3.8, "firstPlayedAt": 1773000000000 + n * 9e8, "artwork": f"/api/library/albums/{i + 1}/cover",
                "color": colors[n % len(colors)], "preview": None, "beats": None, "libraryTrackId": None, "libraryAlbumId": None, **more}
    songs = [entry(n, name, artist, "Seamless", n + 4, 212 - n * 23, libraryTrackId=f"1-{n % 3}", libraryAlbumId=1) for n, (name, artist) in enumerate(
        [("Harbor Lights", "Low Tide"), ("Paper Moon Over Tulsa", "The Hedgerows"), ("Glass Elevator", "Mira Solène"), ("Slow Dissolve", "Low Tide"), ("Northbound", "Ash & Ember")])]
    artists = [entry(n, name, name, None, n + 9, 940 - n * 160) for n, name in enumerate(["Low Tide", "The Hedgerows", "Mira Solène", "Ash & Ember", "Quiet Machines"])]
    albums = [entry(n, name, artist, name, n + 4, 512 - n * 90, songs=11) for n, (name, artist) in enumerate([("Tidal Memory (Deluxe Edition)", "Low Tide"), ("Hedgerow", "The Hedgerows")])]
    months = [{"month": f"2026-{n + 1:02}", "plays": p, "topArtist": {"name": "Low Tide", "artist": "Low Tide", "plays": 90}} for n, p in enumerate([310, 280, 420, 390, 510, 640, 880, 720, 460, 530, 610, 240])]
    return {"year": 2026, "preview": False, "building": False, "bannerHidden": False, "error": None, "summary": {
        "version": 4, "year": 2026, "timeZone": "UTC", "totalPlays": 5990, "minutes": 22762, "uniqueArtists": 214, "uniqueSongs": 1386, "uniqueAlbums": 171, "activeDays": 301,
        "longestStreak": {"days": 47, "start": "2026-06-14", "end": "2026-07-30"}, "topArtists": artists, "topSongs": songs, "topAlbums": albums,
        "topGenres": [{"name": n, "plays": p} for n, p in (("indie rock", 1890), ("dream pop", 1100), ("jazz", 720), ("ambient", 540), ("soul", 310))],
        "busiestDay": {"date": "2026-07-18", "plays": 94, "topSong": {"name": "Harbor Lights", "artist": "Low Tide", "plays": 9}}, "months": months,
        "hours": [90, 40, 12, 5, 3, 8, 60, 180, 310, 340, 300, 280, 260, 270, 300, 330, 380, 450, 520, 610, 560, 420, 300, 160], "calendar": [pick.randint(0, 1) for _ in range(358)], "sources": []}}


class Connect:
    """Passes Aurral Connect's messages along, as the real server does. "Aurral
    on Mac" is always there: a pretend device with a queue that does as it's told."""

    def __init__(self):
        self.lock, self.clients, self.log, self.saved = threading.RLock(), {}, [], {}
        self.reset()

    def reset(self):
        self.mac = {"hello": {"writerId": "Aurral on Mac 0a1b2c3d", "name": "Aurral on Mac", "kind": "desktop", "canSetVolume": True, "outputLabel": "Studio Display"},
                    "queue": [self.track(q, f"mac-{n}") for n, q in enumerate(all_songs()[:12])], "index": 2, "at": time.time(),
                    "position": 0, "playing": True, "volume": 0.6, "revision": 1, "shuffle": False, "repeat": "off", "autoplay": True}
        self.saved = {}

    @staticmethod
    def track(q, entry):
        return {"entryId": entry, "id": q["id"], "title": q["title"], "artist": q["artist"], "album": q["album"], "src": q["streamPath"],
                "artwork": q["artworkUrl"] and q["artworkUrl"].removeprefix("/api"), "artworkSource": "album", "streamFormat": q["streamFormat"], "durationMs": q["durationMs"], "recordHistory": True,
                "libraryTrackId": q["libraryTrackId"], "libraryAlbumId": q["libraryAlbumId"], "libraryArtistId": q["libraryArtistId"]}

    def position(self):
        m = self.mac
        return m["position"] + (time.time() - m["at"] if m["playing"] else 0)

    def move(self, index=None, position=0, playing=None):
        m = self.mac
        m["position"], m["at"] = position, time.time()
        if index is not None: m["index"] = max(0, min(index, len(m["queue"]) - 1))
        if playing is not None: m["playing"] = playing

    def state(self):
        m = self.mac
        now = m["queue"][m["index"]] if m["queue"] else None
        return {"revision": m["revision"], "queueIncluded": True, "windowStart": 0, "queue": m["queue"], "playbackOrder": list(range(len(m["queue"]))),
                "currentIndex": m["index"] if now else -1, "currentTrack": now, "source": None, "isPlaying": m["playing"], "isStarting": False, "isLoading": False,
                "position": self.position(), "duration": (now["durationMs"] or 0) / 1000 if now else 0, "volume": m["volume"], "muted": False, "canSetVolume": True,
                "isShuffleEnabled": m["shuffle"], "repeatMode": m["repeat"], "autoplayEnabled": m["autoplay"], "outputLabel": "Studio Display", "playbackError": None,
                "updatedAt": int(time.time() * 1000)}

    def roster(self):
        def row(id, hello, state):
            now = state and state.get("currentTrack")
            return {"clientId": id, **{k: hello[k] for k in ("writerId", "name", "kind", "canSetVolume")}, "outputLabel": (state or hello)["outputLabel"],
                    "hasQueue": bool(now), "isPlaying": bool(state and state["isPlaying"]), "trackTitle": now and now["title"], "trackArtist": now and now["artist"]}
        # The Mac is demo's. Nobody sees anybody else's devices.
        for id, client in list(self.clients.items()):
            rows = [row("ws_mac", self.mac["hello"], self.state())] if client["user"] == TOKEN else []
            rows += [row(i, c["hello"], c["state"]) for i, c in self.clients.items() if c["hello"] and c["user"] == client["user"]]
            self.tell(id, {"type": "player_roster", "selfClientId": id, "devices": rows})

    def tell(self, id, message, channel="player-connect"):
        if client := self.clients.get(id):
            client["send"](json.dumps({"channel": channel, "timestamp": int(time.time() * 1000), **message}))

    def changed(self):
        for id, client in self.clients.items():
            if client["attached"] == "ws_mac": self.tell(id, {"type": "player_state", "fromClientId": "ws_mac", "state": self.state()})
        self.roster()

    def receive(self, id, message):
        with self.lock:
            me, kind = self.clients[id], message["type"]
            self.log.append(message)
            del self.log[:-5000]
            if kind == "player_hello":
                me["hello"] = message
                self.roster()
            elif kind == "player_state":
                old, me["state"] = me["state"], message["state"]
                if not me["state"]["queueIncluded"] and old: me["state"] = {**old, **me["state"]}
                self.roster()
            elif kind == "player_attach":
                me["attached"] = message["targetClientId"]
                if me["attached"] == "ws_mac": self.tell(id, {"type": "player_state", "fromClientId": "ws_mac", "state": self.state()})
            elif kind == "player_command":
                outcome = self.mac_does(message["command"]) if message["targetClientId"] == "ws_mac" else {"ok": False, "error": "Target device is offline"}
                self.tell(id, {"type": "player_command_result", "requestId": message["requestId"], "fromClientId": "ws_mac", **outcome})
                self.changed()

    def mac_does(self, c):
        m, kind = self.mac, c["type"]
        print("mac:", kind, flush=True)
        if kind in ("toggle_play_pause", "play", "pause"):
            self.move(position=self.position(), playing={"play": True, "pause": False}.get(kind, not m["playing"]))
        elif kind == "next": self.move(m["index"] + 1)
        elif kind == "previous": self.move(m["index"] - (self.position() < 3))
        elif kind == "seek": self.move(position=c["position"])
        elif kind == "set_volume": m["volume"] = c["volume"]
        elif kind == "set_autoplay": m["autoplay"] = c["enabled"]
        elif kind == "toggle_shuffle": m["shuffle"] = not m["shuffle"]
        elif kind == "toggle_repeat": m["repeat"] = {"off": "all", "all": "one", "one": "off"}[m["repeat"]]
        elif kind == "skip_to": self.move(c["playbackIndex"], playing=True)
        elif kind in ("remove_entry", "reorder_upcoming", "clear_upcoming") and (c["revision"] != m["revision"] or m.pop("refuses", False)):
            return {"ok": False, "error": "Queue changed on target device"}
        elif kind == "reorder_upcoming":
            place = {id: n for n, id in enumerate(c["entryIds"])}
            m["queue"] = m["queue"][:m["index"] + 1] + sorted(m["queue"][m["index"] + 1:], key=lambda t: place[t["entryId"]])
            m["revision"] += 1
        elif kind == "clear_upcoming":
            m["queue"] = m["queue"][:m["index"] + 1]
            m["revision"] += 1
        elif kind == "remove_entry":
            m["queue"] = [t for t in m["queue"] if t["entryId"] != c["entryId"]]
            m["revision"] += 1
        elif kind in ("queue_next", "add_to_queue"):
            at = m["index"] + 1 if kind == "queue_next" else len(m["queue"])
            m["queue"][at:at] = c["tracks"]
            m["revision"] += 1
        elif kind == "play_queue":
            m["queue"], m["revision"] = c["tracks"], m["revision"] + 1
            self.move(next((n for n, t in enumerate(c["tracks"]) if str(t["id"]) == str(c.get("startTrackId"))), 0), playing=True)
        elif kind == "transfer_in":
            shot = c["snapshot"]
            m["queue"], m["revision"] = [shot["queue"][i] for i in shot["playbackOrder"]], m["revision"] + 1
            self.move(shot["currentIndex"], shot["position"], shot["autoplay"])
        elif kind == "export_snapshot":
            state = self.state()
            self.move(position=state["position"], playing=False)
            return {"ok": True, "snapshot": {k: state[k] for k in ("queue", "playbackOrder", "currentIndex", "position", "isShuffleEnabled", "repeatMode", "source")} | {"autoplay": state["isPlaying"]}}
        else: return {"ok": False, "error": f"The pretend Mac can't {kind}"}
        return {"ok": True}

    def serve(self, handler, user):
        key = handler.headers["Sec-WebSocket-Key"] + "258EAFA5-E914-47DA-95CA-C5AB0DC85B11"
        handler.send_response(101)
        for name, value in ("Upgrade", "websocket"), ("Connection", "Upgrade"), ("Sec-WebSocket-Accept", base64.b64encode(hashlib.sha1(key.encode()).digest()).decode()):
            handler.send_header(name, value)
        handler.end_headers()
        handler.close_connection, id, writing = True, f"ws_{uuid.uuid4().hex[:8]}", threading.Lock()

        def send(data, code=1):
            data = data.encode() if isinstance(data, str) else data
            size = bytes([len(data)]) if len(data) < 126 else b"\x7e" + struct.pack(">H", len(data)) if len(data) < 65536 else b"\x7f" + struct.pack(">Q", len(data))
            try:
                with writing: handler.connection.sendall(bytes([0x80 | code]) + size + data)
            except OSError: pass

        with self.lock: self.clients[id] = {"send": send, "hello": None, "state": None, "attached": None, "user": user}
        send(json.dumps({"type": "connected", "clientId": id, "subscriptions": ["status"], "version": "mock"}))
        message = b""
        try:
            while True:
                first, second = handler.rfile.read(2)
                size = second & 127
                if size == 126: size = struct.unpack(">H", handler.rfile.read(2))[0]
                elif size == 127: size = struct.unpack(">Q", handler.rfile.read(8))[0]
                mask, data = handler.rfile.read(4), handler.rfile.read(size)
                data = (int.from_bytes(data, "big") ^ int.from_bytes((mask * (size // 4 + 1))[:size], "big")).to_bytes(size, "big") if size else b""
                if first & 15 == 8: break
                if first & 15 == 9: send(data, 10)
                if first & 15 > 2: continue
                message += data
                if first & 128:
                    parsed, message = json.loads(message), b""
                    if parsed["type"].startswith("player_"): self.receive(id, parsed)
        except (ValueError, OSError, struct.error): pass
        with self.lock:
            del self.clients[id]
            self.roster()


CONNECT = Connect()


GENRES = [("indie rock", 41), ("dream pop", 28), ("jazz", 19), ("ambient", 14), ("soul", 9), ("singer-songwriter", 6)]


def synced(playlist):
    """Where a playlist that was synced from Discover came from."""
    entry = next((b for b in BROWSE if SAVED.get(b[1]) == playlist), None)
    return {"importSource": {"provider": {"deezer": "deezer-playlist"}.get(entry[0], f"aurral-{entry[0]}"), "externalId": entry[1], "syncEnabled": True}} if entry else {}


class Handler(BaseHTTPRequestHandler):
    protocol_version = "HTTP/1.1"
    mode = "ok"

    def log_message(self, form, *args):
        print(re.sub(r"token=[^& ]+", "token=…", form % args), flush=True)

    def reply(self, status, body, kind="application/json"):
        data = body if isinstance(body, bytes) else json.dumps(body).encode()
        self.send_response(status)
        self.send_header("Content-Type", kind)
        self.send_header("Content-Length", str(len(data)))
        self.end_headers()
        self.wfile.write(data)

    def stars(self, query={}):
        """What each person likes. Lists only mark demo's."""
        who = self.person(query)
        return STARRED if who == TOKEN else STARS.setdefault(who, set())

    def person(self, query={}):
        """The session a request came with, if it's still good."""
        token = (self.headers.get("Authorization") or "").removeprefix("Bearer ") or query.get("token")
        return token if token in PEOPLE and token not in ENDED else None

    def do_POST(self):
        body = self.rfile.read(int(self.headers.get("Content-Length") or 0))
        if self.path == "/api/auth/login":
            asked = json.loads(body)
            for token, (id, name) in PEOPLE.items():
                if asked == {"username": name, "password": name}:
                    ENDED.discard(token)
                    return self.reply(200, {"token": token, "expiresAt": 4102444800000, "user": {"id": id, "username": name, "role": "user", "permissions": {}}})
            return self.reply(401, {"error": "Invalid username or password"})
        path = self.path.removeprefix("/api")
        if NOTES and path.startswith("/mock/beats?launch="):
            with open(Path(NOTES, f"app-{int(path.partition('=')[2])}.jsonl"), "ab") as notes:
                notes.write(body)
            return self.reply(200, {})
        if not self.person():
            return self.reply(401, {"error": "Unauthorized"})
        # Demo's never ends this way, as so many tests share it.
        if path == "/auth/logout":
            if self.person() != TOKEN: ENDED.add(self.person())
            return self.reply(200, {"success": True})
        body = json.loads(body or b"{}")
        refresh()
        if (found := self.adding(path, body)) is not None:
            return self.reply(*found)
        if path == "/library/tracks/queue":
            return self.queue(body)
        if self.command == "PUT" and (match := re.fullmatch(r"/playlists/static-playlists/([\w-]+)(/track-order)?", path)):
            return self.edit_playlist(match[1], match[2], body)
        if match := re.fullmatch(r"/playlists/static-playlists(?:/([\w-]+)/tracks)?", path):
            tracks = [t["libraryTrackId"] for t in body["tracks"]]
            if not match[1]: PLAYLISTS.append((f"made-{len(PLAYLISTS)}", body["name"], int(time.time() * 1000), tracks))
            elif found := next((p for p in PLAYLISTS if p[0] == match[1]), None): found[3].extend(tracks)
            else: return self.reply(404, {"error": "Playlist not found"})
            return self.reply(200, {"success": True})
        if path == "/wrapped/playlist":
            return self.reply(201, {"id": "wrapped", "trackCount": 5, "missingCount": 0})
        if path == "/play-queue":
            time.sleep(SLOWLY.get("queue", 0))
            known = {q["streamPath"]: q for q in all_songs()}
            tracks = [known[p] for p in body["streamPaths"] if p in known]
            now = body["streamPaths"][body["current"]]
            CONNECT.saved[self.person()] = {"changed": int(time.time() * 1000), "changedBy": body["device"], "tracks": tracks, "currentIndex": next((n for n, t in enumerate(tracks) if t["streamPath"] == now), 0), "positionMs": body["positionMs"]}
            return self.reply(200, {"changed": CONNECT.saved[self.person()]["changed"]})
        if path == "/library/favorites":
            (self.stars().update if body["starred"] else self.stars().difference_update)(body["ids"]); HEARTS.append([PEOPLE[self.person()][1], body["ids"], body["starred"]])
            return self.reply(200, {"changedIds": body["ids"]})
        if path == "/play-events/taste-exclusions" and self.command == "PUT":
            if TASTE_BROKEN[0]: return self.reply(500, {"error": "Not now"})
            if body["key"] in EXCLUDED: EXCLUDED.remove(body["key"])
            if body["excluded"]: EXCLUDED.append(body["key"])
            return self.reply(204, b"")
        if path == "/play-events/now-playing":
            print("now playing", body["title"], flush=True)
            return self.reply(202, b"")
        if path == "/play-events":
            if REFUSED: return self.reply(REFUSED.pop(0), {"error": "Not this time"})
            print("played", body["title"], flush=True)
            PLAYS.append(body["trackId"])
            HEARD.append((body["trackId"], body["playedAt"]))
            HEARD_FROM.append([body["title"], body.get("playlistKey")])
            HEARD_BY.append([body["title"], PEOPLE[self.person()][1]])
            return self.reply(201, {"event": body})
        self.reply(200, {"success": True})

    do_PUT = do_POST

    def do_DELETE(self):
        self.rfile.read(int(self.headers.get("Content-Length") or 0))
        if not self.person():
            return self.reply(401, {"error": "Unauthorized"})
        match = re.fullmatch(r"/api/playlists/static-playlists/([\w-]+)(?:/tracks/([\w-]+))?", self.path)
        found = match and next((p for p in PLAYLISTS if p[0] == match[1]), None)
        if not found:
            return self.reply(404, {"error": "Playlist not found"})
        if not match[2]:
            PLAYLISTS.remove(found)
        elif match[2] in (entries := playlist_entries(found[3])):
            del found[3][entries.index(match[2])]
        else:
            return self.reply(404, {"error": "Track not found"})
        self.reply(200, {"success": True})

    def edit_playlist(self, id, order, body):
        at = next((n for n, p in enumerate(PLAYLISTS) if p[0] == id), None)
        if at is None:
            return self.reply(404, {"error": "Playlist not found"})
        i, name, updated, tracks = PLAYLISTS[at]
        if order:
            entries = playlist_entries(tracks)
            tracks[:] = [tracks[entries.index(e)] for e in body["jobIds"]]
        else:
            if not body["name"].strip():
                return self.reply(400, {"error": "name is required"})
            PLAYLISTS[at] = (i, body["name"], int(time.time() * 1000), tracks)
        self.reply(200, {"success": True})

    def adding(self, path, body):
        """Everything that adds music. Nil when the path is something else."""
        if path == "/mock/reset":
            del ALBUMS[OWNED:]
            ARTISTS[:] = sorted({a[1] for a in ALBUMS})
            PLAYLISTS[:] = [(i, n, u, list(t)) for i, n, u, t in FIRST_PLAYLISTS]
            ADDED.clear(), FOLLOWED.clear(), SAVED.clear(), REVIEWED.clear()
            PAUSED["since"] = None
            CONNECT.reset()
            COMPLETE[0] = False
            DELAY[0] = 0
            NO_RADIO[0] = 0
            FETCHED.clear()
            NO_SOURCE[0] = TASTE_BROKEN[0] = False
            EXCLUDED.clear(), HEARD_FROM.clear(), REFUSED.clear()
            ENDED.clear(), SEEN.clear(), HEARD_BY.clear(), SLOWLY.clear(), HEARTS.clear(), STARS.clear()
            return 200, {}
        if path == "/library/albums/lookup/batch":
            known = library_mbids()
            found = {}
            for m in body.get("mbids", []):
                if m in known:
                    songs = ALBUMS[known[m]][3]
                    done = sum(map(bool, songs))
                    found[m] = {"inLibrary": True, "libraryAlbumId": str(known[m] + 1), "status": "available" if done == len(songs) else "partial",
                                "trackCount": len(songs), "trackFileCount": done}
            return 200, found
        if path == "/library/albums/request":
            if body["albumMbid"] not in catalog_albums() or body["artistMbid"] != mbid(body["artistName"]):
                return 400, {"error": "Unknown album"}
            print("requested", body["albumName"], flush=True)
            start_download(body["albumMbid"])
            return 201, {"success": True, "queued": True}
        if match := re.fullmatch(r"/library/albums/(\d+)/cancel", path):
            for job in ADDED.values():
                if job["index"] == int(match[1]) - 1: job["cancelled"] = True
            return 200, {"cancelledJobIds": [], "cleanupFailed": False}
        if match := re.fullmatch(r"/library/artists/([a-f0-9-]{36})(/monitoring/preview)?", path):
            name = next(n for n in CATALOG if mbid(n) == match[1])
            if not body["monitoring"]["monitored"]:
                FOLLOWED.discard(match[1])
                return 200, {"monitored": False}
            wanted = [r for r in CATALOG[name][1] if r[1] != "Single"]
            plan = {"monitored": True, "useDefault": True, "rules": {"newReleases": True, "catalog": "all", "types": ["album", "ep"]},
                    "monitoring": {"queued": not match[2], "topTracks": [], "releases": [
                        {"id": mbid(name, t), "title": t, "type": kind.lower() if kind == "Album" else kind, "secondaryTypes": [], "releaseDate": date,
                         "existing": mbid(name, t) in ADDED} for t, kind, date in wanted]}}
            time.sleep(1.5 if match[2] else 0.5)
            if not match[2]:
                print("following", name, flush=True)
                FOLLOWED.add(match[1])
                if name not in ARTISTS: ARTISTS.append(name)
                for t, _, _ in wanted:
                    if mbid(name, t) not in ADDED: start_download(mbid(name, t))
            return 200, plan
        if path == "/library/radio":
            time.sleep(SLOWLY.get("radio", 0))
            if NO_RADIO[0]: return NO_RADIO[0], {"error": "Not now"}
            picks = [q for q in all_songs() if q["id"] not in body.get("exclude", []) and q["id"] not in body.get("trackIds", [])]
            print("radio like", len(body.get("trackIds", [])), "tracks and", len(body.get("artists", [])), "artists", flush=True)
            return 200, {"tracks": random.sample(picks, min(8, len(picks)))}
        if path == "/playlists/worker/settings":
            if body["paused"] and not PAUSED["since"]:
                PAUSED["since"] = time.time()
            elif not body["paused"] and PAUSED["since"]:
                for job in ADDED.values(): job["start"] += time.time() - PAUSED["since"]
                PAUSED["since"] = None
            return 200, {"success": True}
        if path == "/playlists/jobs/cancel":
            for j in track_jobs():
                if j["status"] in ACTIVE: ADDED[j["albumMbid"]]["cancelled"] = True
            return 200, {"cancelledJobIds": []}
        if path == "/playlists/jobs/retry?status=cancelled":
            for album, job in ADDED.items():
                if job["cancelled"]: start_download(album)
            return 200, {"retried": 1, "skipped": 0}
        if match := re.fullmatch(r"/playlists/flows/([\w-]+)/download", path):
            if NO_SOURCE[0]: return 409, {"error": "Set up a download source in Settings first.", "message": "Set up a download source in Settings first."}
            FETCHED.setdefault(match[1], time.time())
            return 200, {"success": True, "flowId": match[1], "queued": True, "operationId": 1}
        if match := re.fullmatch(r"/playlists/jobs/(\d+)-(\d+)/(cancel|retry|approve|deny)", path):
            album = next(m for m, job in ADDED.items() if job["index"] == int(match[1]))
            print(match[3], SONGS[int(match[2])], flush=True)
            if match[3] == "cancel": ADDED[album]["cancelled"] = True
            if match[3] == "retry": start_download(album)
            if match[3] in ("approve", "deny"): REVIEWED[f"{match[1]}-{match[2]}"] = time.time() + (6 if match[3] == "deny" else 0)
            return 200, {"success": True}
        if match := re.fullmatch(r"/discover/playlists/([^/]+)/([^/]+)/library", path):
            entry = next(b for b in BROWSE if b[0] == match[1] and b[1] == unquote(match[2]))
            if entry[1] not in SAVED:
                SAVED[entry[1]] = f"saved-{len(SAVED)}"
                PLAYLISTS.append((SAVED[entry[1]], entry[2], int(time.time() * 1000), [None if t in CATALOG else t for t in entry[4]]))
            return 200, {"playlistId": SAVED[entry[1]], "name": entry[2], "alreadyAdded": False}

    def discover(self, path, query):
        """Everything to do with music outside the library. Nil when the path is something else."""
        if path == "/requests/snapshot":
            jobs = track_jobs()
            return 200, {"queue": {"total": sum(j["status"] in ACTIVE for j in jobs), "items": []}, "review": {"total": sum(j["status"] == "blocked" for j in jobs), "items": []},
                         "added": [], "imports": None, "paused": bool(PAUSED["since"]), "analysis": None}
        if path == "/requests/controls":
            jobs = track_jobs()
            return 200, {"cancelable": sum(j["status"] in ACTIVE for j in jobs), "retryable": sum(j["status"] == "cancelled" for j in jobs), "paused": bool(PAUSED["since"])}
        if path == "/requests/groups":
            groups = {}
            for j in track_jobs(): groups.setdefault(j["group"], []).append(j)
            rows = []
            for key, jobs in groups.items():
                left = sum(j["status"] in ACTIVE for j in jobs)
                if left:
                    rows.append({"key": key, "title": jobs[0]["albumName"], "remaining": left, "added": sum(j["status"] == "completed" for j in jobs), "playlistId": None,
                                 "subtitle": jobs[0]["artistName"] + (" · Followed artist" if jobs[0]["cause"]["kind"] == "monitoring" else ""),
                                 "artistName": jobs[0]["artistName"], "albumMbid": jobs[0]["albumMbid"]})
            left = sum(flow_state("finds", n) in ("pending", "downloading") for n in (2, 4))
            if left: rows.append({"key": "playlist:finds", "title": "Fresh finds", "subtitle": "Flow", "remaining": left, "added": 2 - left, "playlistId": "finds", "artistName": None, "albumMbid": None})
            return 200, {"total": len(rows), "items": rows[:25]}
        if path == "/requests/items":
            jobs, view, start = track_jobs(), query["view"], int(query.get("offset", 0))
            if view == "review": jobs = [j for j in jobs if j["status"] == "blocked"]
            if view == "recent": jobs = sorted((j for j in jobs if j["status"] in ("completed", "failed", "cancelled")), key=lambda j: -j["stamp"])
            if view == "group": jobs = [j for j in jobs if j["group"] == query["group"] and j["status"] in (*ACTIVE, "completed")]
            return 200, {"total": len(jobs), "items": jobs[start:start + 25]}
        if path == "/auth/me":
            id, name = PEOPLE[self.person(query)]
            SEEN[name] = SEEN.get(name, 0) + 1
            return 200, {"user": {"id": id, "username": name, "role": "admin", "permissions": {
                "accessPlaylists": True, "accessFlows": True, "addArtist": True, "addAlbum": True, "changeMonitoring": True, "deleteAlbum": False}}, "expiresAt": None}
        if path == "/discover/home":
            fresh = sorted((c for c in catalog_albums().values() if c[3] > "2026"), key=lambda c: c[3])
            return 200, {"discover": {"recommendations": [artist_card(n) for n in CATALOG] + [{"id": None, "navigateTo": None, "name": "No Id", "image": None, "tags": []}]},
                         "status": {"isUpdating": False, "updateProgressMessage": None}, "recentReleases": [
                             {"id": mbid(a, t), "releaseGroupMbid": mbid(a, t), "artistName": a, "artistMbid": mbid(a), "title": t, "albumName": t,
                              "releaseDate": date, "albumType": kind, "coverUrl": f"/api/artists/release-group/{mbid(a, t)}/cover/image"} for a, t, kind, date in fresh]}
        if path == "/discover/favorites":
            return 200, {"keys": ["playlist:deezer:x"], "favorites": [{"kind": "artist", "id": mbid("Glass Arcade"), "name": "Glass Arcade"},
                         {"kind": "playlist", "provider": BROWSE[4][0], "id": BROWSE[4][1], "name": BROWSE[4][2], "trackCount": 40, "artworkUrl": None}]}
        if path == "/discover/playlists/made-for-you":
            return 200, {"mixes": [browse_card(b) for b in BROWSE if b[0] == "mix"], "discovery": [browse_card(BROWSE[3])], "canBridge": False}
        if path == "/discover/playlists/explore":
            topic = lambda t: {"id": t[0], "name": t[1], "image": None}
            chosen = query.get("category")
            cards = [browse_card(b) for b in BROWSE[4:6]]
            return 200, {"name": dict(TOPICS + MOODS).get(chosen, "Explore"), "forYou": [] if chosen else cards, "genres": [topic(t) for t in TOPICS],
                         "moods": [topic(t) for t in MOODS], "sections": [{"id": "essentials", "name": "Essentials", "total": 2, "playlists": cards},
                                                                          {"id": "none", "name": "Nothing here", "total": 0, "playlists": []}]}
        if path == "/discover/trending":
            return 200, {"region": "US", "songs": {"playlistId": BROWSE[6][1], "playlistName": BROWSE[6][2], "libraryPlaylistId": None, "items": browse_tracks(BROWSE[6])},
                         "albums": [{"key": "a", "name": "Coin Slot", "artistName": "Glass Arcade", "artworkUrl": None, "releaseDate": "2021-09-03",
                                     "mbid": mbid("Glass Arcade", "Coin Slot"), "artistMbid": None},
                                    {"key": "b", "name": "Unmatched", "artistName": "Who Knows", "artworkUrl": None, "releaseDate": None, "mbid": None, "artistMbid": None}],
                         "artists": [{"key": n, "name": n, "imageUrl": None, "fans": 1, "mbid": mbid(n)} for n in ("Glass Arcade", "Ada Voss")], "genres": []}
        if match := re.fullmatch(r"/discover/playlists/([^/]+)/([^/]+)(/cover)?", path):
            entry = next((b for b in BROWSE if b[0] == match[1] and b[1] == unquote(match[2])), None)
            if entry is None: return 404, {"error": "Failed to load playlist", "message": "Playlist not found"}
            if match[3]: return 200, cover(entry[2]), "image/png"
            return 200, browse_card(entry) | {"tracks": browse_tracks(entry), "libraryPlaylistId": SAVED.get(entry[1])}
        if path == "/search/unified":
            text = query["q"].lower()
            return 200, {"query": text, "status": "ok", "top": None, "labels": [],
                         "artists": [artist_card(n) | {"type": "artist"} for n in CATALOG if text in n.lower()],
                         "albums": [{"type": "album", "id": m, "title": t, "artistName": a, "artistMbid": mbid(a), "releaseDate": date, "primaryType": kind, "coverUrl": None,
                                     "inLibrary": m in ADDED} for m, (a, t, kind, date) in catalog_albums().items() if text in t.lower()],
                         "tracks": [{"title": s, "artistName": a, "albumTitle": t, "albumMbid": m, "artistMbid": mbid(a), "trackMbid": mbid(a, t, s), "durationMs": 241000,
                                     "coverUrl": None, "inLibrary": False} for m, (a, t, _, _) in catalog_albums().items() for s in SONGS if text in s.lower()][:12]}
        if path == "/library/downloads/state":
            busy = []
            for m, job in ADDED.items():
                if album_status(m)["status"] == "downloading":
                    title, artist, _, songs = ALBUMS[job["index"]]
                    busy.append({"mbid": None, "artistName": artist, "trackName": SONGS[sum(map(bool, songs))], "albumMbid": m, "albumName": title, "status": "downloading"})
            return 200, {"albums": [], "artists": [], "tracks": busy, "issues": []}
        if match := re.fullmatch(r"/library/albums/(\d+)/status", path):
            m = next((m for m, job in ADDED.items() if job["index"] == int(match[1]) - 1), None)
            return (200, album_status(m)) if m else (404, {"error": "Album was not found in the library"})
        if match := re.fullmatch(r"/library/lookup/([a-f0-9-]{36})", path):
            return 200, {"libraryArtistId": next((str(i + 1) for i, n in enumerate(ARTISTS) if mbid(n) == match[1]), None)}
        if match := re.fullmatch(r"/library/artists/([a-f0-9-]{36})/monitoring", path):
            return 200, {"added": match[1] in map(mbid, ARTISTS), "monitored": match[1] in FOLLOWED, "useDefault": True, "rules": None}
        if match := re.fullmatch(r"/artists/release-group/([a-f0-9-]{36})(/tracks|/cover/image)?", path):
            known = library_mbids()
            if match[1] in catalog_albums():
                artist, title, kind, date = catalog_albums()[match[1]]
                names = SONGS
            elif match[1] in known:
                title, artist, date, songs = ALBUMS[known[match[1]]]
                kind, names = "Album", [song_title(known[match[1]], i) for i in range(len(songs))]
            else:
                return 404, {"error": "Release not found"}
            if match[2] == "/cover/image": return 200, cover(title), "image/png"
            if match[2]:
                return 200, [{"id": mbid(artist, title, n), "mbid": mbid(artist, title, n), "title": n, "trackNumber": i + 1, "discNumber": 1, "length": 241000 if match[1] in catalog_albums() else 30000,
                              "credits": [{"name": artist}]} for i, n in enumerate(names)]
            person = lambda role, name: {"role": role, "artistId": mbid(name), "artistName": name, "attributes": []}
            return 200, release_group(artist, title, kind, date) | {
                "recordingCredits": {"a": [person("producer", "Night Ferry"), person("writer", artist), person("mix", "Cold Harbor")], "b": [person("producer", "Night Ferry"), person("co-producer", "Glass Arcade"), person("recording", "Cold Harbor")]},
                "recordingRelations": {"a": {"samples": [{"recordingId": "s", "title": "Old Harbor Bell", "artistId": None, "artistName": "The Long Field"}], "sampledBy": [], "remixOf": [], "isCover": False}}}
        if re.fullmatch(r"/artists/[a-f0-9-]{36}/shows|/discover/nearby-shows", path):
            show = lambda n, date, venue, city, region, miles: {"id": f"show-{n}", "artistNames": ["Paper Lanterns"], "date": date, "dateTime": None, "venueName": venue, "city": city, "region": region, "country": "US",
                                                                "url": f"https://example.com/tickets/{n}", "distance": miles, "near": n == 0}
            return 200, {"shows": [show(0, "2027-02-11", "The Lantern Room", "Springfield", "OR", 12), show(1, "2027-02-14", "Orpheum", "Fairview", "WA", 210), show(2, "2027-03-02", None, "Riverton", "ID", None)]}
        if match := re.fullmatch(r"/artists/([a-f0-9-]{36})(/image)?", path):
            name = next((n for n in [*CATALOG, *ARTISTS] if mbid(n) == match[1]), None)
            if name is None: return 404, {"error": "Not found"}
            if match[2]: return 200, cover(name), "image/png"
            releases = CATALOG.get(name, ("", []))[1]
            top = [(t, s) for t, _, _ in releases for s in SONGS[:3]][:5]
            return 200, {"id": match[1], "name": name, "images": [], "bio": f"{name} is a made-up band for testing. " + "They formed in a spare room, <b>argued about tempo</b> &amp; released more than anyone asked for.\n" * 9 + "<a href=\"https://example.com\">Read more on Last.fm</a>. User-contributed text.", "topTracks": [
                {"id": mbid(name, t, s), "title": s, "duration_ms": 241000, "album": t, "albumMbid": mbid(name, t), "trackMbid": mbid(name, t, s),
                 "artworkUrl": f"/api/artists/release-group/{mbid(name, t)}/cover/image", "preview_url": None} for t, s in top],
                "similar": [{"id": mbid(n), "name": n, "image": None, "match": 80} for n in CATALOG if n != name][:4],
                "release-groups": [release_group(name, *r) for r in releases]}

    def queue(self, body):
        rows = all_songs()
        if artist := body.get("artistId"):
            rows = [r for r in rows if str(r["libraryArtistId"]) == str(artist)]
        if body.get("favorite"):
            rows = [r for r in rows if f"song:song-key:{r['id']}" in STARRED]
        limit, skip = body.get("limit", 50), set(body.get("exclude") or [])
        # The rest of a long list is more songs too.
        if NO_RADIO[0] and (skip or body.get("offset")): return self.reply(NO_RADIO[0], {"error": "Not now"})
        if body.get("shuffle"):
            if ONLY: rows = [r for r in rows if str(r["libraryAlbumId"]) == ONLY]
            rows = [r for r in rows if r["id"] not in skip]
            shown = random.sample(rows, min(limit, len(rows)))
            return self.reply(200, {"tracks": shown, "hasMore": len(rows) > limit})
        rows = ordered(rows, body.get("sort"), body.get("direction"), lambda r: r["title"], lambda r: r["artist"],
                       lambda r: plays_of(lambda t: t == r["id"]))
        start = body.get("offset", 0)
        self.reply(200, {"tracks": rows[start:start + limit], "hasMore": start + limit < len(rows)})

    def home(self):
        rows = album_rows()
        rail = lambda sort: [r["id"] for r in ordered(rows, sort, "asc", lambda r: r["title"], lambda r: r["albumArtist"], album_plays)[:20]]
        played = [r["id"] for r in ordered(rows, "played", "asc", None, None, album_plays) if album_plays(r)[0]][:20]
        plays = [r["id"] for r in ordered(rows, "plays", "asc", None, None, album_plays) if album_plays(r)[0]][:20]
        rails = {"played": played, "plays": plays, "newest": rail("newest"), "random": rail("random"),
                 "released": [r["id"] for r in sorted(rows, key=lambda r: r["releaseDate"], reverse=True)[:20]]}
        used = {i for ids in rails.values() for i in ids}
        self.reply(200, {"rails": rails, "artists": [], "albums": [r for r in rows if r["id"] in used], "genres": [{"name": g, "artists": 9, "albums": n, "tracks": n * 10} for g, n in GENRES], "total": len(rows)})

    def playlist_jobs(self, tracks, flow=None):
        jobs, entries = [], playlist_entries(tracks)
        for n, track in enumerate(tracks):
            q = track and queue_track(track)
            job = {"id": entries[n], "trackName": q["title"] if q else "Still downloading",
                   "artistName": q["artist"] if q else "Someone New", "albumName": q["album"] if q else None,
                   "status": "done" if q else "downloading", "artistMbid": None, "albumMbid": None, "trackMbid": None}
            if q:
                job |= {"streamFormat": q["streamFormat"], "durationMs": q["durationMs"],
                        "libraryTrackId": track, "libraryAlbumId": q["libraryAlbumId"]}
            if q and (state := flow_state(flow, n)) != "done": job |= {"status": state, "streamFormat": None, "libraryTrackId": None, "libraryAlbumId": None}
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
        if path == "/ws" and self.person(query):
            return CONNECT.serve(self, self.person(query))
        if path == "/elsewhere/clip.m4a":
            if self.headers.get("Authorization") or "token" in query:
                LEAKS.append(path)
            return self.file(audio(4, 0, "m4a"), "audio/mp4")
        if path == "/mock/slowly":
            SLOWLY.clear(); SLOWLY.update({k: float(v) for k, v in query.items() if k != "token"})
            return self.reply(200, SLOWLY)
        if path == "/mock/hearts":
            return self.reply(200, HEARTS)
        if path == "/mock/door":
            return self.reply(200, {"port": Door.use(int(query.get("port", 0)), query.get("mode", "ok"), query.get("to", "localhost"), float(query.get("over", 0)))})
        # How people sign in, such as ?googleLoginEnabled=1. Nothing means only a password.
        if path == "/mock/sign-in":
            SIGN_IN.clear()
            SIGN_IN.update({name: True for name in query if name != "token"})
            return self.reply(200, SIGN_IN)
        # A big library on a slow server, such as ?albums=4000&delay=1. Gone again after /mock/reset.
        if path == "/mock/library":
            ALBUMS.extend((f"Album {n:05}", f"Band {n % 30 + 1:02}", "2001", [(44100, 16, 30, "flac")]) for n in range(1, int(query.get("albums", 0)) + 1))
            DELAY[0] = float(query.get("delay", 0))
            return self.reply(200, {"albums": len(ALBUMS)})
        if path == "/mock/radio":
            NO_RADIO[0] = int(query.get("status", 0))
            return self.reply(200, {})
        if path == "/mock/source":
            NO_SOURCE[0] = query.get("is") == "none"
            return self.reply(200, {})
        if path == "/mock/plays":
            REFUSED.extend(int(s) for s in query.get("refuse", "").split(",") if s)
            return self.reply(200, {"heard": [title for title, _ in HEARD_FROM], "refusing": len(REFUSED)})
        if path == "/mock/taste":
            TASTE_BROKEN[0] = query.get("is") == "broken"
            return self.reply(200, {"excluded": EXCLUDED, "heard": HEARD_FROM})
        if path == "/mock/complete":
            COMPLETE[0] = True
            return self.reply(200, {})
        # The pretend Mac turns down the next change, as if its queue had changed.
        if path == "/mock/refuse":
            CONNECT.mac["refuses"] = True
            return self.reply(200, {})
        if path == "/mock/version":
            VERSION[0] = query.get("is", "mock")
            return self.reply(200, {})
        if path == "/health/bootstrap":
            return self.reply(200, {"status": "ok", "authRequired": True, "onboardingRequired": False, **SIGN_IN,
                                    "appVersion": VERSION[0], "api": {"version": 2, "features": []}})
        # Who has done what, and ?end=alex or ?begin=alex for their session.
        if path == "/mock/people":
            for token, (_, name) in PEOPLE.items():
                if query.get("end") == name: ENDED.add(token)
                if query.get("begin") == name: ENDED.discard(token)
            queues = {PEOPLE[t][1]: {"by": q["changedBy"], "title": q["tracks"][q["currentIndex"]]["title"] if q["tracks"] else None, "position": q["positionMs"] / 1000} for t, q in CONNECT.saved.items()}
            return self.reply(200, {"queues": queues, "ended": [PEOPLE[t][1] for t in ENDED], "seen": SEEN, "heard": HEARD_BY,
                                    "players": [PEOPLE[c["user"]][1] for c in CONNECT.clients.values() if c["hello"]]})
        if not self.person(query):
            return self.reply(401, {"error": "Unauthorized"})
        refresh()
        if (found := self.discover(path, query)) is not None:
            return self.reply(*found)
        if path == "/previews":
            # Whole songs only for one artist, so both kinds can be tried.
            return self.file(audio(1, 0, "m4a"), "audio/mp4") if query["artistName"] == "Low Tide" else self.reply(404, b"")
        if path == "/deezer/preview":
            if "Nobody" in query["track"]:
                return self.reply(404, {"error": "Preview not found"})
            self.send_response(302)
            self.send_header("Location", f"http://{HOST}:{PORT}/elsewhere/clip.m4a")
            self.send_header("Content-Length", "0")
            return self.end_headers()
        if path == "/mock/reset-playlists":
            PLAYLISTS[:] = [(i, n, u, list(t)) for i, n, u, t in FIRST_PLAYLISTS]
            return self.reply(200, {})
        # For soak.py on a real Apple TV, which can't reach the Mac's files.
        if path == "/mock/links" and NOTES:
            return self.reply(200, Path(NOTES, f"links-{int(query['launch'])}.txt").read_bytes())
        if path == "/mock/heard":
            return self.reply(200, {"total": len(HEARD), "twice": len(HEARD) - len(set(HEARD)), "players": sum(1 for c in CONNECT.clients.values() if c["hello"])})
        if path == "/mock/connect":
            return self.reply(200, CONNECT.log)
        # Tells the first real player to do something, as another device would.
        if path == "/mock/tell":
            with CONNECT.lock:
                for id, client in CONNECT.clients.items():
                    if client["hello"]: CONNECT.tell(id, {"type": "player_command", "requestId": uuid.uuid4().hex, "fromClientId": "ws_mac", "command": json.loads(query["command"])})
            return self.reply(200, {})
        if path == "/people/demo":
            return self.reply(200, person(query.get("range", "30d")))
        if path == "/wrapped":
            return self.reply(200, wrapped())
        if path == "/play-queue":
            return self.reply(200, {"queue": CONNECT.saved.get(self.person(query))})
        if path == "/mock/leaks":
            return self.reply(200, LEAKS)
        if re.fullmatch(r"/playlists/staging-stream/.+", path):
            return self.file(audio(0, 2, "m4a"), "audio/mp4")
        if path == "/library/releases":
            later = query.get("when") == "upcoming"
            today = time.strftime("%Y-%m-%d")
            found = sorted((c for c in catalog_albums().values() if (c[3] > today) == later), key=lambda c: c[3], reverse=not later)
            first, size = int(query.get("offset", 0)), int(query.get("limit", 24))
            return self.reply(200, {"hasMore": len(found) > first + size, "releases": [
                {"releaseGroupMbid": mbid(a, t), "artistName": a, "artistMbid": mbid(a), "albumName": t, "releaseDate": date, "albumType": kind,
                 "coverUrl": f"/api/artists/release-group/{mbid(a, t)}/cover/image"} for a, t, kind, date in found[first:first + size]]})
        if path == "/library":
            return self.library(query)
        if path == "/play-events/taste-exclusions":
            # New in 3.5.0.
            return self.reply(404, {"error": "Not found"}) if VERSION[0].startswith("3.4") else self.reply(200, EXCLUDED)
        if path == "/lyrics":
            track = query.get("libraryTrackId")
            return self.reply(500, {"error": "Lyrics broke"}) if track == "3-1" else self.reply(200, {"lyrics": LYRICS.get(track) or words(track)})
        if path == "/library/home":
            return self.home()
        if path == "/library/favorites/tracks":
            time.sleep(SLOWLY.get("fav-" + PEOPLE[self.person(query)][1], 0))
            return self.reply(200, {t: {"id": f"song:song-key:{t}", "active": f"song:song-key:{t}" in self.stars(query)} for t in query["ids"].split(",")})
        if path == "/search/library":
            return self.search(query["q"])
        if path == "/playlists/status":
            return self.reply(200, {
                "staticPlaylists": [{"id": i, "name": n, "trackCount": len(t), "updatedAt": u, "recordHistory": True, "ownerUserId": 2 if i == "shared" else 1} | synced(i) for i, n, u, t in PLAYLISTS],
                "flows": [{"id": i, "name": n, "enabled": True, "size": 30, "lastRunAt": 1766300000000, "recordHistory": False} for i, n, _ in FLOWS],
                "flowStats": {i: {"total": len(t), "done": len(t)} for i, _, t in FLOWS}})
        if match := re.fullmatch(r"/playlists/jobs/(.+)", path):
            tracks = {i: t for i, _, _, t in PLAYLISTS} | {i: t for i, _, t in FLOWS}
            return self.playlist_jobs(tracks[match[1]], match[1]) if match[1] in tracks else self.reply(404, {"error": "Playlist not found"})
        if match := re.fullmatch(r"/playlists/artwork/(.+)", path):
            return self.reply(200, cover(zlib.crc32(match[1].encode()) % len(ALBUMS)), "image/png")
        if match := re.fullmatch(r"/playlists/stream/job-\d+-(\d+)-(\d+)", path):
            if not any(path.removeprefix("/playlists/stream/") in playlist_entries(p[-1]) for p in PLAYLISTS + FLOWS):
                return self.reply(404, {"error": "Track not found"})
            finds = playlist_entries(FLOWS[1][2])
            if (entry := path.removeprefix("/playlists/stream/")) in finds and (state := flow_state("finds", finds.index(entry))) != "done":
                if state != "saved": return self.reply(404, {"error": "Track not ready"})
                self.send_response(302)
                self.send_header("Location", f"http://{HOST}:{PORT}/elsewhere/clip.m4a")
                self.send_header("Content-Length", "0")
                return self.end_headers()
            album, index = int(match[1]) - 1, int(match[2])
            kind = query.get("format") or ALBUMS[album][3][index][3]
            return self.file(audio(album, index, kind), {"flac": "audio/flac"}.get(kind, "audio/mp4"))
        if match := re.fullmatch(r"/library/artists/(\d+)/cover", path):
            return self.reply(200, cover(next(n for n, a in enumerate(ALBUMS) if a[1] == ARTISTS[int(match[1]) - 1])), "image/png")
        if match := re.fullmatch(r"/library/albums/(\d+)/cover", path):
            time.sleep(SLOWLY.get("cover", 0))
            return self.reply(200, cover(int(match[1]) - 1), "image/png")
        if match := re.fullmatch(r"/library/stream/(\d+)/\d+-(\d+)", path):
            album, index = int(match[1]) - 1, int(match[2])
            kind = query.get("format") or ALBUMS[album][3][index][3]
            return self.file(audio(album, index, kind), {"flac": "audio/flac"}.get(kind, "audio/mp4"))
        self.reply(404, {"error": "Not found"})

    def library(self, query):
        with QUEUED: time.sleep(DELAY[0])
        kind, page, size = query["kind"], int(query.get("page", 1)), min(100, int(query["pageSize"]))
        order = query.get("sort"), query.get("direction")
        if kind == "albums":
            rows = album_rows()
            if artist := query.get("artistId"):
                rows = [r for r in rows if str(r["artistId"]) == artist]
            if genre := query.get("genre"):
                rows = rows[:dict(GENRES).get(genre, 0)]
            if status := query.get("status"):
                rows = [r for r in rows if has_status(int(r["id"]) - 1, status)]
            rows = ordered(rows, *order, lambda r: r["title"], lambda r: r["albumArtist"], album_plays)
        elif kind == "artists":
            theirs = lambda i: [n for n, album in enumerate(ALBUMS) if album[1] == ARTISTS[i] and any(album[3])]
            rows = [artist_row(i) for i in range(len(ARTISTS)) if query.get("artistId", str(i + 1)) == str(i + 1)]
            if status := query.get("status"):
                has = lambda i, status: any(has_status(n, status) for n in theirs(i))
                rows = [r for r in rows if (not has(r["id"] - 1, "monitored") if status == "unmonitored" else has(r["id"] - 1, status))]
            rows = ordered(rows, *order, lambda r: r["name"], lambda r: r["name"], lambda r: (0, 0))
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
        self.send_header("X-Aurral-Loudness", "-10.0")
        self.send_header("Content-Type", kind)
        self.send_header("Content-Length", str(last - first + 1))
        self.end_headers()
        body = data[first:last + 1]
        if self.mode == "cut":
            body, self.close_connection = body[:len(body) // 2], True
        over = getattr(self.server, "over", 0)
        try:
            if not over:
                self.wfile.write(body)
            # In steps, so a whole file takes as long as it was told to.
            step = max(1, int(len(data) / over / 20)) if over else 1
            for start in range(0, len(body) if over else 0, step):
                self.wfile.write(body[start:start + step])
                time.sleep(0.05)
        except (BrokenPipeError, ConnectionResetError, OSError):
            pass


class Door(ThreadingHTTPServer):
    """Another way in, on a port of its own, that can be made to misbehave:

        /api/mock/door                       opens one, and says which port
        /api/mock/door?port=N&mode=MODE      changes it

    Modes: ok, gone (nothing listens), dropped (connects, then hangs up), cut
    (half of each file), broken (files answer 500, the rest works), silent
    (never answers), slow (one to six seconds late), moved (sends everything on to
    another host name, localhost or the one in &to=), moved-sign-in (only signing in), or a status such as 503 for everything.
    With &over=20 a whole file takes 20 seconds to arrive."""
    doors = {}
    allow_reuse_address = True

    @classmethod
    def use(cls, port, mode, to="localhost", over=0):
        door = cls.doors.get(port)
        if door and mode == "gone":
            del cls.doors[port]
            door.shutdown()
            door.server_close()
            for connection in list(door.open):
                try:
                    connection.shutdown(socket.SHUT_RDWR)
                except OSError:
                    pass
            return port
        if not door:
            door = cls((HOST, port), DoorHandler)
            door.open = set()
            port = door.server_address[1]
            cls.doors[port] = door
            threading.Thread(target=door.serve_forever, kwargs={"poll_interval": 0.05}, daemon=True).start()
        door.mode, door.to, door.over = mode, to, over
        return cls.use(port, mode) if mode == "gone" else port


class DoorHandler(Handler):
    def setup(self):
        super().setup()
        self.server.open.add(self.connection)

    def finish(self):
        self.server.open.discard(self.connection)
        super().finish()

    def move(self):
        self.close_connection = True
        self.send_response(308)
        self.send_header("Location", f"http://{self.server.to}:{PORT}{self.path}")
        self.send_header("Content-Length", "0")
        self.end_headers()

    def do_POST(self):
        self.mode = self.server.mode
        if self.mode == "moved" or self.mode == "moved-sign-in" and self.path == "/api/auth/login":
            self.rfile.read(int(self.headers.get("Content-Length") or 0))
            return self.move()
        if self.mode == "dropped":
            self.close_connection = True
            return self.connection.shutdown(socket.SHUT_RDWR)
        if self.mode.isdigit():
            self.rfile.read(int(self.headers.get("Content-Length") or 0))
            return self.reply(int(self.mode), {"error": "Not now"})
        if self.mode == "silent":
            self.close_connection = True
            return time.sleep(60)
        super().do_POST()

    do_PUT = do_POST

    def do_GET(self):
        self.mode = self.server.mode
        if self.mode == "dropped":
            self.close_connection = True
            return self.connection.shutdown(socket.SHUT_RDWR)
        if self.mode == "moved":
            return self.move()
        if self.mode == "slow":
            time.sleep(random.uniform(1, 6))
        if self.mode == "silent":
            self.close_connection = True
            return time.sleep(60)
        if self.mode.isdigit():
            return self.reply(int(self.mode), {"error": "Not now"})
        if self.mode == "broken" and "/stream/" in self.path:
            return self.reply(500, {"error": "Stream failed"})
        super().do_GET()


print(f"Mock Aurral on http://{HOST}:{PORT}  (demo / demo)", flush=True)
ThreadingHTTPServer((HOST, PORT), Handler).serve_forever()
