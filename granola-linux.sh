#!/usr/bin/env bash

set -euo pipefail

SRC="${1:-}"
INSTALL_DIR="${INSTALL_DIR:-$HOME/Applications/granola}"
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
CACHE_DIR="${CACHE_DIR:-$SCRIPT_DIR/.cache}"
DESKTOP_FILE="${DESKTOP_FILE:-$HOME/.local/share/applications/granola.desktop}"
# Same feed the official macOS installer reads to find the latest release.
UPDATE_FEED="https://api.granola.ai/v1/check-for-update/Granola-mac-universal/latest-mac.yml"

die()  { printf '\033[31merror:\033[0m %s\n' "$*" >&2; exit 1; }
step() { printf '\n\033[1;36m==>\033[0m \033[1m%s\033[0m\n' "$*"; }
info() { printf '    %s\n' "$*"; }

case "$SRC" in -h|--help) die "usage: $0 [Granola-*-mac-*.zip | Granola.dmg]   (no argument: download the latest release; INSTALL_DIR=$INSTALL_DIR)";; esac
[[ -z "$SRC" || -f "$SRC" ]] || die "no such file: $SRC"

WORK="$(mktemp -d)"; trap 'rm -rf "$WORK"' EXIT
mkdir -p "$CACHE_DIR"


step "Checking prerequisites"

for cmd in node npm python3 curl make patch; do
  command -v "$cmd" >/dev/null || die "'$cmd' not found. Please install it."
done


SEVENZZ="$(command -v 7zz || true)"
if [[ -z "$SEVENZZ" ]]; then
  SEVENZZ="$CACHE_DIR/7zz"
  if [[ ! -x "$SEVENZZ" ]]; then
    info "7zz not found, downloading the official static build (LZFSE support)"
    curl -fsSL -o "$WORK/7z.tar.xz" https://www.7-zip.org/a/7z2501-linux-x64.tar.xz \
      || die "could not download 7zz; install it manually and re-run"
    tar xf "$WORK/7z.tar.xz" -C "$CACHE_DIR" 7zz
    chmod +x "$SEVENZZ"
  fi
fi
info "7zz:  $SEVENZZ"


CXX=""
for v in 15 14 13 12 11; do
  if command -v "g++-$v" >/dev/null; then CXX="g++-$v"; CC="gcc-$v"; break; fi
done
if [[ -z "$CXX" ]] && command -v g++ >/dev/null; then
  if [[ "$(g++ -dumpversion | cut -d. -f1)" -ge 11 ]]; then CXX=g++; CC=gcc; fi
fi
[[ -n "$CXX" ]] || die "need g++ 11 or newer (Electron's headers require C++20). Try: sudo apt install g++-11"
info "compiler: $CXX ($($CXX -dumpversion))"


if [[ -z "$SRC" ]]; then
  step "Downloading the latest Granola release"

  # The .dmg on granola.ai/download is now a ~1 MB installer that fetches the
  # app at runtime, so it holds no app.asar. Fetch the full app zip from the
  # same update feed that installer uses. The x64 zip is the smallest, and the
  # architecture does not matter: only the platform-independent JS is used.
  FEED_URL="$(curl -fsSL -o "$WORK/latest-mac.yml" -w '%{url_effective}' "$UPDATE_FEED")" \
    || die "could not reach Granola's update feed"
  GR_VER="$(sed -n 's/^version: *//p' "$WORK/latest-mac.yml" | head -1)"
  GR_ZIP="Granola-$GR_VER-mac-x64.zip"
  GR_SHA="$(awk -v u="url: $GR_ZIP" 'index($0,u){getline; sub(/^ *sha512: */,""); print; exit}' "$WORK/latest-mac.yml")"
  [[ -n "$GR_VER" && -n "$GR_SHA" ]] || die "unexpected update feed format; download the zip manually and pass it as an argument"
  info "latest release: $GR_VER"

  SRC="$CACHE_DIR/$GR_ZIP"
  if [[ ! -f "$SRC" ]]; then
    # The feed redirects to a per-release folder that also holds the zips.
    curl -fL --progress-bar -o "$SRC.part" "${FEED_URL%/*}/$GR_ZIP" || die "download failed"
    mv "$SRC.part" "$SRC"
  else
    info "using cached $GR_ZIP"
  fi
  python3 - "$SRC" "$GR_SHA" <<'PYEOF' || { rm -f "$SRC"; die "checksum mismatch for $GR_ZIP (deleted it, re-run to download again)"; }
