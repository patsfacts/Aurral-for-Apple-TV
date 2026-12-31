#!/usr/bin/env python3
"""Listens to the app for hours, with trouble along the way, and says how it went.

    Tools/soak.py 8              eight hours
    Tools/soak.py 0.1 --seed 7   six minutes, with the same choices as another run with 7

    Tools/soak.py 8 --tv "Living Room"   on that real Apple TV, with a test copy of the app

Uses a simulator named "Aurral Robot" and the mock server only. The app is
muted. The report ends up in build/soak, with every choice and problem in it.
"""
import argparse, glob, html, json, os, plistlib, random, re, shutil, signal, statistics, subprocess, sys, time, urllib.parse, urllib.request
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
options = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
options.add_argument("hours", type=float)
options.add_argument("--seed", type=int, default=int(time.time()) % 100000)
options.add_argument("--plant", help="cause a problem on purpose: leak, crash, freeze, stop, skip, pile or count")
options.add_argument("--quiet-only", action="store_true", help="only listening, with nothing done to the app")
options.add_argument("--fades", action="store_true", help="only listening, a few minutes at a time, with a long crossfade")
options.add_argument("--outages", action="store_true", help="little else than losing the server, also just as the queue ends")
options.add_argument("--robot", type=int, default=1, help="which simulator, so several can run at once")
options.add_argument("--built", action="store_true", help="use what was built last time")
options.add_argument("--over", type=float, default=6, help="how many seconds a whole song takes to arrive. At once, as from this Mac, hides what goes wrong on Wi-Fi")
options.add_argument("--tv", help="a real Apple TV, by name, instead of a simulator. See tv_copy.sh")
options = options.parse_args()
SERVER = 3929 + 2 * options.robot
DOOR = SERVER + 1

if not Path(subprocess.run(["xcode-select", "-p"], capture_output=True, text=True).stdout.strip(), "Platforms/AppleTVSimulator.platform").exists():
    os.environ.setdefault("DEVELOPER_DIR", "/Applications/Xcode.app/Contents/Developer")
OUT = ROOT / "build/soak" / (time.strftime("%Y-%m-%d %H.%M") + (f" {options.plant}" if options.plant else "") + (f" robot {options.robot}" if options.robot > 1 else "") + (" tv" if options.tv else ""))
OUT.mkdir(parents=True, exist_ok=True)
LOG = OUT / "app.jsonl"
dice = random.Random(options.seed)
started = time.time()
END = started + options.hours * 3600
events, problems, helpers = [], [], []
HOST = "127.0.0.1"


def clock(t=None):
    s = int((t or time.time()) - started)
    return f"{s // 3600}:{s // 60 % 60:02}:{s % 60:02}"


def run(*command, **more):
    return subprocess.run(command, capture_output=True, text=True, **more)


def simctl(*command, **more):
    return run("xcrun", "simctl", *command, **more)


class Simulator:
    """Where the app runs. The real one below does the same in other ways."""

    def __init__(self, id):
        self.id = id

    def picture(self, path):
        simctl("io", self.id, "screenshot", str(path))

    def launch(self, number, *extra):
        self.stop()
        time.sleep(1)
        said = simctl("launch", self.id, BUNDLE, "-robotServer", f"http://{HOST}:{DOOR}", "-robotInbox", str(OUT / f"links-{number}.txt"), "-robotLog", str(OUT / f"app-{number}.jsonl"), *extra).stdout
        self.pid = int(re.search(r": (\d+)", said)[1])

    def alive(self):
        try:
            os.kill(self.pid, 0)
            return True
        except OSError:
            return False

    def stop(self):
        simctl("terminate", self.id, BUNDLE)

    def crash_report(self, since):
        # The system takes a moment to write it.
        for _ in range(20):
            crashes = sorted(glob.glob(os.path.expanduser("~/Library/Logs/DiagnosticReports/AurralTV*")), key=os.path.getmtime)
            if crashes and os.path.getmtime(crashes[-1]) > since:
                shutil.copy(crashes[-1], OUT)
                return Path(crashes[-1]).name
            time.sleep(1)

    def leaks(self):
        return run("leaks", str(self.pid)).stdout

    def put_away(self):
        self.stop()
        simctl("shutdown", self.id)


