# Testing

How much to test, by what changed and what it's for. The aim is an answer in a few minutes for most changes, and long runs only where they find things that short ones can't.

## One command

This looks at what changed since the last check that passed, says what that needs and why, and runs it:

```bash
Tools/check.py
```

Before a release, run the full regression. With `--tv`, it also takes over that Apple TV for about 20 minutes. After a restart, pick a user on the TV first:

```bash
Tools/check.py full --tv "Living Room"
```

- `--plan` only says what it would run.
- If something fails, fix it and run the same command. What already passed on exactly the same code isn't repeated.
- What it can't do, it lists at the end: a real Apple TV without `--tv`, real servers that haven't been downloaded, and anything only a person can judge. It remembers the first two for next time.
- It says when a full regression is due, but only starts one by itself when the change calls for it.
- It goes by which files changed, so it can't tell a small edit from a risky one. If you know better, use `full`.

The rest of this page is what it goes by.

## Running one kind of test

**Unit tests.** Start the pretend server with `python3 Tools/mock_server.py`, then run these in another terminal. Without `MOCK_SERVER`, the tests that need a server are skipped.

```bash
MOCK_SERVER=http://127.0.0.1:3901 swift test --package-path Packages/AurralKit
```

```bash
MOCK_SERVER=http://127.0.0.1:3901 swift test --package-path Packages/PlaybackKit
```

**The robot** works the app with the remote, in simulators it makes for itself, against pretend servers it starts and stops. Add `all` to press every button it can find.

```bash
Tools/robot.sh
```

**Listening** goes on for as many hours as you give it, with random button presses and server trouble along the way. It keeps the Mac awake, plays without sound, and leaves a report in `build/soak`.

```bash
Tools/soak.py 8
```

**On a real Apple TV**, which has to be paired with Xcode and on the same network as the Mac. Both install a separate app, "Aurral Test", so yours isn't touched, and they take over the TV while they run.

```bash
TV="Living Room" Tools/robot.sh
```

```bash
Tools/soak.py 8 --tv "Living Room"
```

**Real Aurral servers** of several versions, including the nightly, need Docker. The first time downloads about 1 GB. Each server gets made-up music, and none of them can reach the internet. `down` stops them.

```bash
Tools/real_servers.py up
```

```bash
Tools/real_servers.py test
```

```bash
Tools/real_servers.py down
```

## The four levels

| Level | What runs | Time | When |
|---|---|---|---|
| **1. Quick** | Unit tests for both packages, then `Tools/robot.sh` | About 7 minutes | Every change to the app |
| **2. Targeted** | Quick, plus the tests for the area that changed | 6 to 40 minutes | Most changes. See the next table |
| **3. Full regression** | Unit tests, `Tools/robot.sh all`, one hour of listening in two simulators, the quick robot on a real Apple TV, and `python3 Tools/real_servers.py test` | At least 1½ hours, unattended | Every release, and when a threshold below is reached |
| **4. Overnight** | Eight hours of listening in a simulator, and on a real Apple TV when the TV is free | A night | Bigger releases, and risky playback changes |

Changes to documents only need no tests.

## Small changes: what to add to Quick

Go by the riskiest thing touched. If several rows apply, do all of them.

| What changed | Add | Extra time |
|---|---|---|
| Text, colors, pictures, or a visualizer | Look at it once in the simulator | A minute |
| One page | That page's walk, such as `Tools/robot.sh WalkTests/testAlbum` | 1 to 3 minutes |
| Playlist editing, or any list that refreshes while it's open | Its walk, and the quick robot on a real Apple TV | 5 to 10 minutes |
| Something many pages share: the menu, tabs, lists, buttons, page navigation, `AppModel` | `Tools/robot.sh all` | About 12 minutes |
| Talking to the server, or signing in | `Tools/robot.sh all`, and `python3 Tools/real_servers.py test` | 12 minutes, plus the real servers |
| Playback: `PlaybackKit`, play counts, Connect, outages | 30 minutes of listening in two simulators, with different seeds | 30 minutes |
| Memory: pictures, caches, anything kept after leaving a page | The same 30 minutes | 30 minutes |
| The tests themselves | The test that changed, and a problem planted on purpose to see that it's noticed | 5 to 10 minutes |

