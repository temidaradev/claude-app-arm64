#!/usr/bin/env bash
# Builds Claude Desktop for Linux from Anthropic's official Windows release.
#
# Nothing of Anthropic's is stored in this repo: the app is downloaded from
# Anthropic's own update server at build time, checked against the checksum
# that server publishes, and repackaged with a Linux Electron of the same
# version. See README.md.
#
#   ./build.sh            build for this machine's arch into ./build
#   ./build.sh --deb      also produce a .deb
#   ./build.sh --arch x64 cross-pick the Electron arch (arm64 | x64)
set -euo pipefail

HERE="$(cd "$(dirname "$0")" && pwd)"
CACHE="$HERE/cache"
BUILD="$HERE/build"
ASAR_VERSION="3.2.17"
FEED="https://downloads.claude.ai/releases/win32/x64"

arch=""
make_deb=0
while [ $# -gt 0 ]; do
  case "$1" in
    --arch) arch="$2"; shift 2 ;;
    --deb) make_deb=1; shift ;;
    -h|--help) sed -n '2,13p' "$0"; exit 0 ;;
    *) echo "unknown option: $1" >&2; exit 2 ;;
  esac
done
if [ -z "$arch" ]; then
  case "$(uname -m)" in
    aarch64|arm64) arch=arm64 ;;
    x86_64|amd64) arch=x64 ;;
    *) echo "unsupported machine $(uname -m); pass --arch" >&2; exit 2 ;;
  esac
fi

log() { printf '\033[1m==>\033[0m %s\n' "$*"; }
need() { command -v "$1" >/dev/null || { echo "missing tool: $1 ($2)" >&2; exit 1; }; }
need curl curl
need 7z "p7zip-full / 7zip"
need node "nodejs >= 18"
need npm npm
need unzip unzip
need sha1sum coreutils
need sha256sum coreutils
[ "$make_deb" = 0 ] || need dpkg-deb dpkg

mkdir -p "$CACHE"
WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT

# --- 1. Latest Windows release from the update feed --------------------------
log "Reading Anthropic's release feed"
releases="$(curl -fsSL "$FEED/RELEASES" | tr -d '\r' | sed 's/^\xEF\xBB\xBF//')"
line="$(printf '%s\n' "$releases" | grep -- '-full\.nupkg' | tail -1)"
read -r sha1 nupkg _size <<<"$line"
version="${nupkg#AnthropicClaude-}"; version="${version%-full.nupkg}"
[ -n "$sha1" ] && [ -n "$version" ] || { echo "could not parse RELEASES feed" >&2; exit 1; }
log "Claude Desktop $version"

if [ ! -f "$CACHE/$nupkg" ] || ! echo "$(tr 'A-F' 'a-f' <<<"$sha1")  $CACHE/$nupkg" | sha1sum -c --status; then
  log "Downloading $nupkg"
  curl -fL --progress-bar -o "$CACHE/$nupkg.part" "$FEED/$nupkg"
  mv "$CACHE/$nupkg.part" "$CACHE/$nupkg"
fi
echo "$(tr 'A-F' 'a-f' <<<"$sha1")  $CACHE/$nupkg" | sha1sum -c --status \
  || { echo "checksum mismatch for $nupkg" >&2; rm -f "$CACHE/$nupkg"; exit 1; }

log "Unpacking"
7z x -y -o"$WORK/nupkg" "$CACHE/$nupkg" >/dev/null
WIN="$WORK/nupkg/lib/net45"

# --- 2. Matching Linux Electron ----------------------------------------------
electron="$(grep -a -o -m1 -E 'Electron/[0-9]+\.[0-9]+\.[0-9]+' "$WIN/claude.exe" | head -1 | cut -d/ -f2)"
[ -n "$electron" ] || { echo "could not find the Electron version in claude.exe" >&2; exit 1; }
log "Electron $electron ($arch)"
ezip="electron-v$electron-linux-$arch.zip"
ebase="https://github.com/electron/electron/releases/download/v$electron"
[ -f "$CACHE/$ezip" ] || curl -fL --progress-bar -o "$CACHE/$ezip" "$ebase/$ezip"
curl -fsSL -o "$WORK/SHASUMS256.txt" "$ebase/SHASUMS256.txt"
want="$(grep -E "[ *]$ezip\$" "$WORK/SHASUMS256.txt" | cut -d' ' -f1)"
echo "$want  $CACHE/$ezip" | sha256sum -c --status \
  || { echo "checksum mismatch for $ezip" >&2; rm -f "$CACHE/$ezip"; exit 1; }

# --- 3. Patch the app ---------------------------------------------------------
log "Preparing app.asar"
npm install --prefix "$WORK/tools" --silent --no-audit --no-fund "@electron/asar@$ASAR_VERSION" >/dev/null
asar() { node "$WORK/tools/node_modules/@electron/asar/bin/asar.js" "$@"; }
asar extract "$WIN/resources/app.asar" "$WORK/app"

