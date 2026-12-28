# Duplex

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/images/duplex-dark.png">
  <source media="(prefers-color-scheme: light)" srcset="docs/images/duplex-light.png">
  <img alt="The Duplex window listing two Claude instances and a Slack instance, grouped by app, each row with its own icon, size and Launch button." src="docs/images/duplex-light.png" width="840">
</picture>

Duplex is a small macOS utility for running multiple, independent instances of
an Electron-based app side by side, such as two Claude Desktop windows
logged into two different accounts at the same time. macOS normally refuses to
launch a second copy of the same app, and Electron apps additionally lock
their profile directory, so this doesn't work out of the box. Duplex works
around both by creating a lightweight clone of the app for each instance: a
copy-on-write copy of the app bundle that shares its disk blocks with the
original, carries its own identity so macOS treats it as a separate app, and
starts the app with a private data directory. Every instance gets its own
cookies, local storage, and login session, and the original app is never
modified.

New to this? [How to use two Claude accounts on one Mac](https://aetrixfoundry.com/duplex/two-claude-accounts-mac/)
compares Duplex with five other ways to do it and has a 15-second setup video.

## Install

```
brew tap bnimit/tap
brew trust bnimit/tap
brew install --cask duplex
```

(`brew trust` is a one-time step Homebrew requires for third-party taps.)
Or download the notarized zip from the
[latest release](https://github.com/bnimit/duplex/releases/latest).

## How it works

Each instance Duplex creates is a clone of the target app, not a shortcut to it.

1. The app bundle is cloned with APFS copy-on-write, so the clone shares disk
   blocks with the original and takes about two seconds to make. Finder reports
   it at the app's full size, but it costs almost no space.
2. The clone's Info.plist gets a new bundle identifier (`com.duplex.<slug>`),
   your instance name, and your chosen icon. Everything else stays as the app
   shipped it.
3. The app's own binary and helper apps inside the clone are re-signed with an
   ad-hoc signature so macOS accepts the changed identity. The large frameworks
   keep the vendor's signature untouched.
4. A small launcher inside the clone starts the app's binary with
   `--user-data-dir=~/Library/Application Support/Duplex/<slug>/data`, which
   Electron/Chromium honors by keeping the whole profile, including the
   single-instance lock, inside that folder.

Because the running process lives inside the clone, macOS sees a separate
application, and the original launches from the Dock while instances run.

Sign-in callbacks need one more piece. macOS delivers a link such as
`claude://…` to a single default app per scheme, and Claude makes itself that
default every time it starts, so on its own the callback from a sign-in (a
connector's OAuth, for example) goes to whichever copy launched last. While any
instance runs, the launcher keeps a small background helper running (one per
user, `duplex-launcher --duplex-link-follower`). It hands each shared scheme to
the copy of the app, original or instance, that you used last, which is the
one you started the sign-in from. It only touches schemes that the original
and an instance share (never `http`, `https`, `file` or `mailto`), and when the
last instance quits it hands any scheme left on an instance back to the
original app.

Instances follow the original app's updates. On every launch the launcher
compares the installed app's version with the one the clone was made from and
rebuilds the clone before starting it when they differ, or when the clone's copy
of the app binary is missing (for example after an interrupted rebuild). The
app's own updater inside an instance cannot install anything (it refuses to
replace an ad-hoc signed bundle), which is what keeps the clone consistent.

Because the rebuild happens at launch, an instance left open while the original
updates stays on the old version. When you switch to such an instance, the
background helper shows an alert offering to relaunch it. **Relaunch Now**
quits the instance (as ⌘Q would) and opens it again, rebuilt on the new
version. **Later** keeps the alert away from that instance for a day. An alert
left unanswered closes after two minutes and comes back the next time you
switch to the instance.

Instances also follow Duplex's own updates. Each records which launcher it was
built with (`DuplexLauncherVersion`, a number Duplex raises when its launcher
changes). When Duplex opens or comes to the front, it rebuilds every instance
whose launcher is older, keeping its name and icon. A running instance is left alone, and Duplex
asks you to quit it so the update can happen.

The first time Duplex opens after it was updated, a What's New window says in a few
lines what changed and whether your instances need anything from you. Reopen it with
**Duplex > What's New in Duplex**.

Instances cannot use the original app's keychain entry, because macOS ties it
to the vendor's signing identity. They therefore run with Chromium's
`--use-mock-keychain` switch: the saved session is encrypted with a fixed key
and protected by your macOS user account permissions, the same model Chromium
uses on Linux without a keyring. The original app is unaffected.

Claude 18 and later remove that switch when they start, so a Claude instance
uses the original's "Claude Safe Storage" keychain item after all. macOS asks
for your login password the first time an instance reads it after each Claude
update (see Known Quirks).

### Local devices: a deliberate trade-off

Claude lists a Mac under Settings > Account > Local devices so that tasks
started on claude.ai or the mobile app can run on it, with access to its files,
computer use, browser use and local MCP servers. Claude identifies the Mac by a
key kept in its secure hardware. macOS lets only apps signed by Anthropic,
under Anthropic's own app identity, use that key, and the key can never be
copied out. An instance has its own identity, so the key is out of its reach:
the account signed in to an instance never gets this Mac added to its Local
devices list, and tasks from claude.ai or the phone cannot run on this Mac for
that account. Features that require a trusted device do not work in an
instance either. Everything inside the instance's own window, including local
MCP servers set up in it, works normally. Use the original app for the account
that needs Local devices.

No setting or re-signing can change this. macOS grants the key only to
Anthropic's own signature, so any change to the instance's identity, which is
what makes it a separate app, keeps the key out of reach.
Patching the running original to relay the key would break the protection the
key exists for, and Duplex will not do it.

The only way an instance could use the key is by running as the original app
itself, which is how Duplex 1.1 worked. macOS identifies a running app by its
identity, so it would then see the instance as the original Claude, and two
things break:

- Opening the original Claude from the Dock or Finder while the instance runs
  only brings the instance to the front.
- Sign-ins that return through a `claude://` link, such as Google or single
  sign-on (SSO) and connecting an MCP server or connector that signs in with
  OAuth, can come back to the wrong copy, usually the original, which is
  already signed in.

Duplex gives each instance its own identity so that both copies open
independently and every sign-in returns to the copy that started it. Losing
Local devices in instances is the price of that choice.

## Requirements

- macOS 13.0 or later
- Target apps must be Electron/Chromium-based (Duplex checks for
  `Contents/Frameworks/Electron Framework.framework` or, for apps that rename
  that framework such as Codex, a `* Framework.framework` together with
  `Contents/Resources/app.asar`, and refuses anything
  else, since `--user-data-dir` is a Chromium/Electron switch with no
  equivalent for native apps)

## Build

```
./scripts/build-app.sh
```

This builds a release binary and assembles `dist/Duplex.app`, embedding the
`duplex-launcher` binary in its Resources and ad-hoc code-signing the result.
Run `open dist/Duplex.app` to launch it.

## Usage

1. **Create an instance**: click "New Instance…", pick the target app (e.g.
   Claude Desktop) from `/Applications`, give the instance a name (e.g.
   "Claude Work"), and choose an icon. By default the instance gets an exact,
   full-resolution copy of the target app's own icon; a colored badge over
   that icon or a custom image are also available. Note that the Dock only
   shows app names on hover, so if you run the original and a clone side by
   side and want to tell them apart at a glance, pick the badge or a custom
   image. Duplex generates and signs the clone.
2. **Launch it**: click Launch on the instance's row, or open it from
   `/Applications` like any app. The clone starts with its own private data
   directory, so it opens to a fresh, logged-out state the first time. The
   original app keeps launching normally from the Dock while instances run.
3. **Log in**: sign in inside the instance's own window, including connector
   (MCP) sign-ins. The callback comes back to the copy you were last using, so
   no extra step is needed as long as you don't switch to another copy of the
   same app before the browser hands back. If a callback still lands in the
   wrong copy, click into the copy that started the sign-in and try again. As a
   manual fallback, the instance's "Route Links Here" action claims the link
   scheme until you next switch copies.

## Known Quirks

| Situation | Behavior |
|---|---|
| Non-Electron target selected | Refused at creation with explanation |
| Target app uninstalled/moved | Launcher shows an alert (not a silent exit) |
| Duplicate instance name | Refused at creation ("pick a different instance name"); the slug auto-suffix (`claude-work-2`) only applies when two *different* names collide after slugging |
| Same instance launched twice | Target's single-instance lock (keyed on data dir) focuses the existing window, which is harmless |
| Instance size in Finder | Finder and `du` report the app's full size, but the clone is copy-on-write and shares disk blocks with the original. A Claude instance costs about 2.4 MB of real disk against the 627 MB Finder shows (measured November 2026; both figures track the app's own size, so they shift as it updates). The sharing resumes after each rebuild |
| Permissions asked again after the original app updates | Rebuilding a clone re-signs it, and macOS ties permissions such as Desktop or microphone access to the signature, so an instance may ask again |
| Claude instance asks for your login password for "Claude Safe Storage" | Claude 18 and later drop `--use-mock-keychain`, so an instance reads the original's keychain item, and macOS trusts only the exact build you approved. Enter your password and choose **Always Allow** (Allow covers one launch only). It asks once more after each update of the original app, and one approval covers every Claude instance on that version. Until you answer, the instance's window may not appear, so a first launch after a rebuild can look stuck |
| Editing or deleting a running instance | Duplex asks to quit the instance first, because the change replaces the bundle the app is running from |
| Upgrading from Duplex 1.1 | Existing instances are rebuilt as clones on first launch (one-time notice). Profiles are kept, but because session storage changed you sign in again once per instance |
| Original app rolled back to an older version | Version numbers are compared numerically, not as text, so Duplex can tell a rollback from an update. It does not resync the instance backwards: the instance keeps the newer app it was cloned from, and the first launch after the rollback asks whether to open it anyway, because an older binary can refuse a profile the newer one has already migrated. Your answer is remembered for that rollback. If the instance has also lost its own copy of the app, the only option is a rebuild from the older version, and Duplex asks before doing it. Versions with text in them (`2.0.0-beta.3`) are ordered by build number when it is numeric; if neither can be ordered the instance is rebuilt as for an update. To avoid the problem, reinstall the newer app; deleting the instance's data also works but loses its local data and sign-in |
| Update prompts inside an instance | The app's own updater cannot install into a clone. Update the original app; the instance follows on its next launch, and Duplex offers to relaunch an open instance that has fallen behind |
| "No computers yet" under Local devices for the account in a Claude instance | Expected. The device key is available only to Anthropic's signed app, so Local devices, and features that require a trusted device, work only in the original app. See [Local devices: a deliberate trade-off](#local-devices-a-deliberate-trade-off) |
| Mac App Store builds of apps | Not supported: their receipt validation rejects a changed bundle identifier |
| Delete instance | Confirm dialog; optional deletion of data folder |
| Per-instance TCC prompts | Expected once per instance (mic/camera/notifications are per-bundle-ID) |
| Preferences (`NSUserDefaults`) shared across instances | Accepted: Electron apps keep state in the profile dir, not in plists |
| Menu-bar app name | Electron apps draw their own menu-bar title, so it may still read the original app's name while the Dock shows the instance name |
| Stale instance icon after target update | Edit → regenerate refreshes the icon |
| Codex instances | Codex keeps its sign-in and settings under `CODEX_HOME` rather than in the Chromium profile, so each Codex instance gets its own `~/Library/Application Support/Duplex/<slug>/codex-home`. An instance starts without the original's `config.toml`, MCP servers, or plugins, and stores its sign-in in `auth.json` there. Anything the instance starts, such as a `codex` command in its built-in terminal, inherits that `CODEX_HOME` and uses the instance's account |
| Passkeys, hardware security keys, Microsoft work sign-in inside an instance | Not expected to work. Ad-hoc signing cannot carry the vendor's keychain access groups, so credential storage for those flows fails inside an instance. Ordinary email and Google sign-in are unaffected |

## License

Duplex is source-available: read the code, learn from it, and build it for
your own personal use. Redistribution of the source or of compiled builds is
not permitted; see [LICENSE](LICENSE) for the exact terms. Notarized,
supported builds with a license key are sold by
[Aetrix Foundry](https://aetrixfoundry.com).

The first instance is free forever. A $9 one-time license unlocks unlimited
instances on up to 2 Macs, with no subscription.

<img alt="Duplex's unlock sheet over the instance list: 'Your first instance is free forever. A $9 license unlocks unlimited instances on up to 2 Macs', with a license key field and a Buy for $9 link." src="docs/images/duplex-license.png" width="840">
