# claude-app-arm64

An unofficial build of the Claude Desktop app for Linux, aimed at arm64 boards
such as the Raspberry Pi 5. It also builds for x64.

Anthropic ships Claude Desktop for macOS and Windows only. Most of the app is
JavaScript running on Electron, and Electron runs on Linux arm64, so this repo
repackages the official Windows release with a Linux Electron of the same
version.

**This repo contains no Anthropic code.** `build.sh` downloads the app from
Anthropic's own update server when you run it, checks the SHA-1 that server
publishes, and builds the result on your machine. Anthropic does not support
these builds; please don't report their bugs to Anthropic.

## Build and install

```sh
sudo apt install curl p7zip-full nodejs npm unzip   # Debian / Raspberry Pi OS
./build.sh            # → build/claude-desktop/
./install.sh          # for your user only, no sudo; menu entry "Claude"
claude-desktop        # or launch it from the menu
```

`./build.sh --deb` also writes `build/claude-desktop_<version>_<arch>.deb`,
installable system-wide with `sudo apt install ./build/claude-desktop_*.deb`.
`./install.sh --uninstall` removes the user install. Your chats and settings in
`~/.config/Claude` are left in place.

The command is `claude-desktop`, not `claude`, so it doesn't shadow Claude Code.

## Updating

The app's built-in updater doesn't run on Linux. To update, run `./build.sh`
and `./install.sh` again; the build always fetches the newest release.

## What the build changes

1. It reads `downloads.claude.ai/releases/win32/x64/RELEASES`, downloads the
   newest full package and verifies its checksum.
2. It reads the Electron version out of `claude.exe`, then downloads that
   Electron for `linux-<arch>` from GitHub and verifies it against
   `SHASUMS256.txt`.
3. It swaps `@ant/claude-native`, whose binary ships for Windows only, for
   [`stub/claude-native`](stub/claude-native/index.js). It removes the Windows
   `node-pty` prebuilds and drops every `.exe`/`.dll`.
4. It packs everything into the Linux Electron with a launcher, an icon taken
   from `claude.exe`, and a `.desktop` file.

### The native module stand-in

The app checks before calling most native features (Windows registry, Office,
Windows Hello, computer use), and turns them off when they're missing. The
stand-in leaves those undefined.

The one part the app requires is **safe-fs**. This is the file API that keeps
the agent's file access inside the folder you granted. The stand-in provides it
in JavaScript: it resolves the root through `/proc/self/fd`, and it refuses `..`
segments and any symlink along the path. That catches symlinks that already
exist. It can't catch a symlink swapped in at the instant between the check and
the open, which the native `openat2(RESOLVE_BENEATH)` would. Only grant folders
whose contents you trust.

## Known gaps

- **Not tested at launch.** It builds cleanly; so far nobody has confirmed that
  it starts, signs in and chats on a Pi. Please open an issue with
  `claude-desktop --enable-logging=stderr` output if it doesn't.
- Computer use, the Office integration and Windows-only sign-in options are off.
- No built-in terminal panel (it needs `node-pty` compiled for Linux).
- No auto-update; rebuild instead.
