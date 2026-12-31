# What's changed

Newest first. Each version is a Git tag, so `git checkout save/34-outages` goes back to that point.

## Known problems

- **Signing in needs a username and password.** If you use Aurral, Google or single sign-on, set a password in Aurral on the web first, under Settings, Profile. Servers that only allow single sign-on don't work yet.
- **It needs Aurral 3.5.0 or later.** The app was tried against 3.3.0, 3.4.1, 3.5.2 and the December 28 nightly. On 3.3 and 3.4 music plays, but Activity, Explore and a song's heart don't work.
- **Not tried on real hardware:** the 2nd and 4th generation Apple TV 4K, the wind between songs, and `save/55` and `save/56` below.

## December 31, 2026

### Covers on the Home Screen without the server: `save/57-home-screen-covers`

**Fixed:** in `save/56`, the albums on the Home Screen kept their names when the server was off, but not their covers. A real Apple TV doesn't let the Home Screen open the app's own files, which the simulator does.

### Ready for when the server is away: `save/56-ready-songs`

**Added:** the next three tracks are kept on the Apple TV, with their covers, so the music plays on when the server or Wi-Fi drops out. It used to be only the next one. They're fetched one at a time, after what you're hearing. The next track is always kept, and the two after it only if they fit in 600 MB together. This is for the custom player. Apple's player still streams each track as it plays.

**Fixed:** the albums on the Home Screen no longer disappear when the server is off or slow. After 3 seconds without an answer, it shows the ones from last time. They're kept for each person apart, and deleted once somebody is removed from the TV.

### Music goes on after an outage: `save/55-after-an-outage`

**Fixed:** when the server was away each time Autoplay asked for more music, the music stopped for good after the last track, even with the server back. Now it keeps asking, and you don't notice if the server is back in time. Radio and long lists had the same problem.

If the last track has already ended, Now Playing says "Can’t reach the server. Trying again…", and the music starts by itself once the server is back. After 5 minutes it says "Press Play to try again", and leaves it to you. Play then asks for new music, instead of starting the last track over. Previous still does that.

Music never starts by itself after the sleep timer has run out, or after you've left the app, switched to somebody else or moved the music to another device.

**Changed:** two more messages name the track: Aurral couldn’t find “Teardrop”, and The server couldn’t send “Teardrop” (403).

### Songs cut off with a long crossfade: `save/54-long-crossfade`

**Fixed:** with the custom player and an 8-second crossfade, the song that faded in could stop after a few seconds. The one after it started, with "This file couldn’t be played." Nothing was wrong with the file. It happened when the song before had started while it was still downloading, which is usual on Wi-Fi. The song after the one cut off starts that way too, so it could happen at every song change. Versions since `save/49-big-files` have this too.

**Also:** when a song really can't be played and is skipped, the message says which one: “Teardrop” couldn’t be played. It goes away once the next song has played for 10 seconds. It used to stay until you picked something else.

## December 30, 2026

The first two are in `save/53-several-people`, the next two in `save/52-crossfade-silence`, and the rest of this day in `save/51-library-queue`.

### Several people on one TV

**Added:** everybody can have their own account on the TV, with their own favorites, playlists, history and recommendations.

- **Add a person** in Settings. After that, a circle at the top of the menu shows who's on, and choosing it switches to somebody else. No password is needed to switch.
- **Who's listening?** also comes up when you open the app after four hours or more away, but never while music is playing. Settings can make it ask every time, or never.
- **The music stops when somebody switches.** The queue is kept for whoever it belongs to, and offered as "Pick up where you left off" when they return.
- **Autoplay, Skip previews and the order of each list** belong to the person. All other settings belong to the TV.
- **On the Home Screen**, the albums say whose they are, and open as that person.
- **Remove from this TV** signs somebody out. Hold Select on their circle, or choose them in Settings. Coming back takes their password.
- If somebody's session ends, "Sign in again" appears under their name, and nobody else is affected.

With one person, nothing changes, except that Settings can add another.

### Finding a letter on a slow server

**Changed:** while the Library looks for a letter, the button says "Finding S…" and stays selected. The selection used to jump to the first tab. When the letter is found, the first cover is selected, unless you've moved on to something else. If it can't be found, the list goes back to how it was.

In Up next, a selected track now stays selected and in view when others come or go above it. Undoing a clear only moves the selection back if you haven't pressed anything since. And the list no longer goes blank when another device clears the queue while you're far down in it.

### When another device clears the queue

**Fixed:**

