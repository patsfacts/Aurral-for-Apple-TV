#!/usr/bin/env python3
"""Looks at what changed, says which tests that needs, and runs them.

    Tools/check.py                  whatever changed since the last check that passed
    Tools/check.py --plan           only says what it would run, and why
    Tools/check.py quick            the short set, whatever changed
    Tools/check.py full             the full regression, for a release
    Tools/check.py --tv "Living Room"   also on that real Apple TV, which it takes over for about 20 minutes

    --since REF     compares with that commit or tag instead
    --again         repeats what already passed on exactly this code

TESTING.md has the reasons behind the choices. Everything runs against made-up
servers on this Mac. If something fails, fix it and run the same command: it
picks up where it stopped.
"""
import argparse, json, os, re, signal, socket, subprocess, sys, tempfile, time
from datetime import datetime
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
OUT = ROOT / "build/check"

# What a change to each file can break. The first pattern that fits counts.
#   docs       nothing
#   look       only how something looks, which no test can judge
#   shared     every page
#   server     what's asked of Aurral
#   playback   the music
#   memory     what's kept after leaving a page
#   lists      a list that can change while it's open, where a real Apple TV has found more
#   unit       only the unit tests
#   test…      that test of the robot
AREAS = [
    (r"Tools/(check|tv_copy|real_servers|testflight)\..*|docs/.*|\.github/.*|icon/.*|[^/]*\.md|LICENSE|\.gitignore", "docs"),
    (r"Tools/soak\.py|Robot/SoakTests\.swift", "soak"),
    (r"Tools/mock_server\.py|Robot/(Open|Play|Playlist|SignIn|Scroll|Menu|Preview|People)Tests\.swift", "quick"),
    (r"Robot/RealServerTests\.swift", "real"),
    (r"Tools/robot\.sh|Robot/.*|App/Support/Robot\.swift", "shared"),
    (r"Packages/.*/Tests/.*", "unit"),

    (r"App/Screens/AboutScreen\.swift", "testArtist"),
    (r"App/Screens/ActivityScreen\.swift", "testActivity testReview lists"),
    (r"App/Screens/AlbumScreen\.swift", "testAlbum"),
    (r"App/Screens/ArtistScreen\.swift", "testArtist"),
    (r"App/Screens/CatalogScreens\.swift", "testDiscover testReleases"),
    (r"App/Screens/DecadeScreen\.swift", "testLibrary"),
    (r"App/Screens/DevicesScreen\.swift", "testDevices"),
    (r"App/Screens/DiscoverScreen\.swift", "testDiscover testExplore testReleases testTrending"),
    (r"App/Screens/EqualizerScreen\.swift", "testEqualizer"),
    (r"App/Screens/ExtrasScreens\.swift", "testAlbum testArtist"),
    (r"App/Screens/FavoritesScreen\.swift", "testFavorites"),
    (r"App/Screens/GridScreens\.swift", "testAlbums testArtists testGenres"),
    (r"App/Screens/GuessScreen\.swift", "testGuess"),
    (r"App/Screens/LibraryScreen\.swift", "testLibrary"),
    (r"App/Screens/ListeningScreen\.swift", "testListening"),
    (r"App/Screens/LyricsScreen\.swift", "testLyrics"),
    (r"App/Screens/NowPlayingScreen\.swift", "testPlayer testUpNext testSignalPath lists"),
    (r"App/Screens/PlaylistScreens\.swift", "testPlaylists testPlaylist testFlows lists"),
    (r"App/Screens/Scrubber\.swift", "testPlayer"),
    (r"App/Screens/SearchScreen\.swift", "quick look"),
    (r"App/Screens/SettingsScreen\.swift", "testSettings"),
    (r"App/Screens/SignInScreen\.swift", "server"),
    (r"App/Screens/SongsScreen\.swift", "testTracks"),
    (r"App/Screens/(Visualizer|Wrapped)Screen\.swift", "quick look"),
    (r"App/Support/(Weather|Snowbank|Drift|DriftingSong|CoverWall|VisualizerView|VisualizerHint|Screensaver)\.swift", "quick look"),
    (r"App/Support/ActivityMonitor\.swift", "testActivity lists"),
    (r"App/Support/(PlayReporter|Connect|SleepTimer|LeftOff)\.swift", "playback"),
    (r"App/Support/ImageStore\.swift", "memory"),
    (r"App/Resources/.*|TopShelf/.*", "quick look"),

    (r"Packages/AurralKit/Sources/.*/Quiz\.swift", "testGuess"),
    (r"Packages/AurralKit/Sources/.*/Decades\.swift", "testLibrary"),
    (r"Packages/AurralKit/Sources/.*/Lyrics\.swift", "testLyrics"),
    (r"Packages/AurralKit/Sources/.*/(Wrapped|Surprise)\.swift", "quick look"),
    (r"Packages/AurralKit/Sources/.*/Connect\.swift", "server playback"),
    (r"Packages/AurralKit/.*", "server"),
    (r"Packages/PlaybackKit/.*", "playback"),
    # Anything not named here could be used anywhere, so it counts as shared.
    (r".*", "shared"),
]
# Changing this many lines of one of these is a rewrite.
DELICATE, REWRITE = r"Packages/PlaybackKit/Sources/.*/(PlayQueue|Player|CustomEngine|SystemEngine)\.swift|App/(Screens/MainScreen|Support/PageHost)\.swift", 150
APP = ["App", "Shared", "TopShelf", "Packages/AurralKit/Sources", "Packages/PlaybackKit/Sources", "project.yml"]
CHANGES_UNTIL_FULL, DAYS_UNTIL_FULL = 5, 14