import base64, hashlib, sys
h = hashlib.sha512()
with open(sys.argv[1], 'rb') as f:
    for chunk in iter(lambda: f.read(1 << 20), b''):
        h.update(chunk)
sys.exit(base64.b64encode(h.digest()).decode() != sys.argv[2])
PYEOF
  info "checksum verified"
fi


step "Locating Granola.app in $(basename "$SRC")"

# A full .dmg stores the bundle under Granola/Granola.app, the release zip at
# Granola.app. Find it by listing the archive instead of hard-coding either.
APP="$("$SEVENZZ" l -slt "$SRC" 2>/dev/null | awk '
  /^Path = .*Granola\.app\/Contents\/Resources\/app\.asar$/ && !found {
    sub(/^Path = /, ""); sub(/\/Contents\/Resources\/app\.asar$/, ""); print; found = 1
  }' || true)"
if [[ -z "$APP" ]]; then
  if "$SEVENZZ" l "$SRC" 2>/dev/null | grep -q 'Install Granola.app'; then
    die "$(basename "$SRC") is Granola's small installer, which downloads the app at runtime. Run $0 with no argument to download the full app instead."
  fi
  die "no Granola.app/Contents/Resources/app.asar in $SRC (is it a Granola .zip or .dmg?)"
fi
RES="$APP/Contents/Resources"
info "found $APP"


step "Reading Electron version"

"$SEVENZZ" e "$SRC" \
  "$APP/Contents/Frameworks/Electron Framework.framework/Versions/A/Resources/Info.plist" \
  -o"$WORK/fw" -y >/dev/null || die "could not read Electron's Info.plist from $SRC"
EL_VER="$(grep -A1 CFBundleVersion "$WORK/fw/Info.plist" | grep -oE '[0-9]+\.[0-9]+\.[0-9]+' | head -1)"
[[ -n "$EL_VER" ]] || die "could not determine the Electron version"
info "Electron $EL_VER"

step "Fetching the Linux Electron runtime"

ZIP="$CACHE_DIR/electron-v$EL_VER-linux-x64.zip"
if [[ ! -f "$ZIP" ]]; then
  URL="https://github.com/electron/electron/releases/download/v$EL_VER/electron-v$EL_VER-linux-x64.zip"
  info "downloading $URL"
  curl -fL --progress-bar -o "$ZIP.part" "$URL" || die "download failed"
  mv "$ZIP.part" "$ZIP"
else
  info "using cached $(basename "$ZIP")"
fi

rm -rf "$INSTALL_DIR"
mkdir -p "$INSTALL_DIR"
"$SEVENZZ" x "$ZIP" -o"$INSTALL_DIR" -y >/dev/null
chmod +x "$INSTALL_DIR/electron"
rm -f "$INSTALL_DIR/resources/default_app.asar"   # the "welcome to Electron" demo


step "Extracting the app payload"


"$SEVENZZ" x "$SRC" "$RES/app.asar" "$RES/app.asar.unpacked" "$RES/icons" \
  -o"$WORK/pkg" -y >/dev/null
cp -r "$WORK/pkg/$RES/app.asar" "$WORK/pkg/$RES/app.asar.unpacked" \
      "$WORK/pkg/$RES/icons" "$INSTALL_DIR/resources/"
cp "$INSTALL_DIR/resources/icons/icon.png" "$INSTALL_DIR/granola-icon.png"
"$SEVENZZ" e "$SRC" "$APP/Contents/Info.plist" -o"$WORK/appinfo" -y >/dev/null 2>&1 || true
APP_VER="$(grep -A1 CFBundleShortVersionString "$WORK/appinfo/Info.plist" 2>/dev/null | grep -oE '[0-9]+(\.[0-9]+)+' | head -1)"
info "Granola ${APP_VER:-?} payload installed"