class AppleTV(Simulator):
    """A real one, on the home network. The app sends its notes to the mock server, and asks it for links."""

    def control(self, *command, seconds=40):
        try:
            return run("xcrun", "devicectl", "device", *command, "--device", self.id, timeout=seconds).stdout
        except subprocess.TimeoutExpired:
            return ""

    def picture(self, path):
        pass    # devicectl can't photograph this Apple TV, and asking takes the robot, which is slow.

    def launch(self, number, *extra):
        self.stop()
        address = f"http://{HOST}:{SERVER}/api/mock"
        # Stays for as long as the app runs, which says when it ends.
        self.app = subprocess.Popen(["xcrun", "devicectl", "device", "process", "launch", "--device", self.id, "--terminate-existing", "--console", BUNDLE, "--",
                                     "-robotServer", f"http://{HOST}:{DOOR}", "-robotInbox", f"{address}/links?token=demo-session&launch={number}", "-robotLog", f"{address}/beats?launch={number}", *extra],
                                    stdout=open(OUT / f"console-{number}.txt", "w"), stderr=subprocess.STDOUT)
        helpers.append(self.app)

    def alive(self):
        if self.app.poll() is None:
            return True
        # Losing sight of the Apple TV ends that too, so make sure.
        said = self.control("info", "processes")
        return not said or self.path in said

    def stop(self):
        if app := getattr(self, "app", None):
            app.terminate()

    def crash_report(self, since):
        for _ in range(6):
            found = re.findall(r"^\S*AurralTV\S*\.ips", self.control("info", "files", "--domain-type", "systemCrashLogs"), re.M)
            fresh = [f for f in found if f not in self.old_crashes]
            if fresh:
                self.old_crashes += fresh
                self.control("copy", "from", "--domain-type", "systemCrashLogs", "--source", fresh[-1], "--destination", str(OUT / Path(fresh[-1]).name))
                return Path(fresh[-1]).name
            time.sleep(5)

    def leaks(self):
        return ""

    def put_away(self):
        self.stop()


def note(text):
    events.append((time.time(), text))
    print(clock(), text, flush=True)


def problem(text, always=False):
    if not always and any(p[1] == text and time.time() - p[0] < 120 for p in problems):
        return
    picture = f"problem {len(problems) + 1}.png"
    DEVICE.picture(OUT / picture)
    problems.append((time.time(), text, picture))
    print(clock(), "PROBLEM", text, flush=True)


def ask(path, **query):
    url = f"http://{HOST}:{SERVER}/api{path}?" + urllib.parse.urlencode({"token": "demo-session", **query})
    with urllib.request.urlopen(url, timeout=20) as answer:
        return json.load(answer)


