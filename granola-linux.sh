#!/usr/bin/env bash

set -euo pipefail

SRC="${1:-}"
INSTALL_DIR="${INSTALL_DIR:-$HOME/Applications/granola}"
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
CACHE_DIR="${CACHE_DIR:-$SCRIPT_DIR/.cache}"
DESKTOP_FILE="${DESKTOP_FILE:-$HOME/.local/share/applications/granola.desktop}"
APPARMOR_PROFILE=/etc/apparmor.d/granola
# Same feed the official macOS installer reads to find the latest release.
UPDATE_FEED="https://api.granola.ai/v1/check-for-update/Granola-mac-universal/latest-mac.yml"
# Pinned tools. Bump the version and hash together.
SEVENZIP_URL="https://www.7-zip.org/a/7z2501-linux-x64.tar.xz"
SEVENZIP_SHA256="4ca3b7c6f2f67866b92622818b58233dc70367be2f36b498eb0bdeaaa44b53f4"
NODE_GYP="node-gyp@13"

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
    curl -fsSL -o "$WORK/7z.tar.xz" "$SEVENZIP_URL" \
      || die "could not download 7zz; install it manually and re-run"
    echo "$SEVENZIP_SHA256  $WORK/7z.tar.xz" | sha256sum -c --quiet - \
      || die "checksum mismatch for $SEVENZIP_URL"
    tar xf "$WORK/7z.tar.xz" -C "$CACHE_DIR" 7zz
    chmod +x "$SEVENZZ"
  fi
fi
info "7zz:  $SEVENZZ"


CXX=""
# Newest first, past what exists today, so a newer versioned g++ is still found.
for v in $(seq 30 -1 11); do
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
  # same update feed that installer uses. Any of the macOS zips works, since
  # only the platform-independent JS is used; prefer the smaller single-arch
  # ones. Names come from the feed rather than being built from the version.
  FEED_URL="$(curl -fsSL -o "$WORK/latest-mac.yml" -w '%{url_effective}' "$UPDATE_FEED")" \
    || die "could not reach Granola's update feed"
  GR_VER="$(sed -n 's/^version: *//p' "$WORK/latest-mac.yml" | head -1)"
  # One "<name> <sha512>" line per file listed under `files:`.
  awk '/^ *- url: /{u=$3} /^ +sha512: /{if(u){print u, $2; u=""}}' "$WORK/latest-mac.yml" >"$WORK/zips"
  GR_ZIP="" GR_SHA=""
  for arch in x64 arm64 universal; do
    read -r GR_ZIP GR_SHA < <(grep -E -- "-mac-$arch\.zip " "$WORK/zips" || true) || true
    [[ -n "$GR_ZIP" ]] && break
  done
  [[ -n "$GR_VER" && -n "$GR_ZIP" && -n "$GR_SHA" ]] \
    || die "unexpected update feed format; download the zip manually and pass it as an argument"
  [[ "$GR_ZIP" =~ ^[A-Za-z0-9._-]+$ ]] || die "unexpected file name in the update feed: $GR_ZIP"
  info "latest release: $GR_VER ($GR_ZIP)"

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

EL_BASE="https://github.com/electron/electron/releases/download/v$EL_VER"
EL_FILE="electron-v$EL_VER-linux-x64.zip"
ZIP="$CACHE_DIR/$EL_FILE"
if [[ ! -f "$ZIP" ]]; then
  info "downloading $EL_BASE/$EL_FILE"
  curl -fL --progress-bar -o "$ZIP.part" "$EL_BASE/$EL_FILE" || die "download failed"
  mv "$ZIP.part" "$ZIP"
else
  info "using cached $EL_FILE"
fi
# Electron publishes a SHASUMS256.txt with every release.
curl -fsSL -o "$WORK/SHASUMS256.txt" "$EL_BASE/SHASUMS256.txt" || die "could not download Electron's checksums"
EL_SHA="$(awk -v f="*$EL_FILE" '$2 == f {print $1}' "$WORK/SHASUMS256.txt")"
[[ -n "$EL_SHA" ]] || die "$EL_FILE is not listed in Electron's SHASUMS256.txt"
echo "$EL_SHA  $ZIP" | sha256sum -c --quiet - \
  || { rm -f "$ZIP"; die "checksum mismatch for $EL_FILE (deleted it, re-run to download again)"; }
info "checksum verified"

