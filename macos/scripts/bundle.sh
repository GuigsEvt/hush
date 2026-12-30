#!/bin/zsh
# Builds dist/<Name>.app: the SwiftUI app plus an embedded Python (python-build-standalone,
# pinned and checksum-verified) running the backend. Signs every Mach-O inside, hardened runtime.
#
#   DEVELOPER_ID   signing identity, name or SHA-1. Default: the maintainer's Developer ID (by SHA-1,
#                  the name is not needed); ad hoc when that identity is not in this keychain. "-" forces ad hoc.
#   DIST=1         distribution build: adds secure timestamps (needs the network). Local builds skip them.
#
# A stable identity matters even locally: macOS ties Accessibility and Input Monitoring to the
# signature, and an ad hoc one changes at every build.
set -euo pipefail
setopt null_glob
cd "${0:A:h}/.."
REPO=${PWD:h}

# Name and bundle ID come from Brand.swift, the version from the backend package: nothing is repeated.
NAME=$(sed -n 's/.*static let name = "\(.*\)".*/\1/p' Sources/HushCore/Brand.swift)
BUNDLE_ID=$(sed -n 's/.*static let bundleID = "\(.*\)".*/\1/p' Sources/HushCore/Brand.swift)
VERSION=$(sed -n 's/^VERSION = "\(.*\)"/\1/p' "$REPO/hush_backend/__init__.py")
[[ -n $NAME && -n $BUNDLE_ID && -n $VERSION ]] || { echo "cannot read name, bundle ID or version" >&2; exit 1; }

PY_RELEASE=20261110
PY_VERSION=3.12.16
PY_SHA256=e956e60bc9465d577ef8062059aa05cd3a2665b4b8678a2ed24e432368330b8f
PY_ARCHIVE=cpython-$PY_VERSION+$PY_RELEASE-aarch64-apple-darwin-install_only.tar.gz

mkdir -p vendor
if [[ ! -f vendor/$PY_ARCHIVE ]]; then
  curl -fL --retry 3 -o "vendor/$PY_ARCHIVE.part" \
    "https://github.com/astral-sh/python-build-standalone/releases/download/$PY_RELEASE/${PY_ARCHIVE//+/%2B}"
  mv "vendor/$PY_ARCHIVE.part" "vendor/$PY_ARCHIVE"
fi
echo "$PY_SHA256  vendor/$PY_ARCHIVE" | shasum -a 256 -c - >/dev/null || { echo "checksum mismatch: vendor/$PY_ARCHIVE" >&2; exit 1; }

swift build -c release --product Hush
BIN=$(swift build -c release --show-bin-path)
APP="dist/$NAME.app"
RES="$APP/Contents/Resources"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$RES"
cp "$BIN/Hush" "$APP/Contents/MacOS/$NAME"
sed -e "s/__NAME__/$NAME/g" -e "s/__BUNDLE_ID__/$BUNDLE_ID/g" -e "s/__VERSION__/$VERSION/g" \
  Resources/Info.plist > "$APP/Contents/Info.plist"
cp Resources/AppIcon/AppIcon.icns "$RES/"

# --- Python runtime and packages -------------------------------------------------
tar -xzf "vendor/$PY_ARCHIVE" -C "$RES"
PY="$RES/python/bin/python3"
SITE="$RES/python/lib/python3.12/site-packages"
PORTAUDIO=$(brew --prefix portaudio 2>/dev/null) || { echo "brew install portaudio (needed to build PyAudio)" >&2; exit 1; }
PIP=("$PY" -m pip install --quiet --disable-pip-version-check --no-warn-script-location --cache-dir vendor/pip-cache)
CFLAGS="-I$PORTAUDIO/include" LDFLAGS="-L$PORTAUDIO/lib" "${PIP[@]}" -r requirements-app.txt
"${PIP[@]}" --no-deps mlx-whisper==0.4.3
# pip picks the MLX wheel built for the build machine's macOS; its Metal library then crashes
# (SIGTRAP in metal::Device) on older systems. Ship the wheel matching LSMinimumSystemVersion.
MIN_MACOS=$(sed -n 's/.*<key>LSMinimumSystemVersion<\/key><string>\([0-9]*\).*/\1/p' Resources/Info.plist)
MLX_VERSION=$("$PY" -c 'import importlib.metadata as m; print(m.version("mlx"))')
rm -rf vendor/mlx-wheels
"$PY" -m pip download --quiet --disable-pip-version-check --no-deps --only-binary=:all: \
  --platform "macosx_${MIN_MACOS}_0_arm64" -d vendor/mlx-wheels "mlx==$MLX_VERSION" "mlx-metal==$MLX_VERSION"