class App:
    """The app in the simulator, and what it has said about itself."""

    def __init__(self):
        self.beats, self.launches = [], 0
        self.commanded = 0          # When something was last asked of it.
        self.server_back = 0        # When the server was last all right again.
        self.server_ok = True
        self.expects_music = False
        self.quiet_since = self.stuck_since = self.piled_since = None
        self.songs = set()
        self.kept = []              # Memory in use with the pictures put away: launch, minute, megabytes.
        self.crossfade = 0

    def launch(self):
        extra = ["-robotPlant", options.plant] if options.plant else []
        # Links go through a file of its own each time, so old ones aren't followed again.
        self.inbox = OUT / f"links-{self.launches}.txt"
        self.inbox.touch()
        DEVICE.launch(self.launches, *extra)
        self.log = open(self.wait_for_log())
        self.launches += 1
        self.commanded = time.time()
        self.started = time.time()
        self.last_beat = time.time()
        time.sleep(5)

    def wait_for_log(self):
        path = LOG.with_name(f"app-{self.launches}.jsonl")
        for _ in range(60):
            if path.exists():
                return path
            time.sleep(0.5)
        sys.exit("The app never started its log. Is it the Debug build?")

    def link(self, link):
        self.commanded = time.time()
        if fade := re.search(r"crossfade=(\d+)", link):
            self.crossfade = int(fade[1])
        elif "engine=system" in link:
            self.crossfade = 0
        with open(self.inbox, "a") as inbox:
            inbox.write(link + "\n")

    def tell(self, **command):
        self.commanded = time.time()
        ask("/mock/tell", command=json.dumps(command))

    @property
    def now(self):
        return self.beats[-1] if self.beats else {}

    # What's checked, all the time.

    def listen(self):
        while line := self.log.readline():
            if not line.endswith("\n"):
                self.log.seek(self.log.tell() - len(line.encode()))
                break
            beat = json.loads(line) | {"launch": self.launches}
            before = self.now if self.now.get("launch") == self.launches else {}
            # Sent again when the answer to the first time got lost.
            if before and beat["t"] <= before["t"]:
                continue
            self.beats.append(beat)
            self.last_beat = time.time()
            self.judge(beat, before)
        if not DEVICE.alive():
            report = DEVICE.crash_report(self.started)
            problem("the app crashed" + (f" ({report})" if report else ", and left no report"), always=True)
            self.recover()
        elif time.time() - self.last_beat > 25:
            problem("the app froze for more than 25 seconds")
            if time.time() - self.last_beat > 90:
                self.recover()

    def recover(self):
        note("starting the app again")
        self.launch()
        if self.expects_music:
            self.play()

    def judge(self, beat, before):
        t = beat["t"]
        if beat["title"] and beat["state"] == "playing":
            self.songs.add(beat["entry"])
        settled = t - self.commanded > 15 and self.server_ok and t - self.server_back > 45
        # Music when there should be music.
        if self.expects_music and settled and beat["state"] != "playing":
            self.quiet_since = self.quiet_since or t
            if t - self.quiet_since > 15:
                problem(f"no music: {beat['state']}, “{beat['error'] or 'no message'}”")
                self.quiet_since = t
        else:
            self.quiet_since = None
        # And really moving.
        if beat["state"] == "playing" and before.get("state") == "playing" and abs(beat["position"] - before["position"]) < 0.05:
            self.stuck_since = self.stuck_since or t
            if t - self.stuck_since > 10:
                problem(f"says it’s playing, but stands still at {beat['position']:.0f} seconds")
                self.stuck_since = t
        else:
            self.stuck_since = None
        # Nobody asked for another song, so this one should have been heard out.
        if before and beat["entry"] != before["entry"] and before["entry"] and self.server_ok and settled:
            left = before["duration"] - before["position"] - (t - before["t"])
            if left > 4 + self.crossfade:
                problem(f"skipped with {left:.0f} seconds left: “{before['title']}”. {beat['error']}")
        # The song that's on, the next one, and one on its way out.
        if beat["files"] > 5:
            self.piled_since = self.piled_since or t
            if t - self.piled_since > 30:
                problem(f"{beat['files']} finished songs are still on disk")
                self.piled_since = t + 600
        else:
            self.piled_since = None
        if not beat["signedIn"] and before.get("signedIn"):
            note("the app is at sign-in")

    def watch(self, seconds, until=None, past_the_end=False):
        end = time.time() + seconds
        if not past_the_end:
            end = min(end, max(END, time.time() + 5))
        while time.time() < end:
            self.listen()
            if until and until(self.now):
                return True
            time.sleep(1)
        return False

    def play(self, album=None):
        album = album or dice.choice([1, 2, 3] + list(range(5, 144)))
        self.expects_music = True
        # The buttons pressed at random can have changed these, and one song
        # over and over tests very little. They can also have sent the music to
        # another device, or set the sleep timer.
        self.link("sound?here=1&repeat=off&autoplay=1")
        self.link(f"play?id={album}&title=Album%20{album}&artist=Somebody")
        note(f"plays album {album}")
        self.watch(6)

    def measure(self):
        """Pictures are kept on purpose, up to a limit. Anything else that grows is being lost."""
        self.link("player")
        self.watch(4, past_the_end=True)
        self.link("tidy")
        self.watch(6, past_the_end=True)
        self.kept.append((self.launches, int((time.time() - started) / 60), statistics.median(b["used"] for b in self.beats[-2:]) / 1e6))


    def look_for_leaks(self):
        """The app's own objects that nothing can reach any more. A few of the system's always are."""
        said = DEVICE.leaks()
        (OUT / "leaks.txt").write_text(said)
        if options.tv:
            return note("leaked objects can only be looked for in a simulator")
        if "leaks for" not in said:
            return note("couldn’t look for leaks")
        ours = re.findall(r"ROOT (?:LEAK|CYCLE): <((?:AurralTV|AurralKit|PlaybackKit)\.[^ ]+)", said)
        if ours:
            problem(f"{len(ours)} leaked, such as {statistics.mode(ours)}. See leaks.txt")


app = App()
HEARD = None
SETTLED = None


# What happens during the night.

