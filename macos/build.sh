#!/bin/bash
# Builds ProminenceOverlay.app (universal: arm64 + x86_64), signs it, installs it to ~/Applications and (re)loads the
# login LaunchAgent (which starts it; first launch shows the setup panel).
#   ./build.sh               build + sign + install + launch      (same as ./install.sh)
#   ./build.sh --no-install  build + sign only (build/ProminenceOverlay.app)
#
# Signing: macOS keys privacy grants (Screen Recording) to the app's designated requirement. Ad-hoc signatures pin
# the DR to the cdhash, so every rebuild looks like a new app. By default every build is signed by the same
# self-signed certificate "Prominence Overlay Local Signing" with a fixed DR (bundle id + that certificate), so
# grants survive rebuilds. The identity is created once on this machine, in its own keychain
# (prominence-overlay-signing.keychain-db, password in ~/Library/Application Support/ProminenceOverlay/signing) so
# codesign never has to ask for the login keychain password. SIGN_ID=<identity> signs with another identity instead
# (SIGN_ID=- = ad-hoc, what the release builds use). ARCHS="arm64" builds one architecture; VERSION sets the
# version in Info.plist.
set -euo pipefail
cd "$(dirname "$0")"
OUT=build/ProminenceOverlay.app
BUNDLE_ID=com.prominence.overlay
APP="$HOME/Applications/ProminenceOverlay.app"
AGENT="$HOME/Library/LaunchAgents/$BUNDLE_ID.plist"
LOG="$HOME/Library/Logs/ProminenceOverlay.log"
SIGN_NAME="Prominence Overlay Local Signing"
SIGN_DIR="$HOME/Library/Application Support/ProminenceOverlay/signing"
SIGN_KC="$HOME/Library/Keychains/prominence-overlay-signing.keychain-db"
DOMAIN="gui/$(id -u)"

# Creates the signing identity once; sets SIGN_SHA (the certificate's SHA-1, which the DR pins).
ensure_identity() {
  mkdir -p "$SIGN_DIR"; chmod 700 "$SIGN_DIR"
  [ -s "$SIGN_DIR/keychain.pass" ] || { (umask 077; /usr/bin/openssl rand -hex 24 > "$SIGN_DIR/keychain.pass"); }
  local pass; pass="$(cat "$SIGN_DIR/keychain.pass")"
  if [ -f "$SIGN_KC" ] && ! security unlock-keychain -p "$pass" "$SIGN_KC" 2>/dev/null; then
    echo "signing keychain doesn't open with the saved password; recreating it (grant Screen Recording once more)"
    security delete-keychain "$SIGN_KC" 2>/dev/null || rm -f "$SIGN_KC"
  fi
  if [ ! -f "$SIGN_KC" ]; then
    security create-keychain -p "$pass" "$SIGN_KC"
    security set-keychain-settings "$SIGN_KC"   # no auto-lock
    security unlock-keychain -p "$pass" "$SIGN_KC"
  fi
  # codesign only looks for identities in the user's keychain search list
  local list=()
  while IFS= read -r k; do k="${k#"${k%%[![:space:]]*}"}"; k="${k#\"}"; k="${k%\"}"; [ -n "$k" ] && list+=("$k"); done \
    < <(security list-keychains -d user)
  local found=0
  for k in ${list[@]+"${list[@]}"}; do [ "$k" = "$SIGN_KC" ] && found=1; done
  [ $found = 1 ] || security list-keychains -d user -s ${list[@]+"${list[@]}"} "$SIGN_KC"
  if ! security find-certificate -c "$SIGN_NAME" "$SIGN_KC" >/dev/null 2>&1; then
    echo "creating code-signing identity \"$SIGN_NAME\""
    local tmp; tmp="$(mktemp -d)"
    cat > "$tmp/cert.cnf" <<CNF
[req]
distinguished_name = dn
x509_extensions = ext
prompt = no
[dn]
CN = $SIGN_NAME
[ext]
basicConstraints = critical, CA:false
keyUsage = critical, digitalSignature
extendedKeyUsage = critical, codeSigning
subjectKeyIdentifier = hash
CNF
    /usr/bin/openssl req -x509 -newkey rsa:2048 -nodes -keyout "$tmp/key.pem" -out "$tmp/cert.pem" -days 36500 \
      -config "$tmp/cert.cnf" 2>/dev/null
    /usr/bin/openssl pkcs12 -export -inkey "$tmp/key.pem" -in "$tmp/cert.pem" -name "$SIGN_NAME" \
      -out "$tmp/id.p12" -passout pass:import
    security import "$tmp/id.p12" -k "$SIGN_KC" -P import -T /usr/bin/codesign >/dev/null
    security set-key-partition-list -S apple-tool:,apple:,codesign: -s -k "$pass" "$SIGN_KC" >/dev/null
    rm -rf "$tmp"
    # grants made for the old (ad-hoc) signature can't match the new identity; clear them so macOS asks fresh
    tccutil reset ScreenCapture "$BUNDLE_ID" >/dev/null 2>&1 || true
  fi
  SIGN_SHA="$(security find-certificate -c "$SIGN_NAME" -Z "$SIGN_KC" | awk '/SHA-1/{print $NF}')"
  [ -n "$SIGN_SHA" ] || { echo "no signing certificate"; exit 1; }
}