- The music goes on with Autoplay when another device clears this TV's queue near the end of a song. It used to stop there.
- With Up next open, a track is selected again after the other device undoes that. Nothing was selected before, until you pressed Up or Down.
- When another device adds tracks while Sleep timer or Autoplay is selected in Up next, that row stays selected and in view.
- The sleep timer says "30 min" right after you choose 30 minutes, not "31 min".

### Silence with crossfade

**Fixed:** with the custom player and crossfade on, changing what came next could leave minutes of silence after a song. It happened when the album's next track was replaced by one from another album, for example with Play next, Remove, or Clear and then Autoplay. The silence lasted as long as the replaced track. Earlier versions have this too.

### Finding your way through a long library

**Added**, in the Library's Albums and Artists:

- **Jump to letter**, as Tracks already had, when they're sorted by name or by artist. Genres have it too. If nothing starts with that letter, it goes to the next one that has something.
- **Show:** everything, only what's monitored, what's not monitored, or what's missing tracks. It goes back to everything when you leave the tab.
- **Reverse order**, at the bottom of the Sort menu.

Names sort the way Aurral does it, so The Beatles are under T.

**Fixed:** in Tracks, choosing a letter after the last track showed an empty page. "Playing on" at the top right touched the edge of the screen on some pages. A row in a list stayed slightly smaller after its menu had been open.

### Changing what's up next

**Added:** hold Select on a track in Up next to move it, or to send it to the top or bottom. The new button beside the title clears the list, after asking. The track that's playing carries on, and so does Autoplay if it's on. It all works for another device's queue too, while you control it from the TV.

**Fixed:** when another device cleared this TV's queue, the list the music came from could fill it again a few tracks later.

### Audio starts without holding up the screen

**Fixed:** the app got the Apple TV's audio ready on the same thread that draws the screen, each time a song started or resumed. If tvOS was slow to answer, the screen could freeze for a moment. Now the screen carries on meanwhile, and Pause, Next and jumping to another place all work during the wait. The next song doesn't ask again while music is playing. Wrapped and the music quiz do the same.

## December 29, 2026

### AirPlay and moving the sound: `save/50-airplay`

**Fixed:** with the custom player, music on a HomePod or other AirPlay speakers dropped out for a moment every few seconds. The app only prepared more music once the last piece had been heard, and AirPlay is heard about two seconds late, so it kept running out. It had done this since the first version. Apple's player was never affected.

**Fixed:** with the custom player, a song could be skipped when headphones or speakers disconnected and the sound took a moment to move elsewhere. Now the song keeps its place and carries on once there's something to play on. After about 20 seconds without anything, it pauses, and Play carries on from there.

### Big files start faster: `save/49-big-files`

**Changed:** with the custom player, a song starts while it's still downloading, instead of after. On a 48 Mbit/s connection, a 100 MB song started in 0.4 seconds in a test on a Mac, where it took 18.5 before.

- The sound is the same: the samples match those from the whole file exactly.
- If the server drops out partway through a download, the app fetches only the rest. Nothing is heard if it's back before the music here runs out.
- On a connection that can't keep up, the app waits until it can play to the end without stopping.
- The next song is only fetched once the current one is all here.
- Jumping far ahead in a song that has just started still takes a moment, as it has to arrive up to there.

**Fixed:** with the custom player, the music could freeze when the sound moved to other speakers or headphones, while the app still said it was playing. Now it notices within a few seconds and carries on from the same place. If there's nothing to play on, it pauses. Speakers that are slow to begin get more time with each try.

**Fixed:** when an address leads somewhere else and Aurral is in a folder there, such as `example.com/music`, the address the app tells you to enter includes the folder.

### Reaching your server: `save/48-server-fixes`

**Fixed:**

- Home addresses ending in `.lan`, `.home`, `.home.arpa`, `.internal` or `.ts.net` (Tailscale) work without typing `http://` first. The app tries https, then http, also when something else answers on https.
- Signing in works when a proxy sends http on to https. The app switches to the https address before it sends your password.
- An address that ends in `/api` works.
- If an address leads to a different server, the app tells you where instead of sending your password there. It does the same when a server switches from https to http, where others could read it.
- A play is kept and sent again when the server says it's too busy. It used to be lost.

**Changed:** Remove from queue has the same icon as Remove from playlist. It used to look like Exclude from taste profile.

### Albums on the Home Screen

**Fixed:** with Aurral in the top row of the Home Screen, a real Apple TV only showed the logo. Now it shows the albums you played last and the newest ones. If the server is off or slow to answer, it's still only the logo.

## December 28, 2026

