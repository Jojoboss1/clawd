#!/bin/zsh
# Build, run or test Clawd.
#   ./build.sh          build build/Clawd.app (Release)
#   ./build.sh run      build, quit any running copy, open the new one
#   ./build.sh test     run the package unit tests
#   CONFIG=Debug ./build.sh run
set -euo pipefail
cd "${0:A:h}"

cmd=${1:-build}
CONFIG=${CONFIG:-Release}

if [[ $cmd == test ]]; then
  failed=0
  for pkg in Packages/*(/); do
    echo "▸ Testing ${pkg:t}"
    out=$(swift test --package-path "$pkg" 2>&1) || failed=1
    print -r -- "$out" | grep -E '✔ Suite|✘|error:|passed after|failed after|Test run' || true
  done
  exit $failed
fi

command -v xcodegen >/dev/null || { echo "xcodegen is required: brew install xcodegen"; exit 1; }
xcodegen generate --quiet

# A self-signed "Clawd Local Signing" certificate (see README) keeps Keychain "Always Allow" working across rebuilds.
SIGN_ID="-"
if security find-identity -v -p codesigning 2>/dev/null | grep -q '"Clawd Local Signing"'; then
  SIGN_ID="Clawd Local Signing"
fi

echo "▸ Building Clawd ($CONFIG, signing: $SIGN_ID)"
mkdir -p build
set +e
xcodebuild -project Clawd.xcodeproj -scheme Clawd -configuration "$CONFIG" \
  -derivedDataPath build/DerivedData -destination 'platform=macOS' \
  CODE_SIGN_IDENTITY="$SIGN_ID" build > build/xcodebuild.log 2>&1
rc=$?
set -e
if [[ $rc -ne 0 ]]; then
  grep -E 'error:|warning: .*(Sendable|isolat)' build/xcodebuild.log | sort -u | head -60
  echo "✘ Build failed (full log: build/xcodebuild.log)"
  exit $rc
fi

rm -rf build/Clawd.app
ditto "build/DerivedData/Build/Products/$CONFIG/Clawd.app" build/Clawd.app
echo "✔ build/Clawd.app"

if [[ $cmd == run ]]; then
  pkill -x Clawd 2>/dev/null && sleep 0.5 || true
  open build/Clawd.app
fi
