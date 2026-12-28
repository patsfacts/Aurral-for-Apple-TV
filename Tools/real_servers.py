#!/usr/bin/env python3
"""Runs real Aurral servers of several versions, for trying the app against each.

    Tools/real_servers.py up                      the versions below
    Tools/real_servers.py up 3.5.2 nightly        only these
    Tools/real_servers.py test                    tries everything the app asks for, then the app itself
    Tools/real_servers.py down                    stops them, and forgets what was in them

Needs Docker, and downloads Aurral's official containers the first time, about
250 MB each. Each server starts empty, gets made-up music, and has a user named
demo with the password demo-password. They can't reach the internet, so nothing
the app asks for can start a real download, and only this Mac can reach them.
"""
import json, os, re, shutil, subprocess, sys, time, urllib.error, urllib.request
from pathlib import Path

VERSIONS = {"3.3.0": 3951, "3.4.1": 3952, "3.5.2": 3953, "nightly": 3954}
IMAGE = "ghcr.io/lklynet/aurral:"
ROOT = Path(__file__).resolve().parent.parent
# Docker has to be able to read it, which on a Mac usually means in your home folder.
MUSIC = Path(os.environ.get("MUSIC", ROOT / "build/real-servers/music"))
# Title, artist, year, genre, how it's encoded, file type, songs.
ALBUMS = [("Sixteen Bit", "The Test Tones", 2021, "Electronic", ["-ar", "44100", "-sample_fmt", "s16"], "flac", 5),
          ("Twenty-Four Bit", "The Test Tones", 2023, "Electronic", ["-ar", "96000", "-sample_fmt", "s32", "-bits_per_raw_sample", "24"], "flac", 4),
          ("Compressed", "Paper Lanterns", 1994, "Folk", ["-ar", "44100", "-b:a", "320k"], "mp3", 5),
          ("Apple Made", "Cold Harbor", 1987, "Jazz", ["-ar", "48000", "-c:a", "aac", "-b:a", "256k"], "m4a", 4),
          ("Ünïcode & Slashes", "Björk’s Neighbor", 2008, "Pop", ["-ar", "44100", "-sample_fmt", "s16"], "flac", 3)]
ALBUMS += [(f"Filler {n}", f"Band {n % 6 + 1}", 1970 + n * 2, ["Rock", "Jazz", "Folk"][n % 3], ["-ar", "44100", "-sample_fmt", "s16"], "flac", 3) for n in range(1, 25)]


def docker(*command, check=True):
    done = subprocess.run(["docker", *command], capture_output=True, text=True)
    if check and done.returncode:
        sys.exit(done.stderr.strip())
    return done.stdout.strip()


def ask(port, path, body=None, token=None):
    request = urllib.request.Request(f"http://127.0.0.1:{port}/api{path}", data=None if body is None else json.dumps(body).encode(), headers={"Content-Type": "application/json"} | ({"Authorization": f"Bearer {token}"} if token else {}))
    with urllib.request.urlopen(request, timeout=30) as answer:
        return json.load(answer)


def make_music():
    if (MUSIC / "done").exists():
        return
    MUSIC.mkdir(parents=True, exist_ok=True)
    lines = []
    for number, (album, artist, year, genre, encoding, kind, songs) in enumerate(ALBUMS):
        folder = f"/music/{artist}/{album}"
        lines.append(f"mkdir -p '{folder}'; ffmpeg -v error -y -f lavfi -i color=c=0x{(number * 5179 + 0x335577) % 0xffffff:06x}:s=600x600 -frames:v 1 '{folder}/cover.jpg'")
        for song in range(1, songs + 1):
            tags = " ".join(f"-metadata {k}='{v}'" for k, v in {"title": f"Song {song} of {album}", "artist": artist, "album_artist": artist, "album": album, "date": year, "genre": genre, "track": f"{song}/{songs}"}.items())
            lines.append(f"ffmpeg -v error -y -f lavfi -i sine=frequency={180 + number * 20 + song * 30}:duration=30 -af volume=-20dB {' '.join(encoding)} {tags} '{folder}/{song:02} Song {song}.{kind}'")
    script = MUSIC.parent / "music.sh"
    script.write_text("set -e\n" + "\n".join(lines) + "\n")
    docker("run", "--rm", "--network", "none", "--user", "0", "--entrypoint", "sh", "-v", f"{MUSIC}:/music", "-v", f"{script}:/music.sh:ro", IMAGE + "3.5.2", "/music.sh")
    (MUSIC / "done").touch()


def up(versions):
    make_music()
    down(versions)
    if not docker("network", "ls", "-q", "--filter", "name=^aurral-test$"):
        docker("network", "create", "--internal", "aurral-test")
    for version in versions:
        image, before, after = IMAGE + version, [], []
        if version == "nightly":
            # Only made for Intel and AMD, so a Mac with Apple silicon translates it. That
            # doesn't cover its usual launcher (tini -s), so Docker's own starts the same command.
            before = ["--platform", "linux/amd64", "--init", "--entrypoint", "docker-entrypoint.sh"]
            after = json.loads(docker("image", "inspect", image, "--format", "{{json .Config.Cmd}}"))
        docker("run", "-d", "--name", f"aurral-test-{version}", "--network", "aurral-test", "--memory", "1200m", "-v", f"{MUSIC}:/music:ro", *before, image, *after)
    # A network without internet can't be reached from the Mac either, except through this.
    relay = "const net=require('net');for(const a of process.argv.slice(1)){const[p,h]=a.split('=');net.createServer(c=>{const s=net.connect(3001,h);c.pipe(s).pipe(c);c.on('error',()=>s.destroy());s.on('error',()=>c.destroy())}).listen(+p)}"
    docker("rm", "-f", "aurral-test-relay", check=False)
    docker("create", "--name", "aurral-test-relay", *[x for v in versions for x in ("-p", f"127.0.0.1:{VERSIONS[v]}:{VERSIONS[v]}")], "--entrypoint", "node", IMAGE + "3.5.2", "-e", relay, *[f"{VERSIONS[v]}=aurral-test-{v}" for v in versions])
    docker("network", "connect", "aurral-test", "aurral-test-relay")
    docker("start", "aurral-test-relay")
    for version in versions:
        set_up(version, VERSIONS[version])