### Taste profile: `save/46-taste-profile`

**New:**

- Leave a track out of your recommendations: hold Select on it and choose **Exclude from taste profile**, or use the "…" button on Now Playing. The same place brings it back.
- Do the same for a playlist or Flow with **More** on its page. That covers what you start from it. The same songs played from somewhere else still count.
- Only future plays are affected. Your history, play counts and Wrapped stay as they are.
- It needs Aurral 3.5.0 or later, and isn't shown on older servers.

**Changed:** a playlist's Edit button is now called More. Rename and Delete are still in it.

**Fixed:** when the server came back after dropping out for a while, the app sometimes skipped the song it had been waiting to play and said the file couldn't be played. Now it plays it.

### Testing in one command

**New:** `Tools/check.py` looks at what changed, says which tests that needs, and runs them. [TESTING.md](TESTING.md) explains how much to test for a small change and for a release, and when to test everything again.

**Fixed:** the playback unit tests sometimes failed for no reason, because dozens of songs played at once. Now it's ten at most. The app itself hasn't changed.

### Previews, catalogs and Flows: `save/45-previews`

**New:**

- Tracks you don't have say "Preview" at the end of their row, in albums, playlists, Flows and Up next. A length there now always means the track is yours, so the checkmarks on partly downloaded albums are gone.
- Tracks a Flow picked but never downloaded can be played, as previews. They used to look as if they couldn't.
- **Skip previews**, in Settings under Queue, leaves previews out when you play an album or playlist where you have some of the tracks. One you pick yourself still plays. It's off until you turn it on.
- A Flow with tracks that aren't downloaded has a button to download them. It asks first, then counts them as they arrive.
- An artist in your Library has a Catalog button that leads to everything they've made, and the line under their name says how much that is.

**Changed:** Play next and Add to queue leave out previews when the list also has whole songs, as in Aurral's own app.

**Fixed:** opening an artist from an album or a song left out their picture, heart and shows.

### Menus and shortcuts: `save/44-menus`

**New:**

- Hold Select on an album cover for Play, Shuffle, Play next, Add to queue, Add to playlist, Start radio and Go to artist. Albums that aren't in your Library have Play or preview, and Go to artist.
- Now Playing has a "…" button with Go to album and Go to artist. Back returns to the player, and the music goes on.
- Choosing the section you're already in, from the main menu, goes to its start: Overview in Library, For you in Discover, All in Favorites, and the top of the other pages. Closing the menu with Right still leaves you where you were.

Go to artist is missing where Aurral doesn't say who the artist is, such as on albums in search results.

### Ready for TestFlight

**New:** the privacy details and encryption answer that Apple asks for, and `Tools/testflight.sh`, which makes a build to upload. It uploads nothing itself.

### Long lists: `save/43-long-lists`

**Fixed:** scrolling Albums, Artists, Tracks or a genre in a large library kept stopping at the end of what had loaded. The app now loads about 300 items ahead of you, where it used to wait until 24 were left. With 4,000 albums on a server that takes a second to answer, holding Down for 15 seconds used to reach album 169, and now gets past 1,000, as far as with a fast server.

The Library page also got in the way: it read every album, four pages at a time, to fill its Decades shelf, even while you scrolled another tab. It now asks for one page at a time, and stops when you leave Overview. In a large library, Decades can take longer to appear.

**In the tests:** starting the robot while it's already running no longer deletes the first run's results.

### Older servers: `save/42-older-servers`

**New:** on a server older than Aurral 3.5.0, Activity and Explore say they need a newer version, and which one the server has, instead of showing an error or an empty page. "Check again" notices an update without reopening the app. Settings, under Account, lists what's missing.

### Real Aurral servers: `save/41-real-servers`

**New:** `Tools/real_servers.py` runs Aurral 3.3.0, 3.4.1, 3.5.2 and the nightly on the Mac, with made-up music and no internet, and tries the app against each. With 3.5.2 and the nightly, everything it tries works, except what needs the internet.

**Fixed, both hidden by the pretend server:**

- Albums that MusicBrainz doesn't know never showed up under Recently played or Most played, although their plays were counted.
- The app couldn't read an album's genres, so songs with ordinary names on Christmas albums didn't get their snow.

**Not covered:** Discover, previews and adding music, which need the internet.

### Tests on a real Apple TV: `save/40-real-tv`

**New:** the robot and the overnight test can run on a real Apple TV, with `TV="Living Room" Tools/robot.sh` and `Tools/soak.py 8 --tv "Living Room"`. They install a separate app, "Aurral Test", which has its own settings and only talks to the pretend server on the Mac, so your own app and library aren't touched. At random, they press buttons only while that app is in front.