rm -rf "$INSTALL_DIR"
mkdir -p "$INSTALL_DIR"
"$SEVENZZ" x "$ZIP" -o"$INSTALL_DIR" -y >/dev/null
rm -f "$INSTALL_DIR/resources/default_app.asar"   # the "welcome to Electron" demo
# Electron reports app.isPackaged = false when its executable is called
# "electron", and Granola then runs as a development build: it trusts its dev
# domains, reports itself as "development", downloads React DevTools at
# startup, and looks for its tray icons and UI media inside app.asar, where
# they are not. Any other name makes it a packaged (production) app.
mv "$INSTALL_DIR/electron" "$INSTALL_DIR/granola"
chmod +x "$INSTALL_DIR/granola"


step "Extracting the app payload"


# A packaged build reads its icons and UI images (ui-media) from resources/.
# The other folders there (native, native-host, managed-update) are macOS
# binaries and scripts that only darwin code paths use.
"$SEVENZZ" x "$SRC" "$RES/app.asar" "$RES/app.asar.unpacked" "$RES/icons" "$RES/ui-media" \
  -o"$WORK/pkg" -y >/dev/null
cp -r "$WORK/pkg/$RES/app.asar" "$WORK/pkg/$RES/app.asar.unpacked" \
      "$WORK/pkg/$RES/icons" "$INSTALL_DIR/resources/"
[[ -d "$WORK/pkg/$RES/ui-media" ]] && cp -r "$WORK/pkg/$RES/ui-media" "$INSTALL_DIR/resources/"
# mac-icon.png is the app icon (the green spiral). icon.png is an older plain
# black logo; fall back to it for releases that do not ship mac-icon.png.
ICON="$INSTALL_DIR/resources/icons/mac-icon.png"
[[ -f "$ICON" ]] || ICON="$INSTALL_DIR/resources/icons/icon.png"
cp "$ICON" "$INSTALL_DIR/granola-icon.png"
"$SEVENZZ" e "$SRC" "$APP/Contents/Info.plist" -o"$WORK/appinfo" -y >/dev/null 2>&1 || true
APP_VER="$(grep -A1 CFBundleShortVersionString "$WORK/appinfo/Info.plist" 2>/dev/null | grep -oE '[0-9]+(\.[0-9]+)+' | head -1)"
info "Granola ${APP_VER:-?} payload installed"


step "Patching app.asar"

# Same-length byte patches, such as reporting the platform as Windows so that
# Granola's API accepts sign-in. Each one is explained in the script.
python3 "$SCRIPT_DIR/scripts/patch-asar.py" "$INSTALL_DIR/resources/app.asar" \
  || die "could not patch app.asar"


step "Fixing the tray icon and the meeting indicator"

# The tray shows icons/iconTemplate*.png: black macOS template glyphs, which
# are invisible on a dark panel. Swap in the app icon at the same sizes.
# Cosmetic, so anything unexpected only warns.
TRAY_SRC="$INSTALL_DIR/resources/icons/mac-icon.png"
if [[ -f "$TRAY_SRC" ]] && compgen -G "$INSTALL_DIR/resources/icons/iconTemplate*.png" >/dev/null; then
  python3 "$SCRIPT_DIR/scripts/tray-icon.py" "$TRAY_SRC" "$INSTALL_DIR"/resources/icons/iconTemplate*.png \
    || printf '\033[33mwarning:\033[0m could not replace the tray icon; it may be invisible on dark panels\n' >&2
else
  info "tray icon left as shipped (no mac-icon.png or iconTemplate.png in this release)"
fi

# Pressing the mouse on the meeting indicator calls a drag addon that exits
# the whole app on Wayland. The override explains why and turns it off there.
DRAG="$INSTALL_DIR/resources/app.asar.unpacked/node_modules/electron-click-drag-plugin"
if [[ -f "$DRAG/index.js" ]]; then
  mv "$DRAG/index.js" "$DRAG/index.granola.js"
  install -m 644 "$SCRIPT_DIR/overrides/electron-click-drag-plugin.js" "$DRAG/index.js"
  info "meeting indicator: drag turned off on Wayland, where it would crash the app"
elif [[ -d "$DRAG" ]]; then
  die "electron-click-drag-plugin has no index.js in app.asar.unpacked; see overrides/electron-click-drag-plugin.js"