rm -rf "$OUT" build/vfs
mkdir -p "$OUT/Contents/MacOS" "$OUT/Contents/Resources"
# Command Line Tools 16.x can ship a stale usr/include/swift/module.modulemap next to bridging.modulemap, and the two
# both define SwiftBridging ("redefinition of module"). Hide the stale one through a VFS overlay instead of sudo rm.
VFS=()
CLT_SWIFT="$(xcode-select -p)/usr/include/swift"
if [ -f "$CLT_SWIFT/module.modulemap" ] && [ -f "$CLT_SWIFT/bridging.modulemap" ]; then
  mkdir -p build/vfs; : > build/vfs/empty.modulemap
  cat > build/vfs/overlay.yaml <<YAML
{"version": 0, "case-sensitive": "false", "roots": [{"name": "$CLT_SWIFT", "type": "directory",
 "contents": [{"name": "module.modulemap", "type": "file", "external-contents": "$PWD/build/vfs/empty.modulemap"}]}]}
YAML
  VFS=(-vfsoverlay "$PWD/build/vfs/overlay.yaml")
fi
BINS=()
for arch in ${ARCHS:-arm64 x86_64}; do
  swiftc -O -swift-version 5 -target "$arch-apple-macos14.0" ${VFS[@]+"${VFS[@]}"} \
    -framework AppKit -framework ScreenCaptureKit -framework Carbon -framework QuartzCore \
    -o "build/ProminenceOverlay-$arch" Sources/*.swift
  BINS+=("build/ProminenceOverlay-$arch")
done
lipo -create "${BINS[@]}" -output "$OUT/Contents/MacOS/ProminenceOverlay"
rm -f "${BINS[@]}"
cp Info.plist "$OUT/Contents/Info.plist"
if [ -n "${VERSION:-}" ]; then
  /usr/libexec/PlistBuddy -c "Set :CFBundleShortVersionString ${VERSION#v}" "$OUT/Contents/Info.plist"
  /usr/libexec/PlistBuddy -c "Set :CFBundleVersion ${VERSION#v}" "$OUT/Contents/Info.plist"
fi
cp com.prominence.overlay.plist.in "$OUT/Contents/Resources/"   # the app rewrites the LaunchAgent from it

# app icon: the same one the Windows/Linux app uses
cp ../app/src-tauri/icons/icon.icns "$OUT/Contents/Resources/AppIcon.icns"

if [ -n "${SIGN_ID:-}" ]; then
  codesign --force --sign "$SIGN_ID" --identifier "$BUNDLE_ID" "$OUT"
else
  ensure_identity
  codesign --force --timestamp=none --sign "$SIGN_SHA" --identifier "$BUNDLE_ID" \
    -r="designated => identifier \"$BUNDLE_ID\" and certificate leaf = H\"$SIGN_SHA\"" "$OUT"
fi
codesign --verify --strict "$OUT"
echo "built $OUT"
codesign -d -r- "$OUT" 2>&1 | grep designated
[ "${1:-}" = "--no-install" ] && exit 0

launchctl bootout "$DOMAIN/$BUNDLE_ID" 2>/dev/null || true
pkill -x ProminenceOverlay 2>/dev/null || true
mkdir -p "$HOME/Applications" "$(dirname "$AGENT")" "$(dirname "$LOG")"
rm -rf "$APP"
ditto "$OUT" "$APP"
sed -e "s#@APP@#$APP#" -e "s#@LOG@#$LOG#" com.prominence.overlay.plist.in > "$AGENT"
if launchctl print-disabled "$DOMAIN" | grep -E "\"$BUNDLE_ID\" => (disabled|true)" >/dev/null; then
  # start at login was switched off in the setup panel: respect that, just open it
  open "$APP"
  echo "installed $APP (start at login is off)"
else
  for i in 1 2 3 4 5; do  # bootout finishes asynchronously
    launchctl bootstrap "$DOMAIN" "$AGENT" 2>/dev/null && break
    sleep 1
  done
  launchctl print "$DOMAIN/$BUNDLE_ID" >/dev/null 2>&1 || { echo "LaunchAgent didn't load"; exit 1; }
  echo "installed $APP, LaunchAgent $AGENT (RunAtLoad + KeepAlive; log: $LOG)"
fi