def git(*command, **more):
    done = subprocess.run(["git", *command], capture_output=True, text=True, cwd=ROOT, **more)
    if done.returncode:
        sys.exit(f"git {command[0]}: {done.stderr.strip()}")
    return done.stdout.strip()


def has(ref):
    return subprocess.run(["git", "cat-file", "-e", ref + "^{tree}"], capture_output=True, cwd=ROOT).returncode == 0


def snapshot():
    """The files as they are now, committed or not. Leaves Git's own list of staged files alone."""
    with tempfile.TemporaryDirectory() as folder:
        index = Path(folder, "index")
        environment = os.environ | {"GIT_INDEX_FILE": str(index)}
        git("read-tree", "HEAD", env=environment)
        git("add", "-A", env=environment)
        return git("write-tree", env=environment)


def changes(before, after):
    """Each changed file, with how many lines."""
    found = {}
    for line in git("diff", "--numstat", "--no-renames", before, after).splitlines():
        added, removed, path = line.split("\t")
        found[path] = 0 if added == "-" else int(added) + int(removed)
    return found


def areas(path):
    return next(kinds for pattern, kinds in AREAS if re.fullmatch(pattern, path)).split()


# What passed, and on which version of the files. Kept inside .git, so it stays on this Mac.

class Record:
    def __init__(self):
        self.path = Path(ROOT, git("rev-parse", "--git-common-dir"), "aurral-checks.json")
        try:
            self.all = json.loads(self.path.read_text())
        except (OSError, ValueError):
            self.all = {}

    def __getitem__(self, key):
        return self.all.get(key)

    def __setitem__(self, key, value):
        self.all[key] = value
        self.path.write_text(json.dumps(self.all, indent=1))

    def passed(self, part, tree):
        """Only documents may have changed since."""
        then = (self["parts"] or {}).get(part)
        return bool(then) and has(then) and all(areas(p) == ["docs"] for p in changes(then, tree))

    def add(self, parts, tree):
        self["parts"] = (self["parts"] or {}) | dict.fromkeys(parts, tree)


def robot_tests():
    quick = re.search(r"^QUICK=\((.*)\)$", (ROOT / "Tools/robot.sh").read_text(), re.M)[1].split()
    walks = ["WalkTests/" + name for name in re.findall(r"func (test\w+)", (ROOT / "Robot/WalkTests.swift").read_text())]
    return quick, walks


class Plan:
    def __init__(self):
        self.level = "Nothing"
        self.why = []
        self.unit = False
        self.robot = []
        self.real = False
        self.hours = 0
        self.tv = False
        self.look = []