**Fixed, found on the first run:** moving a playlist track to the top or bottom could leave a second copy of it behind, and removing one could do nothing. It happened when the playlist refreshed while the track's menu was open, which it does every ten seconds or so while something in it is downloading.

### The first night: `save/39-first-night`

Two copies of the app ran for five and a half and four hours, through 30 rounds of server trouble. Neither crashed, froze or lost a play.

**Fixed, all in the test:** false alarms when its random presses sent the music to another device, when the night ended during an outage, and when it opened sections for the first time.

**Still there:** each time the app reconnects to the server, about 18 KB of memory stays in use. A small program without any of the app in it does the same, so it comes from Apple's networking code. It adds up to a few megabytes in a night.

## December 27, 2026

### Listening for hours: `save/38-overnight-test`

**New:** a test that listens to the app for hours. It plays music, skips around, opens pages, presses random buttons and cuts off the server, all while checking that the music keeps going, every play is counted once, and memory doesn't creep up. It ends with a report. Run it with `Tools/soak.py 8` for eight hours.

**Fixed, both found by the test:**

- Between songs, the time could jump to the next song's a moment before its title appeared.
- The app never let go of the lists on Albums, Artists, Tracks, genres and New releases after you left them, so memory grew a little with every visit.

### Editing playlists: `save/37-edit-playlists`

**New:**

- Hold Select on a track in a playlist to move it, send it to the top or bottom, or remove it. While moving, Up and Down move the track, Select places it, and Back cancels.
- The "…" button on a playlist renames or deletes it. Deleting asks first, and the music stays in your library.
- Tracks that never finished downloading can be removed too.

Playlists that sync with somewhere else can't be edited, and only whoever made a playlist, or an admin, can rename or delete it. Aurral has the same rules.

**Fixed before it could happen:** songs already queued from a playlist keep playing after they're removed from it.

### Help with signing in: `save/36-sign-in-help`

**Changed:** when a password is refused on a server where people can also sign in another way, the app says how to set a password. On a server that only allows single sign-on, it says that it can't sign in there yet.

### Testing with the remote: `save/35-robot`

**New:** a robot that works the app with the remote in the simulator and reports what's broken. Run it with `Tools/robot.sh`.

**Fixed, all found by the robot:**

- Up next: after picking a song nothing was selected, so most of the remote did nothing.
- Favorites: with only a few favorites, Play and Shuffle couldn't be reached.
- Devices: the page could open with nothing selected, and "Move there" did the same.
- Back from the button at the top right could go to the top of the page instead of to that button.
- VoiceOver could call the Credits button "Two People".

**Changed:** if a page loses its selection, it gets it back within about a second.

### When the server goes away: `save/34-outages`

**Fixed:**

- A short outage made the player skip songs and then stop. It now keeps its place, says it can't reach the server, and carries on when the server is back. After five minutes it pauses and leaves it to you.
- When a session ended, the player skipped through the queue. It now goes to sign-in.
- The screensaver could cover up the message about the server.

## December 24, 2026

The first versions, from the newest to the oldest.

**Fixed**

- Opening a search result crashed the app (`save/29-search-crash`).
- Now Playing couldn't be reached after the menu changed, and VoiceOver now reads the menu's names (`save/28-search-voiceover`).
- Snow on rounded corners, when the visualizer opens, and songs from other devices (`save/22-tv-test`).
- Twelve problems found in a code review (`save/15-reviewed`).

**Look and navigation**

- A strip of icons for the main menu, tabs across the top, and buttons that widen to show their names (`save/24` to `save/30`).
- A Screensaver setting, and a calm visualizer to start on (`save/31-drift`, `save/32-screensaver`).
- Signal path, rebuilt to show what tvOS reports (`save/23-signal-path`).

**Music and playback**

- Activity and Autoplay (`save/1`), volume leveling, crossfade and an equalizer (`save/2`), Aurral Connect (`save/3`), and radio (`save/4`).
- Adding to playlists (`save/13`), and Sing, which takes the lead vocal down (`save/10`).

**Browsing**

- Rows on the Home Screen (`save/6`), artist stories (`save/8`), credits and concerts (`save/9`), genres (`save/11`), decades (`save/18`), and your listening (`save/19`).

**For fun**

- Wrapped (`save/5`), visualizers and surprises (`save/7`, `save/12`, `save/14`, `save/17`, `save/33`), and two quizzes (`save/16`, `save/20`).