def listens():
    minutes = dice.uniform(3, 6) if options.fades or options.outages else dice.uniform(4, 25)
    sound = dice.choice(["engine=custom&crossfade=8&leveling=0&match=1", "engine=custom&crossfade=12&leveling=1&match=0"] if options.fades else ["engine=custom&crossfade=0&leveling=0&match=1", "engine=custom&crossfade=4&leveling=1&match=0", "engine=custom&crossfade=8&leveling=0&match=1", "engine=system&match=1"])
    app.link("sound?" + sound)
    note(f"listens for {minutes:.0f} minutes, with {sound.replace('&', ', ')}")
    app.play()
    if dice.random() < 0.4:
        app.tell(type="toggle_shuffle")
    if dice.random() < 0.5:
        app.link(dice.choice(["visualizer", "lyrics", "player", "upnext"]))
    app.watch(minutes * 60)


def fiddles():
    count = dice.randint(10, 60)
    note(f"skips, seeks and pauses {count} times")
    for _ in range(count):
        what = dice.choices(["next", "previous", "seek", "pause", "toggle_shuffle", "toggle_repeat"], [40, 15, 25, 12, 4, 4])[0]
        if what == "seek":
            app.tell(type="seek", position=dice.uniform(0, max(1, app.now.get("duration", 30) - 3)))
        else:
            app.tell(type=what)
            if what == "pause":
                app.expects_music = False
                app.watch(dice.choice([1, 2, 5, 60]) if dice.random() < 0.95 else 600)
                app.tell(type="play")
                app.expects_music = True
        app.watch(dice.choice([0.2, 0.5, 1, 4]))
    # Repeating one song would hold up the rest of the night.
    app.play()
    app.watch(30)


def looks_around():
    pages = ["discover", "explore", "releases", "trending", "favorites", "library", "albums", "artists", "tracks", "genres", "flows", "playlists", "activity", "settings",
             "devices", "listening", "equalizer", "visualizer", "lyrics", "upnext", "signalpath", "player", "playlist?id=mix&title=Road%20trip"] + [f"album?id={n}&title=Album" for n in range(1, 40)] + [f"artist?id={n}&title=Artist" for n in range(1, 20)]
    count = dice.randint(10, 40)
    note(f"opens {count} pages while music plays")
    for _ in range(count):
        app.link(dice.choice(pages))
        app.watch(dice.uniform(1, 6))


def loses_the_server():
    mode = dice.choices(["gone", "dropped", "503", "silent", "slow"], [40, 20, 15, 10, 15])[0]
    seconds = dice.choice([2, 5, 15, 40, 90, 200] + ([600] if options.hours > 1 else []))
    app.watch(20)
    before = app.now
    # A message about an earlier song can still be there, and says nothing about now.
    old = before.get("error")
    note(f"the server is {mode} for {seconds} seconds")
    app.server_ok = mode == "slow"
    ask("/mock/door", port=DOOR, mode=mode, over=options.over)
    app.watch(seconds)
    ask("/mock/door", port=DOOR, mode="ok", over=options.over)
    app.server_ok, app.server_back = True, time.time()
    app.watch(4)
    # Without a next song it's idle, and only has stopped trying once it says to press Play.
    if app.now.get("error") and (app.now.get("state") == "paused" or "Press Play" in app.now["error"]):
        if seconds < 290:
            problem(f"gave up on the server after {seconds} seconds")
        note("it had stopped trying, so Play is pressed")
        app.link("player")
        app.watch(45, until=lambda _: ask("/mock/heard")["players"] > 0, past_the_end=True)
        app.tell(type="play")
    # Waiting on a request that was never answered can take a while.
    if not app.watch(50, until=lambda beat: beat.get("state") == "playing" and not beat.get("waiting") and beat.get("error") in (None, "", old), past_the_end=True):
        problem(f"no music 50 seconds after the server came back ({mode}, {seconds} seconds). It was playing “{before.get('title')}”, now “{app.now.get('title')}”: {app.now.get('state')} {app.now.get('error')}")
        app.play()
    else:
        note("the music is back")
    app.watch(30)