fi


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
( cd "$WORK/bs3" && CC="$CC" CXX="$CXX" npx --yes "$NODE_GYP" rebuild --release --force_build=1 \
    --runtime=electron --target="$EL_VER" --arch=x64 \
    --dist-url=https://electronjs.org/headers ) >"$WORK/build.log" 2>&1 \
  || { tail -30 "$WORK/build.log"; die "native build failed (full log: $WORK/build.log)"; }

mkdir -p "$BS3/build/Release"
cp "$WORK/bs3/build/Release/better_sqlite3.node" "$BS3/build/Release/"


step "Installing launcher and desktop entry"

# The launcher's comments explain its Electron flags, including the one that
# keeps system audio capture from silencing itself.
install -m 755 "$SCRIPT_DIR/launcher/granola.sh" "$INSTALL_DIR/granola.sh"

mkdir -p "$(dirname "$DESKTOP_FILE")"
cat > "$DESKTOP_FILE" <<EOF
[Desktop Entry]
Type=Application
Name=Granola
Comment=AI Notepad for meetings
Exec=$INSTALL_DIR/granola.sh %U
Icon=$INSTALL_DIR/granola-icon.png
Terminal=false
Categories=Office;
StartupWMClass=granola
MimeType=x-scheme-handler/granola;
EOF

command -v update-desktop-database >/dev/null && update-desktop-database "$(dirname "$DESKTOP_FILE")" 2>/dev/null || true

command -v xdg-mime >/dev/null && xdg-mime default "$(basename "$DESKTOP_FILE")" x-scheme-handler/granola 2>/dev/null || true


step "Smoke-testing the native module"

ELECTRON_RUN_AS_NODE=1 NODE_PATH="$INSTALL_DIR/resources/app.asar/node_modules" \
  "$INSTALL_DIR/granola" "$SCRIPT_DIR/scripts/smoke-test.js" "$INSTALL_DIR" \
  || die "smoke test failed, the app would not start"
info "encrypted database, updateHook, bytecode vtab and every native call Granola makes all work"


# Ubuntu 23.10 and later restrict unprivileged user namespaces through
# AppArmor. Chromium's sandbox needs them, so Electron falls back to its setuid
# chrome-sandbox helper, which a user install can't make root-owned, and
# aborts: "The SUID sandbox helper binary was found, but is not configured
# correctly". From the app menu Granola then just doesn't open; a terminal
# that already runs under a permissive profile (some IDEs) hides the problem.
# Ubuntu's own fix for Chrome and VS Code is a profile that grants the binary
# user namespaces and leaves it otherwise unconfined, so install one of those.
# The binary sits in a folder you can write to, so anything running as you
# could use that path to get user namespaces: the same exposure as turning the
# restriction off, but limited to one path.
if [[ "$(cat /proc/sys/kernel/apparmor_restrict_unprivileged_userns 2>/dev/null)" == 1 ]]; then
  step "Allowing Chromium's sandbox under AppArmor"
  cat >"$WORK/apparmor" <<EOF
# Installed by granola-linux.sh. Lets Granola's Electron create the user
# namespaces its sandbox needs. The app is otherwise unconfined.
abi <abi/4.0>,
include <tunables/global>

profile granola "$INSTALL_DIR/granola" flags=(unconfined) {
  userns,

  include if exists <local/granola>
}
EOF
  if cmp -s "$WORK/apparmor" "$APPARMOR_PROFILE"; then
    info "$APPARMOR_PROFILE is up to date"
  else
    info "installing $APPARMOR_PROFILE (asks for your password)"
    if sudo install -m 644 "$WORK/apparmor" "$APPARMOR_PROFILE" \
        && sudo apparmor_parser -r "$APPARMOR_PROFILE"; then
      info "profile loaded"
    else
      cp "$WORK/apparmor" "$CACHE_DIR/granola.apparmor"
      printf '\033[33mwarning:\033[0m could not install the AppArmor profile, so Granola will not start from the app menu. Install it with:\n' >&2
      printf '    sudo install -m 644 %q %q && sudo apparmor_parser -r %q\n' \
        "$CACHE_DIR/granola.apparmor" "$APPARMOR_PROFILE" "$APPARMOR_PROFILE" >&2
    fi
  fi
fi

printf '\n\033[32m✓ Granola %s is installed.\033[0m\n' "$APP_VER"
printf '  Launch it from your application menu, or run:\n    %s\n\n' "$INSTALL_DIR/granola.sh"