step "Patching the platform string"

# api.granola.ai answers 500 Internal Server Error to any request carrying
# platform=linux, including the sign-in URL, so login is impossible without
# this. The app maps darwin->macOS and win32->Windows and passes anything else
# through verbatim; rewrite that fallback so Linux reports Windows.
#
# The replacement is byte-for-byte the same length (padded with spaces) because
# an .asar has a header that records file offsets. Stock Electron does not
# verify asar integrity on Linux, so an in-place edit is safe.
python3 - "$INSTALL_DIR/resources/app.asar" <<'PYEOF'
import sys, pathlib
p = pathlib.Path(sys.argv[1]); data = p.read_bytes(); total = 0
for pat in (b'?`Windows`:window.electron.platform', b'?`Windows`:process.platform'):
    rep = b'?`Windows`:`Windows`'.ljust(len(pat))
    total += data.count(pat)
    data = data.replace(pat, rep)
if total == 0:
    sys.exit("no platform fallback found. Granola's bundler output may have changed")
p.write_bytes(data)
print(f"    rewrote {total} platform fallback(s)")
PYEOF


step "Rebuilding better-sqlite3-multiple-ciphers for Linux"

# Granola ships a *patched* better-sqlite3-multiple-ciphers: it adds an
# updateHook() method that the renderer's cache layer calls on startup, and
# compiles SQLite with SQLITE_ENABLE_BYTECODE_VTAB. Stock npm builds have
# neither, so dropping in a prebuilt binary gets you a window that dies with
# "r.updateHook is not a function". The bundled .node file is macOS-only.
#
# Releases up to module 12.x shipped Granola's full C++ source in
# app.asar.unpacked: build that, adding the binding.gyp it lacks. From 13.x on
# they ship no source, so build the public npm release of the same version
# with patches/better-sqlite3-multiple-ciphers.patch, our port of their
# changes. Either way only the binary is replaced; Granola's JS wrapper stays.
BS3="$INSTALL_DIR/resources/app.asar.unpacked/node_modules/better-sqlite3-multiple-ciphers"
BS3_VER="$(node -p "require('$BS3/package.json').version")"
BS3_PATCH="$SCRIPT_DIR/patches/better-sqlite3-multiple-ciphers.patch"

( cd "$WORK" && npm pack "better-sqlite3-multiple-ciphers@$BS3_VER" --silent >/dev/null \
    && tar xzf better-sqlite3-multiple-ciphers-*.tgz ) \
  || die "could not download better-sqlite3-multiple-ciphers@$BS3_VER from npm"

if [[ -d "$BS3/src" ]]; then
  info "building Granola's own source of v$BS3_VER"
  cp -r "$BS3" "$WORK/bs3"
  cp "$WORK/package/binding.gyp" "$WORK/bs3/"
else
  info "building npm v$BS3_VER with Granola's changes ($(basename "$BS3_PATCH"))"
  mv "$WORK/package" "$WORK/bs3"
  # Some releases are packed with CRLF line endings, which patch refuses to match.
  find "$WORK/bs3/src" "$WORK/bs3/deps" -maxdepth 2 -type f \
    \( -name '*.cpp' -o -name '*.hpp' -o -name '*.gypi' \) -exec sed -i 's/\r$//' {} +
  ( cd "$WORK/bs3" && patch -p1 --forward --no-backup-if-mismatch -s <"$BS3_PATCH" ) \
    || die "$(basename "$BS3_PATCH") does not apply to v$BS3_VER. See \"Maintaining\" in README.md"
  ( cd "$WORK/bs3" && npm install --ignore-scripts --omit=dev --no-audit --no-fund --silent ) \
    || die "could not install the build dependencies (node-addon-api)"
fi

