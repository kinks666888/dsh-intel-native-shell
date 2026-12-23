#!/bin/bash
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT"

# Usage:
#   ./scripts/fetch-node.sh
#   DSH_RUNTIME_ROOT=/path/to/deployed/dsh ./scripts/package-app.sh
#
# DSH_RUNTIME_ROOT must point to an upstream-generated production runtime for
# @deepseek-ai/dsh (contains lib/bin.js or node_modules/@deepseek-ai/dsh/lib/bin.js).
# DSH_NODE optionally overrides the project-local Node v24.22.3 downloaded by
# scripts/fetch-node.sh. The runtime and Node are intentionally not committed.
if [[ -z "${DSH_RUNTIME_ROOT:-}" ]]; then
  echo "DSH_RUNTIME_ROOT is required; point it to an upstream-generated @deepseek-ai/dsh runtime." >&2
  exit 2
fi
if [[ -z "${DSH_NODE:-}" && -x "$ROOT/.build/node-24.22.3/node" ]]; then
  DSH_NODE="$ROOT/.build/node-24.22.3/node"
fi
if [[ -z "${DSH_NODE:-}" || ! -x "$DSH_NODE" ]]; then
  echo "Node.js executable not found. Run ./scripts/fetch-node.sh or set DSH_NODE=/path/to/node (x86_64 >=24.22.3)." >&2
  exit 1
fi
if [[ -f "$DSH_RUNTIME_ROOT/lib/bin.js" ]]; then
  DSH_ENTRY="$DSH_RUNTIME_ROOT/lib/bin.js"
elif [[ -f "$DSH_RUNTIME_ROOT/node_modules/@deepseek-ai/dsh/lib/bin.js" ]]; then
  DSH_ENTRY="$DSH_RUNTIME_ROOT/node_modules/@deepseek-ai/dsh/lib/bin.js"
else
  DSH_ENTRY=""
fi

if [[ -z "$DSH_NODE" || ! -x "$DSH_NODE" ]]; then
  echo "Node.js executable not found; set DSH_NODE=/path/to/node" >&2
  exit 1
fi
if [[ -z "$DSH_ENTRY" || ! -f "$DSH_ENTRY" ]]; then
  echo "dsh runtime not found under: $DSH_RUNTIME_ROOT" >&2
  exit 1
fi

SWIFTPM_FLAGS=""
if [[ "${DSH_SWIFTPM_NO_SANDBOX:-0}" == "1" ]]; then
  SWIFTPM_FLAGS="--disable-sandbox"
fi
# shellcheck disable=SC2086
swift build -c release --arch x86_64 $SWIFTPM_FLAGS

APP="$ROOT/.build/release-app/DeepSeek Harness.app"
python3 - "$APP" <<'PY'
from pathlib import Path
import shutil
import sys
app = Path(sys.argv[1])
if app.exists():
    shutil.rmtree(app)
(app / "Contents" / "MacOS").mkdir(parents=True)
(app / "Contents" / "Resources" / "Runtime" / "dsh").mkdir(parents=True)
PY

cp "$ROOT/.build/x86_64-apple-macosx/release/HarnessIntelShell" "$APP/Contents/MacOS/HarnessIntelShell"
cp "$ROOT/Resources/AppIcon.icns" "$APP/Contents/Resources/AppIcon.icns"
mkdir -p "$APP/Contents/Resources/Legal/LICENSES"
cp "$ROOT/LICENSE" "$ROOT/NOTICE" "$ROOT/THIRD_PARTY_NOTICES.md" "$APP/Contents/Resources/Legal/"
cp -R "$ROOT/LICENSES/." "$APP/Contents/Resources/Legal/LICENSES/"

# Ship an Intel-only Node binary. A universal Node binary is unnecessarily large for this app.
NODE_ARCHS="$(lipo -archs "$DSH_NODE" 2>/dev/null || true)"
if [[ " $NODE_ARCHS " == *" x86_64 "* ]]; then
  if [[ " $NODE_ARCHS " == *" arm64 "* ]]; then
    lipo -thin x86_64 "$DSH_NODE" -output "$APP/Contents/Resources/Runtime/node"
  else
    cp "$DSH_NODE" "$APP/Contents/Resources/Runtime/node"
  fi
else
  echo "Node.js at $DSH_NODE does not contain an x86_64 slice (found: ${NODE_ARCHS:-unknown})" >&2
  exit 1
fi
chmod 755 "$APP/Contents/Resources/Runtime/node"

# The dsh package tree is the supported CLI runtime: JS bundles, production dependencies,
# platform-native Node addons, and the web assets exposed by dsh web.
rsync -a --delete "$DSH_RUNTIME_ROOT/" "$APP/Contents/Resources/Runtime/dsh/"