def plan_for(changed):
    plan, (quick, walks) = Plan(), robot_tests()
    kinds = {}
    for path in changed:
        for kind in areas(path):
            kinds.setdefault(kind, []).append(path)
    kinds.pop("docs", None)
    if not kinds:
        return plan

    def names(kind):
        files = list(dict.fromkeys(Path(p).name for p in kinds[kind]))
        return ", ".join(files[:3]) + (f" and {len(files) - 3} more" if len(files) > 3 else "")


    rewritten = [p for p, lines in changed.items() if re.fullmatch(DELICATE, p) and lines >= REWRITE]
    if "playback" in kinds and "shared" in kinds:
        return full_plan([f"both the music ({names('playback')}) and what many pages depend on ({names('shared')}) changed"])
    if rewritten:
        return full_plan([f"much of {Path(p).name} changed ({changed[p]} lines)" for p in rewritten])

    plan.level, plan.unit = "Quick", True
    if set(kinds) == {"unit"}:
        plan.level = "Unit tests"
        plan.why.append(f"only unit tests changed ({names('unit')})")
        return plan
    pages = sorted(k for k in kinds if k.startswith("test"))
    plan.robot = quick + [w for w in walks if w.split("/")[1] in pages]
    if pages:
        plan.why.append("these pages changed: " + ", ".join(p[4:] for p in pages))
    if "shared" in kinds:
        plan.robot = quick + walks
        plan.why.append(f"many pages depend on {names('shared')}")
    if "server" in kinds:
        plan.robot, plan.real = quick + walks, True
        plan.why.append(f"the app talks to the server through {names('server')}")
    if "real" in kinds:
        plan.real = True
        plan.why.append("the tests with real servers changed")
    for kind, reason in (("playback", "the music depends on"), ("memory", "what stays in memory depends on")):
        if kind in kinds:
            plan.hours = 0.5
            plan.why.append(f"{reason} {names(kind)}")
    if "soak" in kinds:
        plan.hours = max(plan.hours, 0.1)
        plan.why.append("the listening test changed")
    if "lists" in kinds:
        plan.tv = True
        plan.why.append(f"a list can change while it’s open in {names('lists')}")
    if "look" in kinds:
        plan.look = kinds["look"]
        plan.why.append(f"only you can judge the look of {names('look')}")
    if len(plan.robot) > len(quick) or plan.real or plan.hours or plan.tv:
        plan.level = "Targeted"
    plan.why = plan.why or ["the app’s tests changed"]
    return plan


def full_plan(why):
    plan, (quick, walks) = Plan(), robot_tests()
    plan.level, plan.why = "Full regression", why
    plan.unit = plan.real = plan.tv = True
    plan.robot, plan.hours = quick + walks, 1
    return plan


def tools():
    """A new Xcode or tvOS is a reason for a full regression."""
    return subprocess.run(["xcodebuild", "-version"], capture_output=True, text=True).stdout.split("\n")[0] + ", " + (re.findall(r"tvOS [\d.]+", subprocess.run(["xcrun", "simctl", "list", "runtimes"], capture_output=True, text=True).stdout) or ["no tvOS"])[-1]


def full_is_due(record):
    last = record["full"]
    if not last or not has(last["commit"]):
        return "there hasn’t been one yet"
    count = len(git("rev-list", last["commit"] + "..HEAD", "--", *APP).split())
    days = (time.time() - last["at"]) / 86400
    if count >= CHANGES_UNTIL_FULL:
        return f"{count} changes to the app since the last one"
    if count and days >= DAYS_UNTIL_FULL:
        return f"the last one was {days:.0f} days ago"
    if last["tools"] != tools():
        return f"it ran with {last['tools']}, and this Mac now has {tools()}"


# Running.

running = []


def start(name, *command, **environment):
    log = open(OUT / f"{name}.log", "w")
    process = subprocess.Popen([str(c) for c in command], stdout=log, stderr=subprocess.STDOUT, stdin=subprocess.DEVNULL, cwd=ROOT, env=os.environ | environment, start_new_session=True)
    running.append(process)
    return process


def stop_everything():
    for process in running:
        if process.poll() is None:
            try:
                os.killpg(process.pid, signal.SIGTERM)
                process.wait(20)
            except (ProcessLookupError, PermissionError, subprocess.TimeoutExpired):
                pass


def said(name):
    return (OUT / f"{name}.log").read_text(errors="replace")


def is_taken(port):
    with socket.socket() as s:
        return s.connect_ex(("127.0.0.1", port)) == 0


def free_port():
    with socket.socket() as s:
        s.bind(("127.0.0.1", 0))
        return s.getsockname()[1]


def simulators_are_busy():
    """robot.sh, soak.py and real_servers.py use the same ones, whoever started them."""
    return any(map(is_taken, (*range(3920, 3924), *range(3931, 3935)))) or subprocess.run(["pgrep", "-f", "bin/xcodebuild test-without-building"], capture_output=True).returncode == 0