def runs_dry():
    """The queue ends while the server is away, or only won't give more songs. Once it's back, so is the music."""
    app.play()
    mode, seconds = dice.choice(["refuses", "gone", "dropped", "silent", "503"]), dice.choice([1, 5, 15, 40, 90])
    note(f"the queue ends, and for {seconds} seconds more the server is {mode}")
    ask("/mock/radio", status=503)
    app.expects_music = False
    for _ in range(40):
        if app.now.get("state") == "idle":
            break
        app.tell(type="next")
        app.watch(1, past_the_end=True)
    else:
        problem("the queue never ended")
    last = app.now.get("title")
    if mode != "refuses":
        app.server_ok = False
        ask("/mock/door", port=DOOR, mode=mode, over=options.over)
    app.watch(seconds, past_the_end=True)
    ask("/mock/radio", status=0)
    ask("/mock/door", port=DOOR, mode="ok", over=options.over)
    app.server_ok, app.server_back = True, time.time()
    # The next song isn't a skip: the last one was ended on purpose, however long ago.
    app.commanded = time.time() + 150
    # A question that was never answered takes half a minute to give up on, and others can be in line before it.
    if app.watch(100 if mode == "silent" else 50, until=lambda beat: beat.get("state") == "playing" and beat.get("title") != last, past_the_end=True):
        note(f"the music is back after {time.time() - app.server_back:.0f} seconds")
    else:
        problem(f"no music long after the queue ended and the server came back ({mode}, {seconds} seconds): {app.now.get('state')} {app.now.get('error')}")
        app.play()
    app.commanded = time.time()
    app.expects_music = True
    app.watch(20)


def presses_buttons():
    seconds = dice.choice([60, 120, 240])
    note(f"presses buttons at random for {seconds} seconds")
    # Any button could pause or stop it.
    app.expects_music = False
    environment = os.environ | ({"TEST_RUNNER_HOST": HOST} if options.tv else {}) | {"TEST_RUNNER_BUNDLE": BUNDLE, "TEST_RUNNER_SECONDS": str(seconds), "TEST_RUNNER_SEED": str(dice.randrange(1 << 30))}
    pressing = subprocess.Popen(["xcodebuild", "test-without-building", "-xctestrun", str(PRESSES), "-destination", f"id={DEVICE.id}", "-only-testing:Robot/SoakTests"],
                                env=environment, stdout=open(OUT / "presses.log", "a"), stderr=subprocess.STDOUT)
    helpers.append(pressing)
    give_up = time.time() + seconds + 180
    while pressing.poll() is None and time.time() < give_up:
        app.commanded = time.time()
        app.listen()
        time.sleep(1)
    if pressing.poll() is None:
        pressing.terminate()
        note("the button presses took too long and were stopped")
    elif pressing.returncode:
        note("the button presses didn’t work. See presses.log")
    ask("/mock/reset-playlists")
    if not app.now.get("signedIn", True):
        note("it signed out, so it’s started again")
        app.launch()
    app.play()
    app.watch(30)


def loses_its_session():
    # Not with a single song that has been fetched already: that needs no server.
    app.play()
    note("the session ends")
    app.expects_music = False
    app.server_ok = False
    ask("/mock/door", port=DOOR, mode="401")
    app.tell(type="next")
    # Songs already here play to their end first.
    if not app.watch(240, until=lambda beat: not beat.get("signedIn", True), past_the_end=True):
        problem("didn’t go to sign-in when the session ended")
    ask("/mock/door", port=DOOR, mode="ok", over=options.over)
    app.server_ok, app.server_back = True, time.time()


# Setting up.