"${PIP[@]}" --no-deps --force-reinstall vendor/mlx-wheels/*.whl
if "$PY" -m pip show torch >/dev/null 2>&1; then echo "torch was pulled in; check requirements-app.txt" >&2; exit 1; fi

# PyAudio links Homebrew's PortAudio: ship that library next to it.
PA_SO=("$SITE"/pyaudio/_portaudio*.so)
cp "$PORTAUDIO/lib/libportaudio.2.dylib" "$SITE/pyaudio/"
cp "$PORTAUDIO/LICENSE.txt" "$SITE/pyaudio/LICENSE-portaudio.txt"  # its license asks to ship the notice with copies
chmod u+w "$SITE/pyaudio/libportaudio.2.dylib"
install_name_tool -id @loader_path/libportaudio.2.dylib "$SITE/pyaudio/libportaudio.2.dylib" 2>/dev/null
(( ${#PA_SO} == 1 )) || { echo "PyAudio's _portaudio module not found in $SITE/pyaudio" >&2; exit 1; }
install_name_tool -change "$(otool -L "${PA_SO[1]}" | awk '/libportaudio/ {print $1; exit}')" @loader_path/libportaudio.2.dylib "${PA_SO[1]}" 2>/dev/null

# Trim what the backend never uses.
"$PY" -m pip uninstall --quiet -y pip
rm -rf "$RES"/python/lib/python3.12/{test,idlelib,tkinter,turtledemo,ensurepip} \
       "$RES"/python/lib/python3.12/lib-dynload/_tkinter*.so "$RES"/python/lib/{libtcl,libtk}* "$RES"/python/lib/{tcl,tk}[0-9]* \
       "$RES"/python/include "$RES"/python/share

# --- Backend sources -------------------------------------------------------------
# A release without TinyASR's library would silently drop the model from the list.
[[ ${DIST:-0} != 1 || -f $REPO/hush_backend/libtinyasr.dylib ]] || { echo "hush_backend/libtinyasr.dylib missing: run make tinyasr" >&2; exit 1; }
mkdir -p "$RES/backend"
cp "$REPO/dictate.py" "$RES/backend/"
rsync -a --exclude __pycache__ "$REPO/hush_backend" "$REPO/sounds" "$RES/backend/"
# Bytecode now: the signed bundle must not change at run time (PYTHONDONTWRITEBYTECODE is set by the app).
"$PY" -m compileall -q -j 0 "$RES/backend" "$RES/python/lib/python3.12" >/dev/null || true

# Nothing may still point into Homebrew or the build machine.
LEAKS=$(find "$RES/python" -type f \( -name '*.so' -o -name '*.dylib' \) -exec otool -L {} + 2>/dev/null | grep -E '^\s+/(opt/homebrew|usr/local)/' || true)
[[ -z $LEAKS ]] || { echo "libraries linking outside the bundle:\n$LEAKS" >&2; exit 1; }

# --- Signing -----------------------------------------------------------------------
# Every Mach-O inside is signed with the same identity: libraries first, then the Python
# executable (with its entitlements), then the app. No --deep: each item gets explicit options.
IDENTITY=${DEVELOPER_ID:-257F9FE7014D13B9418208E32FBF094065404B6D}
if [[ $IDENTITY != - ]] && ! security find-identity -v -p codesigning | grep -qF "$IDENTITY"; then
  echo "signing identity $IDENTITY not in the keychain: ad hoc signature" >&2
  IDENTITY=-
fi
SIGN=(codesign --force --options runtime --sign "$IDENTITY")
if [[ ${DIST:-0} == 1 ]]; then
  [[ $IDENTITY != - ]] || { echo "DIST=1 needs a Developer ID" >&2; exit 1; }
  SIGN+=(--timestamp)
else
  SIGN+=(--timestamp=none)
fi
# backend/ too: hush_backend may hold libtinyasr.dylib (scripts/tinyasr.sh).
"$PY" - "$RES/python" "$RES/backend" > dist/macho.txt <<'EOF'
import os, sys
MAGIC = {b"\xcf\xfa\xed\xfe", b"\xca\xfe\xba\xbe", b"\xfe\xed\xfa\xcf", b"\xbe\xba\xfe\xca"}
for top in sys.argv[1:]:
    for root, _, files in os.walk(top):
        for f in files:
            p = os.path.join(root, f)
            if os.path.islink(p):
                continue
            with open(p, "rb") as fh:
                if fh.read(4) in MAGIC:
                    print(p)
EOF
EXECUTABLES=("$RES"/python/bin/python3.12)
# A signing failure must stop the build here, not surface after a notarization upload.
grep -v -F -x -f <(printf '%s\n' "${EXECUTABLES[@]}") dist/macho.txt | tr '\n' '\0' \
  | xargs -0 -n 200 "${SIGN[@]}" 2>dist/sign.log || { grep -v ': replacing existing signature' dist/sign.log >&2; exit 1; }
# Ad hoc signatures carry no Team ID, so library validation would reject every library the
# interpreter loads: only then, add disable-library-validation. With a Developer ID all share the team.
PY_ENT=Resources/python.entitlements
if [[ $IDENTITY == - ]]; then
  PY_ENT=dist/python-adhoc.entitlements
  cp Resources/python.entitlements $PY_ENT
  /usr/libexec/PlistBuddy -c "Add :com.apple.security.cs.disable-library-validation bool true" $PY_ENT
fi
"${SIGN[@]}" --entitlements $PY_ENT "${EXECUTABLES[@]}"
"${SIGN[@]}" --entitlements Resources/Hush.entitlements "$APP"
codesign --verify --strict --deep "$APP"
# --deep does not reach Mach-O files under Resources (sealed as plain resources): check each one.
tr '\n' '\0' < dist/macho.txt | xargs -0 -n 200 codesign --verify --strict
rm -f dist/macho.txt dist/sign.log dist/python-adhoc.entitlements
touch "$APP"
echo "$APP ($(du -sh "$APP" | cut -f1), signed: ${IDENTITY/#-/ad hoc}${DIST:+, timestamped})"
