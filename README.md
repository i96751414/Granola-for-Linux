# Granola on Linux

[Granola](https://www.granola.ai) only ships for macOS and Windows. It is an Electron app though, so the macOS `.dmg` already holds all of the app's JavaScript, which runs anywhere. It is just attached to a macOS runtime. This repo swaps in the Linux runtime and fixes what breaks. You get a real Linux app. No Wine, no VM, no emulation.

![Granola running on Linux](docs/screenshot.png)

## Run it

1. Install what you need: `sudo apt install g++-11 nodejs npm python3 curl make`
2. Run `./granola-linux.sh`
3. Open Granola from your app menu and sign in

That is it. With no argument the script downloads the latest macOS release zip from Granola's update feed and checks its SHA-512. You can also pass a `Granola-*-mac-*.zip` or a full Granola `.dmg` you already have. The `.dmg` on granola.ai/download no longer works: it is a small installer that fetches the app when it runs, and holds no app files. The script installs to `~/Applications/granola`, adds a desktop entry, registers the `granola://` sign-in handler, and tests the build before it tells you it worked. Run `./uninstall.sh` to undo it.

Set `INSTALL_DIR=` to install somewhere else. You need x86-64 and g++ 11 or newer. Tested on Pop!\_OS (Ubuntu 20.04 base, glibc 2.32) with Granola 7.452.1 and Electron 42.7.0.

## What works

| | |
|---|---|
| ✅ | Notes, editor, sync, AI features, and search. The core app. |
| ✅ | Sign-in with Google, Microsoft, or SSO |
| ✅ | Encrypted local database that survives restarts |
| ✅ | Microphone recording |
| ✅ | System audio, so the other side of a call is transcribed too. Chromium records the monitor of your default output (PulseAudio or PipeWire). It follows the output that is the default when recording starts. |
| ❌ | Apple Calendar (EventKit). Google and Microsoft calendars still work, since those run on the server. |
| ❌ | Global hotkeys |
| ❌ | Auto-update. Run the script again to install the latest release. |

## Build it yourself

If you would rather not run the script, the conversion takes six steps:

1. Get the macOS app: the `Granola-<version>-mac-x64.zip` listed in `https://api.granola.ai/v1/check-for-update/Granola-mac-universal/latest-mac.yml`, or a full `.dmg`. Extract it with a modern `7zz`. The `p7zip` in most distros cannot read a `.dmg`'s LZFSE compression.
2. Read the Electron version out of `Electron Framework.framework/.../Info.plist`, then download that exact Linux build.
3. Unzip the Linux runtime into your install folder and delete `resources/default_app.asar`.
4. Copy `app.asar`, `app.asar.unpacked`, and `icons/` from the bundle into the runtime's `resources/`. Skip every Mac binary, since they all sit behind `darwin` checks.
5. Patch the platform string inside `app.asar` so it reports `Windows`. Granola's API returns a 500 error for `platform=linux`, so sign-in fails without this.
6. Rebuild `better-sqlite3-multiple-ciphers` from the C++ source inside `app.asar.unpacked` using g++ 11 or newer. Granola's version adds an `updateHook()` that no public build has.

Four of those six fail with errors that do not point at the real cause. `granola-linux.sh` has the exact commands, with comments explaining each one.

Then launch Electron with `--disable-features=WebRtcAllowInputVolumeAdjustment`. Without it, Chromium's automatic gain control turns your output monitor's volume down from 100% to 8% during the first recording. The setting sticks, so later recordings of the other side of a call are nearly silent. If that already happened, run `pactl set-source-volume @DEFAULT_MONITOR@ 100%` to undo it.

## Notes

- Nothing here gets around licensing or sign-in. You use your own account and the app talks to Granola's real servers. The only patch is a platform label that their API refuses to accept.
- Granola's code belongs to Granola. Do not commit `app.asar`, the `.dmg`, or the release `.zip`. The `.gitignore` covers them and the `.cache/` download folder.
- Running the script again is safe. It wipes and rebuilds the install folder and leaves your notes in `~/.config/Granola` alone.
- `./uninstall.sh --purge` also removes the local notes cache and login.