native="$WORK/app/node_modules/@ant/claude-native"
[ -d "$native" ] || { echo "@ant/claude-native moved; this script needs updating" >&2; exit 1; }
rm -f "$native"/*.node
cp "$HERE/stub/claude-native/index.js" "$native/index.js"
# Entry point: Linux shims first, then the app's own launcher.
main="$(node -p 'require(process.argv[1]).main' "$WORK/app/package.json")"
[ "$main" = ".vite/build/launcher.js" ] || { echo "app entry point is now $main; this script needs updating" >&2; exit 1; }
cp "$HERE/stub/linux-shim.js" "$WORK/app/.vite/build/linux-shim.js"
node -e 'const f=process.argv[1],fs=require("fs"),p=JSON.parse(fs.readFileSync(f));p.main=".vite/build/linux-shim.js";fs.writeFileSync(f,JSON.stringify(p,null,2))' "$WORK/app/package.json"
# Windows prebuilds only; the app treats node-pty as optional.
rm -rf "$WORK/app/node_modules/node-pty/prebuilds"/win32-*

# --- 4. Assemble --------------------------------------------------------------
APPDIR="$BUILD/claude-desktop"
log "Assembling $APPDIR"
rm -rf "$APPDIR"; mkdir -p "$APPDIR"
unzip -q "$CACHE/$ezip" -d "$APPDIR"
mv "$APPDIR/electron" "$APPDIR/claude-desktop"
rm -f "$APPDIR/resources/default_app.asar"
asar pack "$WORK/app" "$APPDIR/resources/app.asar" --unpack '*.node'

# Data files the app reads from process.resourcesPath; Windows binaries stay out.
for f in "$WIN/resources"/*; do
  case "$(basename "$f")" in
    app.asar|app.asar.unpacked|*.exe|*.dll|*.ico) ;;
    *) cp -a "$f" "$APPDIR/resources/" ;;
  esac
done
if [ -d "$WIN/resources/app.asar.unpacked/resources" ]; then
  mkdir -p "$APPDIR/resources/app.asar.unpacked"
  cp -a "$WIN/resources/app.asar.unpacked/resources" "$APPDIR/resources/app.asar.unpacked/"
  find "$APPDIR/resources/app.asar.unpacked/resources" \( -name '*.exe' -o -name '*.dll' -o -name '*.node' \) -delete
fi

# Icon: the largest PNG among claude.exe's icon resources.
7z e -y -o"$WORK/icons" "$WIN/claude.exe" '.rsrc/*/ICON/*' >/dev/null 2>&1 || true
icon=""
for f in $(ls -S "$WORK/icons" 2>/dev/null); do
  if head -c 8 "$WORK/icons/$f" | grep -q 'PNG'; then icon="$WORK/icons/$f"; break; fi
done
if [ -n "$icon" ]; then cp "$icon" "$APPDIR/claude-desktop.png"
else cp "$APPDIR/resources/TrayIconLinux.png" "$APPDIR/claude-desktop.png" 2>/dev/null || true; fi

install -m755 "$HERE/packaging/claude-desktop.sh" "$APPDIR/claude-desktop.sh"
echo "$version" > "$APPDIR/CLAUDE_VERSION"
log "Built Claude Desktop $version for linux-$arch in $APPDIR"

# --- 5. Optional .deb ---------------------------------------------------------
if [ "$make_deb" = 1 ]; then
  debarch="$([ "$arch" = arm64 ] && echo arm64 || echo amd64)"
  root="$WORK/deb"
  mkdir -p "$root/DEBIAN" "$root/opt" "$root/usr/bin" "$root/usr/share/applications" \
           "$root/usr/share/icons/hicolor/256x256/apps"
  cp -a "$APPDIR" "$root/opt/claude-desktop"
  ln -s /opt/claude-desktop/claude-desktop.sh "$root/usr/bin/claude-desktop"
  sed "s|@EXEC@|/usr/bin/claude-desktop|; s|@ICON@|claude-desktop|" \
    "$HERE/packaging/claude-desktop.desktop.in" > "$root/usr/share/applications/claude-desktop.desktop"
  cp "$APPDIR/claude-desktop.png" "$root/usr/share/icons/hicolor/256x256/apps/claude-desktop.png"
  cat > "$root/DEBIAN/control" <<EOF
Package: claude-desktop
Version: $version
Architecture: $debarch
Maintainer: claude-app-arm64 build script
Depends: libgtk-3-0 | libgtk-3-0t64, libnss3, libasound2 | libasound2t64, libgbm1
Description: Claude Desktop, repackaged for Linux (unofficial)
 Built locally from Anthropic's Windows release. Not supported by Anthropic.
EOF
  cat > "$root/DEBIAN/postinst" <<'EOF'
#!/bin/sh
chown root:root /opt/claude-desktop/chrome-sandbox && chmod 4755 /opt/claude-desktop/chrome-sandbox || true
EOF
  chmod 755 "$root/DEBIAN/postinst"
  out="$BUILD/claude-desktop_${version}_${debarch}.deb"
  dpkg-deb --root-owner-group --build "$root" "$out" >/dev/null
  log "Wrote $out"
fi
