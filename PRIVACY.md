# Privacy

Aurral for Apple TV plays music from an Aurral server that you or somebody you know runs. The app's developer runs no servers for it, and the app sends the developer nothing. It has no analytics, ads or tracking.

## What stays on the Apple TV

- **Who's signed in:** each person's username, server address and session, in the Apple TV's Keychain. Your password goes to your server when you sign in and isn't stored.
- **Settings,** such as sound, sorting and Autoplay, and your best quiz scores.
- **Your queue,** so you can pick up where you left off, and plays your server hasn't received yet.
- **Copies of covers and songs,** including the next three songs, so the music plays on if your server drops out. The songs are deleted when they're no longer needed, or the next time the app opens.
- **The albums last shown on the Home Screen,** with their covers, for each person. After somebody is removed from this TV, theirs are deleted the next time that row loads.

Signing out, or Remove from this TV when there are several people, forgets that person's session. The last server address and username stay, to make signing in again quicker. Deleting the app removes its settings and copies. Sign out first, as your sign-in can stay in the Apple TV's Keychain after the app is deleted.

## What goes to your server

What you play, search for, favorite, add and edit, as in Aurral's other apps. Your server keeps your history, and its owner decides what happens to it. Your server may also use outside services of its own. See [Aurral's documentation](https://docs.aurral.org/).

## What goes elsewhere

Some covers, artist pictures and 30-second previews load straight from the addresses your server gives, which can belong to other companies, such as Deezer. As with any website, they can see your internet address and what was asked for.

## TestFlight

If you install the app through TestFlight, Apple shares crash reports, some usage details and any feedback you send with the developer. That comes from TestFlight, not from the app.

## Connections without HTTPS

Many home servers don't have HTTPS, so the app allows servers without it. Others on the same network could then read what's sent, including your password when you sign in. Use HTTPS for a server you reach from outside your home.

## Questions

Open an issue in this repository. Leave out passwords and your server's address.
