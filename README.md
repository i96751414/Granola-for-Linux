# Granola on Linux

[Granola](https://www.granola.ai) only ships for macOS and Windows. It is an Electron app though, so the macOS `.dmg` already holds all of the app's JavaScript, which runs anywhere. It is just attached to a macOS runtime. This repo swaps in the Linux runtime and fixes what breaks. You get a real Linux app. No Wine, no VM, no emulation.

![Granola running on Linux](docs/screenshot.png)

## Run it

1. Install what you need: `sudo apt install g++ nodejs npm python3 curl make patch` (on older releases where plain `g++` is older than 11, use `g++-11`)
2. Run `./granola-linux.sh`
3. Open Granola from your app menu and sign in

That is it. With no argument the script downloads the latest macOS release zip from Granola's update feed and checks its SHA-512. You can also pass a `Granola-*-mac-*.zip` or a full Granola `.dmg` you already have. The `.dmg` on granola.ai/download no longer works: it is a small installer that fetches the app when it runs, and holds no app files. The script installs to `~/Applications/granola`, adds a desktop entry, registers the `granola://` sign-in handler, and tests the build before it tells you it worked. Run `./uninstall.sh` to undo it.

Set `INSTALL_DIR=` to install somewhere else. You need x86-64 and g++ 11 or newer. Tested on Pop!\_OS (Ubuntu 20.04 base, glibc 2.32) with Granola 7.452.1 and Electron 42.7.0, and on Ubuntu 26.04 with Granola 7.934.1 and Electron 45.6.1.

## What works

| | |
|---|---|
| ✅ | Notes, editor, sync, AI features, and search. The core app. |
| ✅ | Sign-in with Google, Microsoft, or SSO |
| ✅ | Encrypted local database that survives restarts |
| ✅ | Microphone recording |
| ✅ | Tray icon, using the app icon so it shows on dark and light panels |
| ⚠️ | The floating meeting indicator works, but you can't drag it. On Wayland, dragging would crash the app, so the installer turns it off. |
| ✅ | System audio, so the other side of a call is transcribed too. Chromium records the monitor of your default output (PulseAudio or PipeWire). It follows the output that is the default when recording starts. |
| ❌ | Apple Calendar (EventKit). Google and Microsoft calendars still work, since those run on the server. |
| ❌ | Global hotkeys |
| ❌ | Auto-update. Run the script again to install the latest release. |

## Build it yourself

If you would rather not run the script, the conversion takes these steps:

1. Get the macOS app: the `Granola-<version>-mac-x64.zip` listed in `https://api.granola.ai/v1/check-for-update/Granola-mac-universal/latest-mac.yml`, or a full `.dmg`. Extract it with a modern `7zz`. The `p7zip` in most distros cannot read a `.dmg`'s LZFSE compression.
2. Read the Electron version out of `Electron Framework.framework/.../Info.plist`, then download that exact Linux build. Check it against the release's `SHASUMS256.txt`.
3. Unzip the Linux runtime into your install folder, delete `resources/default_app.asar`, and rename the `electron` binary to `granola`. With the default name, Electron tells the app it is unpackaged, and Granola runs as a development build: it trusts its development domains, downloads React DevTools at startup, and can't find its tray icons or UI images.
4. Copy `app.asar`, `app.asar.unpacked`, `icons/`, and `ui-media/` from the bundle into the runtime's `resources/`. Skip every Mac binary, since they all sit behind `darwin` checks.
5. Patch `app.asar` so the platform it reports to Granola's servers is `Windows`. Granola's API returns a 500 error for `platform=linux`, so sign-in fails without this. `scripts/patch-asar.py` does this. Its comments explain which places it changes and which it leaves alone.
6. Rebuild `better-sqlite3-multiple-ciphers` for Linux with g++ 11 or newer. Granola's version adds an `updateHook()` and the `SQLITE_ENABLE_BYTECODE_VTAB` option, which no public build has. Releases up to module version 12.x include Granola's C++ source in `app.asar.unpacked`, so build that. Newer releases include only a macOS binary. For those, take the npm release with the same version, apply `patches/better-sqlite3-multiple-ciphers.patch`, and build with `node-gyp rebuild --force_build=1`. Replace only `build/Release/better_sqlite3.node` and keep Granola's JavaScript.
7. Replace `resources/icons/iconTemplate*.png` with `mac-icon.png` at the same sizes (`scripts/tray-icon.py`). The originals are black macOS template glyphs, invisible on a dark panel.
8. In `app.asar.unpacked/node_modules/electron-click-drag-plugin`, rename `index.js` to `index.granola.js` and put `overrides/electron-click-drag-plugin.js` in its place. On Wayland, the plugin's Linux build exits the app as soon as you press the mouse on the meeting indicator.
9. On Ubuntu 23.10 and later, add the AppArmor profile that `granola-linux.sh` writes, or the app aborts at startup when you open it from the app menu. See the note below.

Most of those fail with errors that do not point at the real cause. `granola-linux.sh` has the exact commands, with comments explaining each one.

Then launch Electron with `--disable-features=WebRtcAllowInputVolumeAdjustment`, as `launcher/granola.sh` does. Without it, Chromium's automatic gain control turns your output monitor's volume down from 100% to 8% during the first recording. The setting sticks, so later recordings of the other side of a call are nearly silent. If that already happened, run `pactl set-source-volume @DEFAULT_MONITOR@ 100%` to undo it.

## Notes

- Nothing here gets around licensing or sign-in. You use your own account and the app talks to Granola's real servers. The only change to Granola's own code is a platform label that their API refuses to accept. The installer also swaps the tray icon and the loader of a third-party drag addon, as described above.
- Granola's code belongs to Granola. Do not commit `app.asar`, the `.dmg`, or the release `.zip`. The `.gitignore` covers them and the `.cache/` download folder.
- Running the script again is safe. It wipes and rebuilds the install folder and leaves your notes in `~/.config/Granola` alone.
- `./uninstall.sh --purge` also removes the local notes cache and login.
- Ubuntu 23.10 and later block the user namespaces that Chromium's sandbox needs, unless an AppArmor profile allows them. Without one, Granola aborts at startup when you open it from the app menu. When that restriction is on, the script installs `/etc/apparmor.d/granola` (it asks for your password). This is how Ubuntu handles Chrome and VS Code. The profile allows `~/Applications/granola/granola`, which is in a folder you can write to, so anything running as you could use that path to get user namespaces. `./uninstall.sh` removes the profile.

## Maintaining

Most Granola updates need nothing. The script reads the Electron and module versions from each release.

| File | What it is |
|---|---|
| `granola-linux.sh` | The installer. It runs top to bottom, one step per section. |
| `launcher/granola.sh` | Installed as the app's launcher. Its comments explain each Electron flag. |
| `scripts/patch-asar.py` | Same-length byte patches to `app.asar`. Add new ones to its `PATCHES` list. |
| `scripts/tray-icon.py` | Swaps the black macOS tray glyphs for the app icon at the same sizes. Standard library only. |
| `overrides/electron-click-drag-plugin.js` | Replaces the meeting indicator's drag addon loader in `app.asar.unpacked`, so the addon can't crash the app on Wayland. |
| `scripts/smoke-test.js` | The post-install check of the SQLite module, including that every native method Granola's JavaScript calls exists. It can also check an existing install; see its header. |
| `patches/better-sqlite3-multiple-ciphers.patch` | Granola's SQLite changes, ported onto the public npm release. |

The downloads of `7zz` and `node-gyp` are pinned at the top of `granola-linux.sh`. When you bump `7zz`, update its URL and SHA-256 together. Granola's zip and Electron are checked against the checksums their publishers list.

Three things can break, and each one stops the install with a message.

**The SQLite patch stops applying, or Granola needs a new native method.** The first happens when Granola moves to a new version of `better-sqlite3-multiple-ciphers`: the script stops with "does not apply to vX.Y.Z". For the second, the smoke test stops with "Granola's JS calls native methods the rebuilt module lacks", naming them. To fix either:

1. Check what Granola changed. Compare the release's `app.asar.unpacked/node_modules/better-sqlite3-multiple-ciphers/lib/` with `lib/` from `npm pack better-sqlite3-multiple-ciphers@X.Y.Z`. Today the only intended differences are the `updateHook` wrapper in `lib/methods/wrappers.js` and `lib/database.js`, and a `lib/binding.js` that refuses prebuilt binaries. Its comment names the native patches.
2. Unpack the npm release twice, as `a/` and `b/`. Apply the old patch to `b/` with `patch -p1` and fix the rejected hunks by hand.
3. Run `diff -ruN a/deps/defines.gypi b/deps/defines.gypi; diff -ruN a/src b/src`. Put the output under the header of `patches/better-sqlite3-multiple-ciphers.patch`.
4. Run the script. Its smoke test, `scripts/smoke-test.js`, opens a database encrypted the way Granola does it. It checks that `updateHook` reports inserts and updates, that the `bytecode()` table exists, and that no native method is missing.

**The platform patch meets code it doesn't recognise.** `scripts/patch-asar.py` finds every place Granola turns `win32` into `Windows`. It rewrites the ones that would send the real platform name, and leaves the ones that return a fixed value such as `null`, because those turn Windows-only features on or off. It stops with "unrecognised platform fallback" when the code after the mapping is anything else, such as a function call, and with "no platform mapping found" when there are no such places at all. Read the code it prints. If it passes the platform name to Granola's servers, extend `PASS_THROUGH` to accept it. Otherwise, extend `LITERAL`.