A bug fix also needs a test that fails without the fix, where that's possible.

## What full regression means

Regression testing asks whether anything that used to work has stopped working. Here that's:

1. **The rules**: every unit test in `AurralKit` and `PlaybackKit`.
2. **Every page**: each one opens, every button can be reached, and Back returns to the right place.
3. **The main jobs**: sign in, search, play from each kind of page, use the player, edit a playlist.
4. **Lasting**: music keeps going through skips, server trouble and an hour of use, every play is counted once, and memory stays flat.
5. **A real Apple TV**: the main jobs again, on the device, where timing is different.
6. **Real Aurral servers**: the app against each version it should work with, with made-up music and no internet.
7. **Every bug fixed before**: its test is part of one of the sets above.

## When to run it

Run the full regression when **any one** of these is true:

- A release is about to go out, of any kind except an urgent fix.
- One change touches both playback and something many pages share.
- The queue, an audio engine or page navigation is rewritten, not just adjusted.
- Xcode, tvOS or the oldest supported Aurral version changes.
- **Five** changes to the app have landed since the last full regression, or **two weeks** have passed with at least one.
- A serious bug got past Quick and Targeted. That means other things may have too.

Otherwise, Targeted is enough. A small change to a shared file isn't a reason on its own: `robot.sh all` covers it in 12 minutes.

## Releases

| Release | Example | Before it goes out |
|---|---|---|
| **Save point** | A `save/…` tag | Targeted |
| **Urgent fix** | 0.2.1, for a crash or no music | Targeted for that area, the quick robot on a real Apple TV, and the first three hand checks. Full regression within a day |
| **Small release** | 0.2.1, fixes only | Full regression and the hand checks. Overnight if playback changed |
| **Feature release** | 0.3 | Full regression, overnight in a simulator, and the hand checks. Overnight on a real Apple TV if playback changed |
| **Major release** | 1.0, a new tvOS, or the first public version | All of the above, both overnights whatever changed, every supported Apple TV, and the hand checks at the oldest and newest supported Aurral versions |

Freeze the code before the full regression. If something is fixed after that, run Targeted for the fix. Start the full regression again only if the fix itself reaches a threshold, and the overnight only if it touches playback or memory.

### Hand checks

About ten minutes, with the release build, a real remote and a real Aurral server. The robot can't cover these: it uses a test build, a pretend server and no sound.

1. Install over the previous version. It's still signed in, with the same settings.
2. Play an album from your own library. Sound comes out, and songs join without a gap.
3. Leave the app and come back. The music carries on.
4. Swipe, not only click, through Library, Up next and Favorites.
5. Restart the server during a song. The music carries on or waits, then continues.
6. Look at what's new on the TV from the couch: readable, smooth, nothing cut off.
7. The Home Screen row shows recent albums and opens them.

Don't add music as part of this. On a real server that starts real downloads.

## When something fails

| How bad | Examples | What happens |
|---|---|---|
| **Stops a release** | A crash or freeze, music that stops or skips by itself, can't sign in, a lost or wrong playlist, plays counted wrongly, the remote stops working | Fix it first, always |
| **Serious** | A button that can't be reached, a page that shows an error, Back going to the wrong place | Fix it if this release caused it. Otherwise list it under Known problems |
| **Minor** | Spacing, wording, a rough animation | Open an issue, and release |

- **Read the result of each test**, not only whether the command finished.
- **If a failure looks random**, run that test again on its own, once. If it passes, it still gets an issue. Two issues about the same test mean fixing the test or the app before the next release.
- **Run the unit tests before the robot**, not at the same time. The playback ones run in real time, so a very busy Mac can still slow them down.
- **For the listening test**, repeat with the same `--seed` to get the same choices.

## What isn't covered yet

- Search, Wrapped and the visualizer have no walk, and the walk of Library runs out of time.
- Short listening runs choose what to do at random, so one may never lose the server. `Tools/check.py` notices when neither of its two runs did. Otherwise, check the report for "Server trouble".
- Tests use the debug build, so only the hand checks cover the release build.
- Discover, previews and adding music aren't tried against a real server, as they need the internet.
- The 2nd generation Apple TV 4K hasn't been tried.