def set_up():
    global DEVICE, BUNDLE, PRESSES, HOST
    free = shutil.disk_usage(ROOT).free / 1e9
    if free < 15:
        sys.exit(f"Only {free:.0f} GB is free on this Mac. Free up some space first, or the results won’t mean much.")
    for port in (SERVER, DOOR):
        if run("lsof", "-nP", f"-iTCP:{port}", "-sTCP:LISTEN").stdout:
            sys.exit(f"Port {port} is in use. Is another soak running?")
    # Keeps the Mac awake until this ends.
    helpers.append(subprocess.Popen(["caffeinate", "-is", "-w", str(os.getpid())]))
    if options.tv:
        # Always built, as this Mac's address is in it.
        print("Building…", flush=True)
        built = run(str(ROOT / "Tools/tv_copy.sh"))
        if built.returncode:
            sys.exit(built.stderr)
        HOST = built.stdout.strip()
    elif not options.built:
        print("Building…", flush=True)
        run("xcodegen", "generate", cwd=ROOT)
        built = run("xcodebuild", "build-for-testing", "-project", "AurralTV.xcodeproj", "-scheme", "Robot", "-destination", "generic/platform=tvOS Simulator", "-derivedDataPath", "build", "ARCHS=arm64", cwd=ROOT)
        if built.returncode:
            sys.exit("\n".join(sorted({l for l in built.stdout.splitlines() if "error:" in l})))
    products = ROOT / ("build/tv/Build/Products" if options.tv else "build/Build/Products")
    app_file = products / ("Debug-appletvos/AurralTV.app" if options.tv else "Debug-appletvsimulator/AurralTV.app")
    BUNDLE = plistlib.load(open(app_file / "Info.plist", "rb"))["CFBundleIdentifier"]
    # Pressing buttons mustn't install the app again, which would stop it.
    plan = plistlib.load(open(max(products.glob("Robot_*.xctestrun"), key=os.path.getmtime), "rb"))
    plan["Robot"]["UITargetAppPath"] = plan["Robot"]["TestHostPath"]
    plan["Robot"]["DependentProductPaths"] = [p for p in plan["Robot"]["DependentProductPaths"] if "Robot" in p]
    PRESSES = products / f"Presses-{options.robot}.xctestrun"
    plistlib.dump(plan, open(PRESSES, "wb"))
    if options.tv:
        find_tv(app_file)
    else:
        name = f"Aurral Robot {options.robot}"
        devices = [d for group in json.loads(simctl("list", "devices", "-j").stdout)["devices"].values() for d in group if d["name"] == name and d["isAvailable"]]
        if devices:
            DEVICE = Simulator(devices[0]["udid"])
        else:
            runtime = [r["identifier"] for r in json.loads(simctl("list", "runtimes", "-j").stdout)["runtimes"] if "tvOS" in r["identifier"] and r["isAvailable"]][-1]
            DEVICE = Simulator(simctl("create", name, "com.apple.CoreSimulator.SimDeviceType.Apple-TV-4K-3rd-generation-1080p", runtime).stdout.strip())
        simctl("bootstatus", DEVICE.id, "-b")
        DEVICE.stop()
        simctl("install", DEVICE.id, str(app_file))
    server = subprocess.Popen([sys.executable, str(ROOT / "Tools/mock_server.py"), str(SERVER)], env=os.environ | {"SONG_SECONDS": "75", "HOST": HOST, "NOTES": str(OUT)}, stdout=open(OUT / "server.log", "w"), stderr=subprocess.STDOUT)
    helpers.append(server)
    for _ in range(40):
        try:
            ask("/mock/door", port=DOOR, mode="ok", over=options.over)
            break
        except OSError:
            time.sleep(0.25)


def find_tv(app_file):
    global DEVICE
    listed = OUT / "devices.json"
    run("xcrun", "devicectl", "list", "devices", "--json-output", str(listed))
    found = [d for d in json.loads(listed.read_text())["result"]["devices"] if d["deviceProperties"].get("name") == options.tv]
    listed.unlink()
    if not found:
        sys.exit(f"There’s no Apple TV named {options.tv}.")
    DEVICE = AppleTV(found[0]["hardwareProperties"]["udid"])
    if "backlight is on" not in DEVICE.control("info", "displays"):
        sys.exit(f"{options.tv} is asleep. Wake it with its remote, then start this again.")
    if "installed" not in DEVICE.control("install", "app", str(app_file), seconds=180).lower():
        sys.exit(f"Couldn’t install the test copy on {options.tv}.")
    apps = DEVICE.control("info", "apps", "--bundle-id", BUNDLE, "--columns", "url")
    DEVICE.path = re.search(r"Application/([0-9A-F-]{36})", apps)[1]
    DEVICE.old_crashes = re.findall(r"^\S*AurralTV\S*\.ips", DEVICE.control("info", "files", "--domain-type", "systemCrashLogs"), re.M)


def memory_by_time():
    """Minutes since the start and megabytes, one for each minute."""
    minutes = {}
    for beat in app.beats:
        minutes.setdefault((beat["launch"], int((beat["t"] - started) / 60)), []).append(beat["memory"] / 1e6)
    return [(launch, minute, statistics.median(values)) for (launch, minute), values in sorted(minutes.items())]


