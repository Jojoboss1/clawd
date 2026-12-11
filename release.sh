#!/bin/zsh
# Publish a release of Clawd: a universal (Apple silicon + Intel) Clawd.app in a zip on GitHub Releases,
# and the Homebrew cask in github.com/Jojoboss1/homebrew-tap updated to point at it.
#   ./release.sh 1.2.0 [notes.md]        build, check, publish v1.2.0 (notes.md: what changed, optional)
#   DRY_RUN=1 ./release.sh 1.2.0         build and check only, publish nothing
# Needs: xcodegen, gh (logged in), a clean main that is pushed.
set -euo pipefail
cd "${0:A:h}"

version=${1:?usage: ./release.sh <version> [notes.md]}
notes=${2:-}
[[ $version =~ '^[0-9]+\.[0-9]+\.[0-9]+$' ]] || { echo "The version must look like 1.2.0"; exit 1; }
repo=Jojoboss1/clawd
tap=Jojoboss1/homebrew-tap
tag=v$version
out=build/release
zip=$out/Clawd-$version.zip
dry=${DRY_RUN:-}

if [[ -z $dry ]]; then
  [[ -z $(git status --porcelain) ]] || { echo "Commit your changes first."; exit 1; }
  git fetch -q origin main
  [[ $(git rev-parse HEAD) == $(git rev-parse origin/main) ]] || { echo "Check out main and push it first."; exit 1; }
  if gh release view $tag --repo $repo >/dev/null 2>&1; then echo "$tag already exists."; exit 1; fi
fi

# The build number counts commits, so every release is higher than the last.
build=$(git rev-list --count HEAD)

xcodegen generate --quiet
rm -rf $out build/ReleaseData
mkdir -p $out
echo "▸ Building Clawd $version (build $build) for Apple silicon and Intel"
if ! xcodebuild -project Clawd.xcodeproj -scheme Clawd -configuration Release \
    -derivedDataPath build/ReleaseData -destination 'generic/platform=macOS' \
    ARCHS="arm64 x86_64" ONLY_ACTIVE_ARCH=NO CODE_SIGN_IDENTITY=- \
    MARKETING_VERSION=$version CURRENT_PROJECT_VERSION=$build \
    build > $out/xcodebuild.log 2>&1; then
  grep -E 'error:' $out/xcodebuild.log | sort -u | head -40
  echo "✘ Build failed (full log: $out/xcodebuild.log)"
  exit 1
fi
ditto -c -k --sequesterRsrc --keepParent build/ReleaseData/Build/Products/Release/Clawd.app $zip
sha=$(shasum -a 256 $zip | cut -d' ' -f1)

# Check the zip the way a downloader gets it: unpack it fresh and look inside.
echo "▸ Checking $zip"
check=$(mktemp -d)
trap 'rm -rf $check' EXIT
ditto -x -k $zip $check
app=$check/Clawd.app
codesign --verify --deep --strict $app
archs=$(lipo -archs $app/Contents/MacOS/Clawd)
[[ $archs == *arm64* && $archs == *x86_64* ]] || { echo "✘ Expected arm64 and x86_64, got: $archs"; exit 1; }
shown=$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' $app/Contents/Info.plist)
[[ $shown == $version ]] || { echo "✘ The app says version $shown"; exit 1; }
$app/Contents/MacOS/Clawd --icon-art $check/launch-check.png > /dev/null   # it starts and draws
[[ -s $check/launch-check.png ]] || { echo "✘ The app didn't start"; exit 1; }
echo "✔ Clawd $version: $archs, $(du -h $zip | cut -f1), sha256 $sha"

if [[ -n $dry ]]; then
  echo "Dry run: nothing published. The zip is $zip"
  exit 0
fi

# Release notes: what changed (if given), then how to install.
body=$out/notes.md
{
  [[ -n $notes ]] && { cat $notes; echo; }
  cat <<EOF
## Install

**Homebrew**

\`\`\`bash
brew install --cask jojoboss1/tap/clawd
\`\`\`

**Or download** \`Clawd-$version.zip\` below, unzip it and drag **Clawd** into Applications.

Needs macOS 26 or later, on Apple silicon or Intel.

**First launch:** Clawd isn't notarized by Apple yet, so macOS says it can't check it. Click **Done**, open **System Settings → Privacy & Security**, scroll down and click **Open Anyway** next to the message about Clawd. You only do this once per version.
EOF
} > $body

echo "▸ Publishing $tag on GitHub"
gh release create $tag $zip --repo $repo --target main --title "Clawd $version" --notes-file $body

echo "▸ Updating the Homebrew cask"
cask=$(sed -e "s/@VERSION@/$version/" -e "s/@SHA256@/$sha/" Packaging/clawd.rb | sed -e '1,2d')
current=$(gh api repos/$tap/contents/Casks/clawd.rb --jq .sha 2>/dev/null || true)
gh api -X PUT repos/$tap/contents/Casks/clawd.rb --silent \
  -f message="clawd $version" -f content="$(print -r -- $cask | base64)" \
  -f 'committer[name]=Jozef' -f 'committer[email]=195766578+Jojoboss1@users.noreply.github.com' \
  ${current:+-f sha=$current}
echo "✔ https://github.com/$repo/releases/tag/$tag"
echo "  brew install --cask jojoboss1/tap/clawd"