# --force_build=1 makes 13.x compile instead of picking the bundled prebuild.
( cd "$WORK/bs3" && CC="$CC" CXX="$CXX" npx --yes node-gyp rebuild --release --force_build=1 \
    --runtime=electron --target="$EL_VER" --arch=x64 \
    --dist-url=https://electronjs.org/headers ) >"$WORK/build.log" 2>&1 \
  || { tail -30 "$WORK/build.log"; die "native build failed (full log: $WORK/build.log)"; }

mkdir -p "$BS3/build/Release"
cp "$WORK/bs3/build/Release/better_sqlite3.node" "$BS3/build/Release/"


step "Installing launcher and desktop entry"

# System audio: on Linux Granola asks Electron for a loopback source, which
# Chromium serves from the default output's PulseAudio/PipeWire monitor. That
# works, but Granola leaves auto gain control on for this stream (it only turns
# it off for the mic), and Chromium's AGC then turns the monitor *source volume*
# down: 100% -> 8% within one recording. That volume sticks, so every later
# recording of the other side of the call is near silent. On macOS/Windows a
# loopback has no OS volume, so this only bites on Linux. This feature switch
# stops Chromium from touching OS input volumes at all; the mic is unaffected
# because Granola already disables AGC for it.
cat > "$INSTALL_DIR/granola.sh" <<EOF
#!/usr/bin/env bash
DIR="\$(cd "\$(dirname "\${BASH_SOURCE[0]}")" && pwd)"
exec "\$DIR/electron" --ozone-platform-hint=auto \\
  --disable-features=WebRtcAllowInputVolumeAdjustment "\$@"
EOF
chmod +x "$INSTALL_DIR/granola.sh"

mkdir -p "$(dirname "$DESKTOP_FILE")"
cat > "$DESKTOP_FILE" <<EOF
[Desktop Entry]
Type=Application
Name=Granola
Comment=AI Notepad for meetings
Exec=$INSTALL_DIR/granola.sh %U
Icon=$INSTALL_DIR/granola-icon.png
Terminal=false
Categories=Office;Utility;
StartupWMClass=granola
MimeType=x-scheme-handler/granola;
EOF

command -v update-desktop-database >/dev/null && update-desktop-database "$(dirname "$DESKTOP_FILE")" 2>/dev/null || true

command -v xdg-mime >/dev/null && xdg-mime default "$(basename "$DESKTOP_FILE")" x-scheme-handler/granola 2>/dev/null || true


step "Smoke-testing the native module"

ELECTRON_RUN_AS_NODE=1 NODE_PATH="$INSTALL_DIR/resources/app.asar/node_modules" \
  "$INSTALL_DIR/electron" -e "
    const Database = require('$BS3/lib/index.js');
    const db = new Database('$WORK/smoke.db');
    // Same cipher choice and key format as Granola's sqlite worker.
    const cipher = db.pragma('mc_aes_info', { simple: true }) === 'hardware' ? 'aegis' : 'chacha20';
    db.pragma(\"cipher = '\" + cipher + \"'\");
    db.pragma('key = \"raw:hex:' + 'ab'.repeat(32) + '\"');
    db.pragma('journal_mode = WAL');
    db.exec('CREATE TABLE t(a)');
    const events = [];
    db.updateHook((op, schema, table, rowid) => events.push([op, schema, table, rowid].join(':')));
    db.prepare('INSERT INTO t VALUES (1)').run();
    db.prepare('UPDATE t SET a = 2 WHERE a = 1').run();
    if (db.prepare('SELECT count(*) c FROM t').get().c !== 1) throw new Error('insert failed');
    if (events.join() !== 'insert:main:t:1,update:main:t:1') throw new Error('updateHook reported ' + JSON.stringify(events));
    if (!(db.prepare(\"SELECT count(*) c FROM bytecode('SELECT 1')\").get().c > 0)) throw new Error('no bytecode vtab');
    db.close();
  " || die "smoke test failed, the app would not start"
info "encrypted database, updateHook and bytecode vtab all work"

printf '\n\033[32m✓ Granola %s is installed.\033[0m\n' "$APP_VER"
printf '  Launch it from your application menu, or run:\n    %s\n\n' "$INSTALL_DIR/granola.sh"