def growth(points, least):
    """Megabytes an hour in the longest stretch without a restart in its second half. Nil when that's too short to say."""
    stretches = {}
    for launch, minute, megabytes in points:
        stretches.setdefault(launch, []).append((minute, megabytes))
    longest = max(stretches.values(), key=len, default=[])
    # Each section is loaded the first time it's opened, and then kept, so only
    # the second half counts.
    settled = [p for p in longest if p[0] >= (longest[0][0] + longest[-1][0]) / 2]
    if len(settled) < 3 or settled[-1][0] - settled[0][0] < least:
        return None
    slope = statistics.linear_regression([m / 60 for m, _ in settled], [mb for _, mb in settled]).slope
    return slope, settled[-1][0] - settled[0][0]


def report(finished):
    beats = app.beats[:SETTLED]
    counted, unsent = {}, beats[-1]["unsent"] if beats else 0
    for beat in beats:
        counted[beat["launch"]] = beat["counted"]
    total = sum(counted.values())
    # A play can be on its way at any moment, so what's compared has to settle.
    heard = HEARD or ask("/mock/heard")
    points = memory_by_time()
    grew = growth(app.kept, 15) or (growth(points, 1) if len(app.kept) < 5 else None)
    if heard["twice"]:
        problem(f"{heard['twice']} plays were reported twice")
    if heard["total"] + unsent != total:
        problem(f"{total} plays were counted, but the server has {heard['total']} and {unsent} are waiting")
    # Less than this can be chance in a short run, and in a long one it's
    # sections still being opened for the first time. Each connection to
    # /ws that has closed also keeps about 18 KB, which is the system's.
    limit = 10 if grew and app.kept and grew[1] >= 120 else 40
    if grew and grew[0] > limit and grew[0] * grew[1] / 60 > 8:
        problem(f"memory grows by {grew[0]:.0f} MB an hour")
    if points and max(p[2] for p in points) > 500:
        problem(f"memory reached {max(p[2] for p in points):.0f} MB")
    outages = sum("the server is" in e[1] for e in events)
    facts = [("Ran for", clock(finished)), ("Songs heard", len(app.songs)), ("Plays reported", heard["total"]), ("Server trouble", f"{outages} times"),
             ("Memory", f"{points[-1][2]:.0f} MB at the end, {max(p[2] for p in points):.0f} MB at most" if points else "unknown"),
             ("In use, without pictures", f"{app.kept[0][2]:.0f} MB at first, {app.kept[-1][2]:.0f} MB at the end" if app.kept else "not measured"),
             ("Growth", f"{grew[0]:+.1f} MB an hour" if grew else "too short to say"),
             ("Songs on disk", f"{max((b['files'] for b in app.beats), default=0)} at most, {max((b['fileBytes'] for b in app.beats), default=0) / 1e6:.0f} MB"),
             ("Choices", f"seed {options.seed}")]
    text = html.escape
    verdict = "No problems" if not problems else f"{len(problems)} problem{'s' * (len(problems) != 1)}"
    page = f"""<!doctype html><meta charset="utf-8"><meta name="viewport" content="width=device-width"><title>Overnight test: {verdict}</title>
<style>:root{{color-scheme:light dark;--ink:#1c1c1e;--soft:#6b6b70;--line:#d9d9de;--back:#fff;--mark:#2a78d6;--bad:#c2341d}}
@media(prefers-color-scheme:dark){{:root{{--ink:#f2f2f4;--soft:#a0a0a8;--line:#3a3a40;--back:#17171a;--mark:#3987e5;--bad:#ff7a61}}}}
body{{font:16px/1.5 -apple-system,sans-serif;color:var(--ink);background:var(--back);max-width:860px;margin:40px auto;padding:0 20px}}
h1{{font-size:30px;margin:0}}h2{{font-size:19px;margin:36px 0 8px}}p{{margin:4px 0;color:var(--soft)}}td{{padding:5px 28px 5px 0;vertical-align:top;border-bottom:1px solid var(--line)}}
td:first-child{{color:var(--soft);white-space:nowrap}}.bad{{color:var(--bad)}}img{{width:100%;max-width:420px;border-radius:8px;margin:8px 0 18px}}svg{{width:100%;height:auto}}svg text{{fill:var(--soft);font-size:12px}}</style>
<h1 class="{'bad' if problems else ''}">{verdict}</h1><p>{time.strftime('%B %-d, %Y, %-I:%M %p', time.localtime(started))}</p>
<h2>What happened</h2><table>{''.join(f'<tr><td>{a}</td><td>{text(str(b))}</td></tr>' for a, b in facts)}</table>
<h2>Memory over time</h2>{chart(points)}"""
    if problems:
        page += "<h2>Problems</h2>" + "".join(f'<p class="bad">{clock(t)} &nbsp;{text(what)}</p>{f'<img src="{picture}" alt="The screen at that moment">' if (OUT / picture).exists() else ''}' for t, what, picture in problems)
    page += "<h2>Everything that was done</h2><table>" + "".join(f"<tr><td>{clock(t)}</td><td>{text(what)}</td></tr>" for t, what in events) + "</table>"
    (OUT / "report.html").write_text(page)
    print(f"\n{verdict}")
    for name, value in facts:
        print(f"  {name}: {value}")
    for t, what, _ in problems:
        print(f"  {clock(t)} {what}")
    print(f"  Report: {OUT / 'report.html'}")