def step(text, simulators=True):
    print(f"\n{datetime.now():%H:%M}  {text}", flush=True)
    gives_up, waited = time.time() + 45 * 60, False
    while simulators and simulators_are_busy():
        if not waited:
            print("       Waiting for another test to finish", flush=True)
        if time.time() > gives_up:
            sys.exit("       It’s still going after 45 minutes. Run this again later.")
        waited = True
        time.sleep(5)


def run_unit():
    """Returns what went wrong, as every step here does."""
    port = free_port()
    server = start("mock-server", sys.executable, "Tools/mock_server.py", port)
    for _ in range(50):
        if is_taken(port):
            break
        time.sleep(0.1)
    tests = {kit: start(kit, "swift", "test", "--package-path", f"Packages/{kit}", MOCK_SERVER=f"http://127.0.0.1:{port}") for kit in ("AurralKit", "PlaybackKit")}
    wrong = []
    for kit, process in tests.items():
        failed, text = process.wait(), said(kit)
        summary = re.search(r"Test run with (\d+) tests?.* passed", text)
        # Both, as a run without any tests ends well too.
        if failed or not summary or summary[1] == "0":
            details = [re.sub(r"\s+", " ", l)[2:220] for l in text.splitlines() if re.match(r"✘ Test .*recorded an issue", l) or "error:" in l]
            wrong += [f"{kit}: {d}" for d in dict.fromkeys(details[:8])] or [f"{kit} didn’t finish. See build/check/{kit}.log"]
        else:
            print(f"       {kit}: {summary[1]} tests passed", flush=True)
    os.killpg(server.pid, signal.SIGTERM)
    return wrong


def run_robot(name, tests, record, tree, **environment):
    failed = start(name, "Tools/robot.sh", *tests, **environment).wait()
    text = said(name)
    results = dict(re.findall(r"^(\w+/\w+) (passed|failed)", text, re.M))
    good = [t for t in tests if results.get(t) == "passed"]
    record.add([f"{name}:{t}" for t in good], tree)
    print(f"       {len(good)} of {len(tests)} passed", flush=True)
    if not failed and len(good) == len(tests):
        return []
    wrong = re.findall(r"^ROBOT (.*)", text, re.M) + [f"{t} {results.get(t, 'never finished')}" for t in tests if t not in good]
    return wrong if results else [text.strip()[-600:] or "the robot didn’t start"]


def run_listening(hours):
    seed = int(time.time()) % 90000
    listeners = {f"listening-{n}": start(f"listening-{n}", sys.executable, "Tools/soak.py", hours, "--built", "--robot", n, "--seed", seed + n) for n in (1, 2)}
    wrong = []
    trouble = 0
    for name, process in listeners.items():
        failed, text = process.wait(), said(name)
        report = (re.findall(r"Report: (.*)", text) or [f"build/check/{name}.log"])[-1].replace(f"{ROOT}/", "")
        trouble += int((re.findall(r"Server trouble: (\d+)", text) or ["0"])[-1])
        if failed or "No problems" not in text:
            wrong += [f"{p}  ({report})" for p in re.findall(r" PROBLEM (.*)", text)] or [f"the listening test ended early: {text.strip()[-300:]}"]
        else:
            print(f"       No problems: {report}", flush=True)
    if not wrong and not trouble and hours >= 0.5:
        wrong = ["neither run ever lost the server, so that wasn’t tested. Run this again"]
    return wrong


def real_servers():
    """The versions the app should work with, whether they're running, and whether they could be without a download."""
    sys.path.insert(0, str(ROOT / "Tools"))
    sys.dont_write_bytecode = True
    from real_servers import IMAGE, VERSIONS
    versions = [v for v in VERSIONS if v == "nightly" or tuple(map(int, v.split("."))) >= (3, 5)]
    docker = lambda *command: subprocess.run(["docker", *command], capture_output=True, text=True)
    try:
        up = set(docker("ps", "--format", "{{.Names}}").stdout.split())
        here = all(docker("image", "inspect", IMAGE + v).returncode == 0 for v in versions)
    except FileNotFoundError:
        up, here = set(), False
    return versions, all(f"aurral-test-{v}" in up for v in versions), here, any(n.startswith("aurral-test") for n in up)


