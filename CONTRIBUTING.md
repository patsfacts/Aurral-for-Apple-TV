# Contributing

This is a small personal project, so replies may take a while.

- **Found a bug?** Open an issue with the bug report form.
- **Want to add something?** Open an issue first, so you don't build something that won't be merged.
- **Problem with the server, or with what Aurral downloads?** That belongs with [Aurral](https://github.com/lklynet/aurral/issues).

## Sending a change

1. Keep it to one thing.
2. Run `Tools/check.py`, which works out which tests your change needs. [TESTING.md](TESTING.md) has more.
3. Try it with the remote in the Apple TV simulator: every button reachable, and Back returning to where you were.
4. Use the mock server for anything that adds music. On a real server, that starts real downloads.
5. Use Aurral's own words in the interface, such as Tracks, Follow artist and Flows.

After adding or removing files, run `xcodegen generate`. The Xcode project isn't kept in Git.