def set_up(version, port):
    for _ in range(120):
        try:
            about = ask(port, "/health/bootstrap")
            break
        except (OSError, ValueError):
            time.sleep(1)
    else:
        sys.exit(f"{version} never answered. See: docker logs aurral-test-{version}")
    token = ask(port, "/onboarding/complete", {"authUser": "demo", "authPassword": "demo-password", "existingMusic": {"path": "/music", "mode": "read-in-place"}})["token"]
    wanted = sum(a[-1] for a in ALBUMS)
    try:
        ask(port, "/library/refresh", {"mode": "full"}, token)
    except urllib.error.HTTPError as error:
        print(f"  {version} didn’t start a scan: {error.code}")
    found = 0
    for _ in range(90):
        found = ask(port, "/library?kind=tracks&page=1&pageSize=1", token=token).get("total", 0)
        if found >= wanted:
            break
        time.sleep(1)
    if not found:
        sys.exit(f"{version} found no music in {MUSIC}. Can Docker read that folder?")
    print(f"{version}: http://127.0.0.1:{port}, says it’s {about.get('appVersion')}, {found} of {wanted} songs", flush=True)


def down(versions):
    for version in versions:
        docker("rm", "-f", "-v", f"aurral-test-{version}", check=False)


def test(versions):
    """The app needs 3.5.0. What older ones can't do is listed, and the app has to say so."""
    if not Path(subprocess.run(["xcode-select", "-p"], capture_output=True, text=True).stdout.strip(), "Platforms/AppleTVSimulator.platform").exists():
        os.environ.setdefault("DEVELOPER_DIR", "/Applications/Xcode.app/Contents/Developer")
    out = ROOT / "build/real-servers/results"
    shutil.rmtree(out, ignore_errors=True)
    out.mkdir(parents=True)
    run = lambda *command: subprocess.run(command, capture_output=True, text=True, cwd=ROOT)
    asked = run("env", "REAL_SERVERS=" + " ".join(f"http://127.0.0.1:{VERSIONS[v]}" for v in versions), "swift", "test", "--package-path", "Packages/AurralKit", "--filter", "RealServerTests")
    (out / "asked.log").write_text(asked.stdout + asked.stderr)
    print("\n".join(re.findall(r"^REAL (.*)", asked.stdout, re.M)) or asked.stderr[-2000:], flush=True)
    run("xcodegen", "generate")
    built = run("xcodebuild", "build-for-testing", "-project", "AurralTV.xcodeproj", "-scheme", "Robot", "-destination", "generic/platform=tvOS Simulator", "-derivedDataPath", "build", "ARCHS=arm64")
    if built.returncode:
        sys.exit("\n".join(sorted({l for l in built.stdout.splitlines() if "error:" in l})))
    plan = max((ROOT / "build/Build/Products").glob("Robot_*.xctestrun"), key=os.path.getmtime)
    listed = json.loads(run("xcrun", "simctl", "list", "devices", "-j").stdout)["devices"].values()
    robots = {d["name"]: d["udid"] for group in listed for d in group if d["isAvailable"]}
    working = []
    for number, version in enumerate(versions, 1):
        robot = robots.get(f"Aurral Robot {number}") or sys.exit(f"There’s no simulator named Aurral Robot {number}. Tools/robot.sh makes the first three.")
        port = VERSIONS[version]
        token = ask(port, "/auth/login", {"username": "demo", "password": "demo-password"})["token"]
        albums = {a["title"]: a["id"] for a in ask(port, "/library?kind=albums&page=1&pageSize=60&source=all", token=token)["albums"]}
        pictures = out / version
        pictures.mkdir()
        environment = os.environ | {"TEST_RUNNER_PORT": str(port), "TEST_RUNNER_TOKEN": token, "TEST_RUNNER_VERSION": version, "TEST_RUNNER_OUT": str(pictures), "TEST_RUNNER_ALBUMS": ",".join(str(albums[t[0]]) for t in ALBUMS[:5])}
        log = open(out / f"{version}.log", "w")
        working.append((version, robot, subprocess.Popen(["xcodebuild", "test-without-building", "-xctestrun", str(plan), "-destination", f"id={robot}", "-only-testing:Robot/RealServerTests"], env=environment, stdout=log, stderr=subprocess.STDOUT)))
    failed = asked.returncode
    for version, robot, process in working:
        failed |= process.wait()
        run("xcrun", "simctl", "shutdown", robot)
        said = (out / f"{version}.log").read_text()
        print(f"The app with {version}: " + ("fine" if "passed (" in said and not process.returncode else "problems"))
        print("\n".join("  " + line for line in dict.fromkeys(re.findall(r"^ROBOT (.*)", said, re.M))))
    sys.exit(bool(failed))


if __name__ == "__main__":
    action, versions = (sys.argv[1:2] or [""])[0], sys.argv[2:] or list(VERSIONS)
    if action not in ("up", "test", "down") or not set(versions) <= set(VERSIONS):
        sys.exit(__doc__)
    if action == "up":
        up(versions)
    elif action == "test":
        test(versions)
    else:
        down(versions)
        docker("rm", "-f", "aurral-test-relay", check=False)
        docker("network", "rm", "aurral-test", check=False)