def run_real(versions, are_up):
    if not are_up and start("real-servers-up", sys.executable, "Tools/real_servers.py", "up", *versions).wait():
        return [f"the servers didn’t start: {said('real-servers-up').strip()[-300:]}"]
    try:
        if not are_up and (silent := re.findall(r"^(\S+): .* 0 of \d+ songs", said("real-servers-up"), re.M)):
            return [f"{' and '.join(silent)} found no music. Can Docker see this folder?"]
        failed = start("real-servers", sys.executable, "Tools/real_servers.py", "test", *versions).wait()
    finally:
        if not are_up:
            start("real-servers-down", sys.executable, "Tools/real_servers.py", "down", *versions).wait()
    text = said("real-servers")
    if failed:
        return [l.strip() for l in text.splitlines() if l.strip()][-12:] or ["the tests with real servers didn’t run"]
    print("       " + ", ".join(versions) + ": fine", flush=True)
    return []


def main():
    options = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    options.add_argument("level", nargs="?", choices=["quick", "full"])
    options.add_argument("--plan", action="store_true", help="only say what would run")
    options.add_argument("--since", metavar="REF", help="compare with this commit or tag")
    options.add_argument("--until", metavar="REF", help="with --plan and --since: up to this one, instead of the files as they are now")
    options.add_argument("--tv", metavar="NAME", help="a real Apple TV, by name")
    options.add_argument("--again", action="store_true", help="also repeat what passed already")
    options = options.parse_args()
    if options.until and not (options.plan and options.since):
        sys.exit("--until only goes with --plan and --since.")
    if not Path(subprocess.run(["xcode-select", "-p"], capture_output=True, text=True).stdout.strip(), "Platforms/AppleTVSimulator.platform").exists():
        os.environ.setdefault("DEVELOPER_DIR", "/Applications/Xcode.app/Contents/Developer")

    record, commit = Record(), git("rev-parse", "HEAD")
    tree = git("rev-parse", options.until + "^{tree}") if options.until else snapshot()
    if options.since:
        before, since = git("rev-parse", options.since + "^{tree}"), options.since
    elif record["checked"] and has(record["checked"]):
        before, since = record["checked"], "the last check that passed"
    else:
        # The first time: what hasn't been pushed, or else the last commit.
        base = next((r for r in ("origin/main", "HEAD~1") if has(r) and changes(git("rev-parse", r + "^{tree}"), tree)), "HEAD")
        before, since = git("rev-parse", base + "^{tree}"), base

    if options.level == "full":
        plan = full_plan(["you asked for it"])
    elif options.level == "quick":
        plan = Plan()
        plan.level, plan.why, plan.unit, plan.robot = "Quick", ["you asked for it"], True, robot_tests()[0]
    else:
        changed = changes(before, tree)
        print(f"{len(changed)} file{'s' * (len(changed) != 1)} changed since {since}.")
        plan = plan_for(changed)
    if options.tv and plan.level != "Nothing":
        plan.tv = True
    # What earlier checks couldn't do, for want of a TV or the servers.
    owed = set(record["owed"] or []) if not options.level and not options.until else set()
    if owed:
        plan.tv, plan.real = plan.tv or "tv" in owed, plan.real or "real" in owed
        plan.why.append("an earlier check left something out")
        plan.level = "Targeted" if plan.level in ("Nothing", "Unit tests", "Quick") else plan.level

    # What passed on exactly this code needn't run twice.
    passed = lambda part: not options.again and record.passed(part, tree)
    quick = robot_tests()[0]
    unit = plan.unit and not passed("unit")
    robot = [t for t in plan.robot if not passed(f"robot:{t}")]
    real = plan.real and not passed("real")
    hours = 0 if any(passed(f"listening:{h}") for h in (0.1, 0.5, 1) if h >= plan.hours) else plan.hours
    # robot.sh leaves that one out on a real Apple TV, and says why.
    tv = [t for t in quick if t != "SignInTests/testSaysWhenAnAddressLeadsElsewhere" and not passed(f"robot-tv:{t}")] if plan.tv else []

    versions, are_up, are_here, some_up = real_servers() if real else ([], False, False, False)
    left = []
    if real and not are_up and not are_here:
        left.append("Real Aurral servers: needs Docker, and downloads about 1 GB the first time. Run python3 Tools/real_servers.py up, then this again.")
    elif real and not are_up and some_up:
        left.append("Real Aurral servers: some are running, but not " + " and ".join(versions) + ". Stop them with python3 Tools/real_servers.py down, then run this again.")
    can_real = real and (are_up or are_here and not some_up)
    if tv and not options.tv:
        left.append('A real Apple TV: run this again with --tv and its name, such as --tv "Living Room". It takes over the TV for about 20 minutes. After a restart, pick a user on it first.')
    if plan.level == "Full regression":
        left.append("The hand checks in TESTING.md, before a release. A feature release also needs a night: Tools/soak.py 8")
    if plan.look:
        left.append("Look at it once yourself: " + ", ".join(Path(p).name for p in plan.look))

    print(f"\n{plan.level}" + (", because " + "; ".join(plan.why) if plan.why else ": no tests needed") + ".")
    steps = []
    if unit:
        steps.append(("Unit tests", 1))
    if robot:
        walks = len([t for t in robot if t.startswith("WalkTests")])
        steps.append((f"The robot: {len(robot)} test{'s' * (len(robot) != 1)}", 13 if walks > 15 else 6 + walks * 0.7))
    if can_real:
        steps.append(("Real Aurral servers: " + " and ".join(versions), 5))
    if hours:
        steps.append((f"Listening for {hours * 60:.0f} minutes, in two simulators", hours * 60 + 2))
    if tv and options.tv:
        steps.append((f"The robot on {options.tv}", 20))
    for name, _ in steps:
        print(f"  • {name}")
    if steps:
        minutes = round(sum(m for _, m in steps))
        print(f"  About {minutes} minute{'s' * (minutes != 1)}.")
    elif plan.level != "Nothing":
        print("  All of it that can run now has already passed on this code." if left else "  All of it has already passed on this code.")
    due = None if options.until or plan.level == "Full regression" else full_is_due(record)

    def finish(wrong):
        if left:
            print("\nLeft for you:\n" + "\n".join(f"  • {l}" for l in left))
        if due:
            print(f"\nA full regression is due: {due}. Tools/check.py full")
        return wrong

    if options.plan:
        finish(False)
        return 0
    if steps:
        OUT.mkdir(parents=True, exist_ok=True)
        subprocess.Popen(["caffeinate", "-is", "-w", str(os.getpid())])

    wrong, began = {}, time.time()

    def do(name, problems, *parts):
        if problems:
            wrong[name] = problems
            print("\n".join(f"       ✘ {p}" for p in problems), flush=True)
        else:
            record.add(parts, tree)

    if unit:
        step("Unit tests", simulators=False)
        do("Unit tests", run_unit(), "unit")
    if robot:
        step("The robot")
        do("The robot", run_robot("robot", robot, record, tree))
    if can_real and not wrong:
        step("Real Aurral servers")
        do("Real servers", run_real(versions, are_up), "real")
    if tv and options.tv and not wrong:
        step(f"The robot on {options.tv}")
        do(f"The robot on {options.tv}", run_robot("robot-tv", tv, record, tree, TV=options.tv))
    # An hour of listening says little about something that's broken already.
    if hours and not wrong:
        step("Listening")
        do("Listening", run_listening(hours), f"listening:{hours}")

    # Files that changed along the way weren't tested, at least not by everything.
    moved = [p for p in changes(tree, snapshot()) if areas(p) != ["docs"]] if steps else []
    minutes = (time.time() - began) / 60
    if wrong:
        print(f"\n✘ Failed after {minutes:.0f} minutes: {', '.join(wrong)}. The logs are in build/check.")
        finish(True)
        return 1
    if moved:
        print(f"\n✘ Everything passed, but {', '.join(Path(p).name for p in moved[:3])} changed meanwhile. Run this again.")
        return 1
    if steps:
        print(f"\n✔ Passed in {minutes:.0f} minutes.")
    skipped = [name for name, is_left in (("real", real and not can_real), ("tv", tv and not options.tv)) if is_left]
    if options.level != "quick" and not options.since:
        record["checked"], record["owed"] = tree, skipped
    if plan.level == "Full regression" and not skipped:
        record["full"] = {"commit": commit, "at": time.time(), "tools": tools()}
        print("That was a full regression.")
    finish(False)
    return 0


if __name__ == "__main__":
    signal.signal(signal.SIGTERM, lambda *_: sys.exit(1))
    try:
        sys.exit(main())
    except KeyboardInterrupt:
        print("\nStopped.")
        sys.exit(1)
    finally:
        stop_everything()
