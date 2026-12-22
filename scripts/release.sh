#!/bin/zsh
# Builds a release and the feed that offers it to installed copies. Nothing is published: the last line it prints does.
#
#   scripts/release.sh notes.md
#
# The version comes from Config/PixelShot.xcconfig. AGENTS.md says which certificate and key this needs.
set -euo pipefail
cd "${0:A:h:h}"

fail() { print -u2 "$1"; exit 1 }

[[ $# == 1 && -s $1 ]] || fail "usage: scripts/release.sh notes.md"
notes=${1:A}
identity=${PIXELSHOT_IDENTITY:-PixelShot}
account=com.paulorsv01.PixelShot
repository=https://github.com/paulorsv01/PixelShot
derived=$PWD/.build/xcode
output=$PWD/.build/release
tools=$derived/SourcePackages/artifacts/sparkle/Sparkle/bin

setting() { sed -n "s/^$1 = *//p" Config/PixelShot.xcconfig }
version=$(setting MARKETING_VERSION)
public_key=$(setting 'SPARKLE_PUBLIC_KEY\[config=Release\]')
tag=v$version

[[ -n $public_key ]] || fail "Config/PixelShot.xcconfig has no SPARKLE_PUBLIC_KEY for releases."
[[ -z $(git status --porcelain) ]] || fail "Commit or stash your changes first: a release has to match a commit."
git fetch --quiet --tags origin
git merge-base --is-ancestor HEAD origin/main || fail "Push this commit to main first."
[[ -z $(git tag --list $tag) ]] || fail "$tag exists already. Raise MARKETING_VERSION in Config/PixelShot.xcconfig."

rm -rf $output && mkdir -p $output
# Sparkle compares the build numbers, so each release needs a higher one than the last.
xcodebuild build -quiet -project PixelShot.xcodeproj -scheme PixelShot -configuration Release \
    -destination 'generic/platform=macOS' -derivedDataPath $derived \
    CODE_SIGN_IDENTITY=- DEVELOPMENT_TEAM= CURRENT_PROJECT_VERSION=$(git rev-list --count HEAD)
built=$derived/Build/Products/Release/PixelShot.app
[[ $($tools/generate_keys --account $account -p) == $(plutil -extract SUPublicEDKey raw $built/Contents/Info.plist) ]] ||
    fail "The key in the keychain is not the one this build trusts, so nobody could update from it."
ditto $built $output/PixelShot.app

# Without a team, macOS would refuse to load a framework signed apart from the app. The rest of the hardened runtime
# stays on.
entitlements=$output/release.entitlements
cp Config/PixelShot.entitlements $entitlements
/usr/libexec/PlistBuddy -c "Add :com.apple.security.cs.disable-library-validation bool true" $entitlements
sign() { codesign --force --options runtime --sign $identity "$@" }
app=$output/PixelShot.app
sparkle=$app/Contents/Frameworks/Sparkle.framework/Versions/B
sign $sparkle/XPCServices/Installer.xpc
sign --preserve-metadata=entitlements $sparkle/XPCServices/Downloader.xpc
sign $sparkle/Autoupdate $sparkle/Updater.app
sign $app/Contents/Frameworks/Sparkle.framework
sign $app/Contents/Helpers/pixelshot
sign --entitlements $entitlements $app
codesign --verify --deep --strict $app

ditto -c -k --sequesterRsrc --keepParent $app $output/PixelShot.zip
rm -rf $app $entitlements
cp $notes $output/PixelShot.md
$tools/generate_appcast --account $account --embed-release-notes --maximum-deltas 0 --link $repository \
    --download-url-prefix $repository/releases/download/$tag/ $output

print "\n$output has PixelShot.zip and appcast.xml. To publish them:\n"
print "gh release create $tag $output/PixelShot.zip $output/appcast.xml --title 'PixelShot $version' --notes-file ${(q)notes} --target $(git rev-parse HEAD)"