def chart(points):
    if len(points) < 2:
        return "<p>Too short for a chart.</p>"
    left, right, top, bottom = 52, 840, 12, 220
    last, most = max(points[-1][1], 1), max(p[2] for p in points)
    step = next(s for s in (50, 100, 200, 500, 1000, 5000) if most / s <= 5)
    ceiling = step * (int(most / step) + 1)
    x = lambda minute: left + (right - left) * minute / last
    y = lambda megabytes: bottom - (bottom - top) * megabytes / ceiling
    grid = "".join(f'<line x1="{left}" x2="{right}" y1="{y(v)}" y2="{y(v)}" stroke="var(--line)"/><text x="{left - 8}" y="{y(v) + 4}" text-anchor="end">{v}</text>' for v in range(0, ceiling + 1, step))
    gap = next(g for g in (1, 2, 5, 10, 15, 30, 60, 120) if last / g <= 9)
    grid += "".join(f'<text x="{x(m)}" y="{bottom + 20}" text-anchor="middle">{m // 60}:{m % 60:02}</text>' for m in range(0, last + 1, gap))
    # A line for each time the app was started.
    lines = "".join('<polyline fill="none" stroke="var(--mark)" stroke-width="2" stroke-linejoin="round" points="' + " ".join(f"{x(m):.1f},{y(mb):.1f}" for l, m, mb in points if l == launch) + '"/>' for launch in sorted({p[0] for p in points}))
    lines += "".join(f'<circle cx="{x(m):.1f}" cy="{y(mb):.1f}" r="4" fill="var(--back)" stroke="var(--mark)" stroke-width="2"><title>{mb:.0f} MB in use, without pictures</title></circle>' for _, m, mb in app.kept if m <= last)
    marks = "".join(f'<circle cx="{x((t - started) / 60):.1f}" cy="{top + 4}" r="5" fill="var(--bad)"><title>{html.escape(what)}</title></circle>' for t, what, _ in problems)
    return f'<svg viewBox="0 0 860 250" role="img" aria-label="Memory used, in megabytes, by hours and minutes">{grid}{lines}{marks}</svg><p>Megabytes, by hours and minutes. Rings are what’s in use when cached pictures are put away. Red dots are problems.</p>'


def clean_up():
    for helper in helpers:
        if helper.poll() is None:
            helper.terminate()
    DEVICE.put_away()


signal.signal(signal.SIGTERM, lambda *_: sys.exit(1))
set_up()
try:
    started = time.time()
    END = started + options.hours * 3600
    note(f"starts, with seed {options.seed}")
    app.launch()
    app.play(1)
    app.watch(20)
    while time.time() < END:
        if options.quiet_only or options.plant:
            app.watch(END - time.time())
            break
        if options.outages:
            dice.choices([listens, loses_the_server, runs_dry], [5, 25, 70])[0]()
            app.measure()
            continue
        if options.fades:
            listens()
            app.measure()
            continue
        dice.choices([listens, fiddles, looks_around, loses_the_server, presses_buttons], [34, 16, 14, 24, 12])[0]()
        app.measure()
    # The plays that were waiting get their chance.
    app.watch(15)
    app.expects_music = False
    app.tell(type="pause")
    app.watch(12)
    HEARD, SETTLED = ask("/mock/heard"), len(app.beats)
    finished = time.time()
    if DEVICE.alive():
        app.look_for_leaks()
    if options.hours >= 0.5 and not options.plant:
        loses_its_session()
    report(finished)
except KeyboardInterrupt:
    note("stopped early")
    report(time.time())
finally:
    clean_up()
sys.exit(bool(problems))