cat > "$APP/Contents/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>CFBundleDevelopmentRegion</key><string>zh_CN</string>
  <key>CFBundleExecutable</key><string>HarnessIntelShell</string>
  <key>CFBundleIdentifier</key><string>com.deepseek.harness.intel-shell</string>
  <key>CFBundleName</key><string>DeepSeek Harness</string>
  <key>CFBundleDisplayName</key><string>DeepSeek Harness</string>
  <key>CFBundleIconFile</key><string>AppIcon</string>
  <key>LSApplicationCategoryType</key><string>public.app-category.developer-tools</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleShortVersionString</key><string>0.3.0</string>
  <key>CFBundleVersion</key><string>3</string>
  <key>LSMinimumSystemVersion</key><string>13.0</string>
  <key>LSArchitecturePriority</key><array><string>x86_64</string></array>
  <key>NSHighResolutionCapable</key><true/>
  <key>NSPrincipalClass</key><string>NSApplication</string>
  <key>CFBundleURLTypes</key>
  <array>
    <dict>
      <key>CFBundleURLName</key><string>DeepSeek Harness deep links</string>
      <key>CFBundleURLSchemes</key>
      <array><string>dsh</string><string>deepseek-harness</string></array>
    </dict>
  </array>
</dict>
</plist>
PLIST
if [[ -n "${DSH_RUNTIME_UPDATE_URL:-}" ]]; then
  /usr/bin/plutil -insert DSHRuntimeUpdateURL -string "$DSH_RUNTIME_UPDATE_URL" "$APP/Contents/Info.plist"
fi

UNINSTALL="$APP/Contents/Resources/uninstall.command"
cat > "$UNINSTALL" <<'EOF'
#!/bin/sh
set -eu
APP_DIR="$(cd "$(dirname "$0")/../.." && pwd)"
DATA_DIR="${DSH_HOME:-$HOME/.dsh}"

echo "About to remove the DeepSeek Harness app bundle:"
echo "  $APP_DIR"
echo "User data, sessions, and configuration under:"
echo "  $DATA_DIR"
echo "will NOT be removed unless you explicitly confirm separately below."
printf "Type YES to remove the app bundle: "
read -r answer || answer=""
if [ "$answer" != "YES" ]; then
  echo "Cancelled. Nothing was removed."
  exit 0
fi
case "$APP_DIR" in
  *.app) ;;
  *)
    echo "Refusing to remove unexpected path: $APP_DIR" >&2
    exit 1
    ;;
esac
rm -rf "$APP_DIR"
echo "Removed app bundle: $APP_DIR"

if [ -e "$DATA_DIR" ]; then
  printf "Also delete user data at %s? Type DELETE to confirm (anything else keeps it): " "$DATA_DIR"
  read -r delete_answer || delete_answer=""
  if [ "$delete_answer" = "DELETE" ]; then
    rm -rf "$DATA_DIR"
    echo "Removed user data: $DATA_DIR"
  else
    echo "Kept user data: $DATA_DIR"
  fi
else
  echo "No user data directory found at: $DATA_DIR"
fi
EOF
chmod 755 "$UNINSTALL"

# Ad-hoc sign the app and bundled native code so macOS can launch the x86_64 package.
# Only inspect likely binaries instead of running `file` over every JS file in the 40k+ runtime.
/usr/bin/codesign --force --sign - "$APP/Contents/Resources/Runtime/node" >/dev/null
SIGNED_COUNT=$(find "$APP/Contents/Resources/Runtime/dsh" -type f \
  \( -name '*.node' -o -name '*.dylib' -o -name '*.so' -o -perm -111 \) -print0 | /usr/bin/python3 -c '
import os, subprocess, sys
magics = {b"\xcf\xfa\xed\xfe", b"\xfe\xed\xfa\xcf", b"\xce\xfa\xed\xfe", b"\xfe\xed\xfa\xce", b"\xca\xfe\xba\xbe", b"\xbe\xba\xfe\xca"}
paths = [p for p in sys.stdin.buffer.read().split(b"\0") if p]
signed = 0
for raw in paths:
    path = raw.decode()
    if os.path.islink(path):
        continue
    try:
        with open(path, "rb") as handle:
            if handle.read(4) not in magics:
                continue
    except OSError:
        continue
    result = subprocess.run(["/usr/bin/codesign", "--force", "--sign", "-", path], stdout=subprocess.DEVNULL, stderr=subprocess.PIPE)
    if result.returncode != 0:
        sys.stderr.write(result.stderr.decode("utf-8", "replace"))
        sys.exit(1)
    signed += 1
print(signed)
')
printf 'Signed %s runtime Mach-O files\n' "$SIGNED_COUNT"
/usr/bin/codesign --force --deep --sign - "$APP" >/dev/null
/usr/bin/codesign --verify --deep --strict --verbose=2 "$APP"
/usr/bin/plutil -lint "$APP/Contents/Info.plist"
/usr/bin/file "$APP/Contents/MacOS/HarnessIntelShell" "$APP/Contents/Resources/Runtime/node"

DMG="$ROOT/.build/release-app/DeepSeek Harness Intel.dmg"
if [[ "${DSH_SKIP_DMG:-0}" != "1" ]] && command -v hdiutil >/dev/null 2>&1; then
  rm -f "$DMG"
  /usr/bin/hdiutil create -volname "DeepSeek Harness" -srcfolder "$APP" -ov -format UDZO "$DMG" >/dev/null
fi
printf 'Created %s\n' "$APP"
printf 'Bundle size: '
du -sh "$APP" | awk '{print $1}'
if [[ -f "$DMG" ]]; then
  printf 'DMG: %s\n' "$DMG"
  printf 'DMG size: '
  du -sh "$DMG" | awk '{print $1}'
fi
