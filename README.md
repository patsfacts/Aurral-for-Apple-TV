# Aurral for Apple TV

A native Apple TV app for [Aurral](https://github.com/lklynet/aurral). It plays the music on your own Aurral server through the speakers connected to your TV. Everything works with the Apple TV remote, from picking an album to editing a playlist.

> [!IMPORTANT]
> **Unofficial project.** It isn't made or endorsed by Aurral or [Aurral Pocket](https://github.com/dylfrancis/aurral-pocket).

> [!NOTE]
> **Early version.** There's no App Store or TestFlight build, so you install it from Xcode. It has been tested on one Apple TV 4K (3rd generation). The 4th and 2nd generation should work but haven't been tried.

<p align="center">
  <img src="docs/screenshots/now-playing.jpg" alt="Now Playing: the album cover, song title, progress bar and playback buttons" width="860">
</p>

| | |
|---|---|
| ![Library: an album to jump back in to, with recently played albums below and a strip of menu icons on the left](docs/screenshots/library.jpg) | ![Lyrics: the line being sung is bright and the rest are dimmed](docs/screenshots/lyrics.jpg) |
| ![Album page: the cover, with Play, Shuffle, Favorite, Radio and Artist, beside the track list](docs/screenshots/album.jpg) | ![Visualizer: a ring of bars around the album cover](docs/screenshots/visualizer.jpg) |

*The music in these pictures is made up.*

## Features

- **Library:** albums, artists, tracks, genres, decades, playlists, Flows and favorites, with search. Sort them, jump to a letter, or show only what's missing tracks.
- **Discover:** recommendations, new releases and trending music. Preview something, then add it to your library. Tracks and playlists can be left out of your recommendations.
- **Playlists and Up next:** move and remove tracks with the remote.
- **Several people:** everybody can have their own account on the TV, with their own favorites, playlists, history and recommendations. No password is needed to switch.
- **Lyrics:** full screen and in time with the song. Pick a line to play from there, or turn the lead vocal down and sing.
- **Playback:** gapless albums, shuffle, repeat, Autoplay, radio and a sleep timer. Large files start while they're still downloading, and the next three tracks are kept ready, so the music plays on if the server drops out.
- **Sound:** volume leveling, crossfade and a ten-band equalizer, all off until you turn them on. Signal path shows the file's format, any processing, and the output rate tvOS reports.
- **Aurral Connect:** pick up what's playing on another device, or control it from the TV.
- **Activity:** follow downloads, and review the tracks Aurral isn't sure about.
- **On the TV:** visualizers, Wrapped, two music quizzes, and recent albums on the Home Screen.

## What you need

- An Apple TV 4K (2nd generation or later) with tvOS 27
- An Aurral server the Apple TV can reach. Use Aurral 3.5.0 or later. With 3.3 and 3.4, music plays, but Activity, Explore and a song's heart don't work, and the app says so. Versions before 3.3.0 lack a request the app needs to list songs.
- A Mac with Xcode 27 and [XcodeGen](https://github.com/yonaskolb/XcodeGen)
- An Apple Account added to Xcode, for signing. A free one works, but the app stops opening after 7 days, until you install it again.

## Install

1. Clone the repository. In its folder, create `Local.xcconfig` with your team ID and an identifier of your own:

   ```
   DEVELOPMENT_TEAM = XXXXXXXXXX
   APP_IDENTIFIER = com.example.aurral-tv
   ```

2. Create the Xcode project and open it:

   ```bash
   xcodegen generate
   ```

   ```bash
   open AurralTV.xcodeproj
   ```

3. Choose your Apple TV as the destination and press Run.
4. Sign in with your server's address and your Aurral username and password. If you usually sign in to Aurral another way, set a password there first, under Settings, Profile. Servers that only allow single sign-on don't work yet.

**Adding music starts real downloads** on your server, just as it does in Aurral's other apps.

## Privacy

The app has no analytics. It talks to the Aurral server you sign in to, and loads some artwork and previews from the addresses that server provides. Everybody's session is kept in the Apple TV's Keychain, and passwords aren't stored. [PRIVACY.md](PRIVACY.md) has the details.

The app accepts servers without HTTPS, because many home servers don't have it. Over plain HTTP, others on the network could read your sign-in, so use HTTPS for anything outside your home.

## Development

| Folder | What's in it |
|---|---|
| `App` | The SwiftUI app |
| `TopShelf` | Recent albums on the Home Screen |
| `Packages/AurralKit` | Talks to the server |
| `Packages/PlaybackKit` | Audio engines and the queue |
| `Robot` | Tests that press the remote's buttons |
| `Tools` | The tests' commands, and `mock_server.py`, a pretend Aurral server with made-up music |

You can try the app without an Aurral server. Start the pretend one, then sign in from the simulator at `127.0.0.1:3901` as `demo`, password `demo`:

```bash
python3 Tools/mock_server.py
```

One command looks at what you changed, says which tests that needs, and runs them against pretend servers of its own:

```bash
Tools/check.py
```

[TESTING.md](TESTING.md) explains the tests: a robot that presses the remote's buttons, listening runs that last for hours, real Aurral servers in Docker, and a real Apple TV.

See [CONTRIBUTING.md](CONTRIBUTING.md) before sending a change.

## What's changed

See the [changelog](CHANGELOG.md), which also lists known problems.

## License and credits

[MIT](LICENSE). Aurral's name and logo belong to that project. Other people's work used here is listed in [THIRD-PARTY-NOTICES.md](THIRD-PARTY-NOTICES.md).
