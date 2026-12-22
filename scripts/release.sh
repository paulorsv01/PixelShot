#!/bin/zsh
# Builds a release and the feed that offers it to installed copies. Nothing is published: the last line it prints does.
#
#   scripts/release.sh notes.md     the zip and the feed in .build/release
#   scripts/release.sh --install    the same app in /Applications, for daily use on this Mac, from any commit
#
# The version comes from Config/PixelShot.xcconfig, and what it signs with from 1Password. AGENTS.md explains both.
set -euo pipefail
cd "${0:A:h:h}"

fail() { print -u2 "$1"; exit 1 }

[[ $# == 1 && ( $1 == --install || -s $1 ) ]] || fail "usage: scripts/release.sh notes.md | --install"
item="op://${PIXELSHOT_VAULT:-Personal}/PixelShot releases"
repository=https://github.com/paulorsv01/PixelShot
derived=$PWD/.build/xcode
output=$PWD/.build/release
tools=$derived/SourcePackages/artifacts/sparkle/Sparkle/bin

setting() { sed -n "s/^$1 = *//p" Config/PixelShot.xcconfig }
version=$(setting MARKETING_VERSION)
public_key=$(setting 'SPARKLE_PUBLIC_KEY\[config=Release\]')
tag=v$version

[[ -n $public_key ]] || fail "Config/PixelShot.xcconfig has no SPARKLE_PUBLIC_KEY for releases."
if [[ $1 != --install ]]; then
    notes=${1:A}
    [[ -z $(git status --porcelain) ]] || fail "Commit or stash your changes first: a release has to match a commit."
    git fetch --quiet --tags origin
    git merge-base --is-ancestor HEAD origin/main || fail "Push this commit to main first."
    [[ -z $(git tag --list $tag) ]] || fail "$tag exists already. Raise MARKETING_VERSION in Config/PixelShot.xcconfig."
fi

# Asked for before the build, so that nobody has to come back to unlock 1Password.
command -v op > /dev/null || fail "Install the 1Password command line first: brew install 1password-cli"
[[ $(op read "$item/update public key") == $public_key ]] ||
    fail "SPARKLE_PUBLIC_KEY is not the public half of the key in 1Password, so nobody could update from this release."
update_key=$(op read "$item/update key")
certificate=$(op read "$item/certificate"; op read "$item/certificate key")

rm -rf $output && mkdir -p $output
# Sparkle compares the build numbers, so each release needs a higher one than the last.
xcodebuild build -quiet -project PixelShot.xcodeproj -scheme PixelShot -configuration Release \
    -destination 'generic/platform=macOS' -derivedDataPath $derived \
    CODE_SIGN_IDENTITY=- DEVELOPMENT_TEAM= CURRENT_PROJECT_VERSION=$(git rev-list --count HEAD)
app=$output/PixelShot.app
ditto $derived/Build/Products/Release/PixelShot.app $app
[[ $(plutil -extract SUPublicEDKey raw $app/Contents/Info.plist) == $public_key ]] ||
    fail "The app got a public key that differs from SPARKLE_PUBLIC_KEY. Does it have // in it?"

# codesign only takes a certificate from a keychain, so it gets one that lasts as long as this script.
keychain=$output/signing.keychain-db
password=$(uuidgen)
trap 'security delete-keychain $keychain' EXIT
security create-keychain -p $password $keychain
security set-keychain-settings $keychain
security import <(print -r -- $certificate) -k $keychain -f pemseq -t agg -T /usr/bin/codesign > /dev/null
security set-key-partition-list -S apple-tool:,apple: -s -k $password $keychain > /dev/null

# Without a team, macOS would refuse to load a framework signed apart from the app. The rest of the hardened runtime
# stays on.
entitlements=$output/release.entitlements
cp Config/PixelShot.entitlements $entitlements
/usr/libexec/PlistBuddy -c "Add :com.apple.security.cs.disable-library-validation bool true" $entitlements
sign() { codesign --force --options runtime --keychain $keychain --sign PixelShot "$@" }
sparkle=$app/Contents/Frameworks/Sparkle.framework/Versions/B
sign $sparkle/XPCServices/Installer.xpc
sign --preserve-metadata=entitlements $sparkle/XPCServices/Downloader.xpc
sign $sparkle/Autoupdate $sparkle/Updater.app
sign $app/Contents/Frameworks/Sparkle.framework
sign $app/Contents/Helpers/pixelshot
sign --entitlements $entitlements $app
codesign --verify --deep --strict $app

if [[ $1 == --install ]]; then
    installed=/Applications/PixelShot.app
    running() { pgrep -qf "^$installed/Contents/MacOS/PixelShot" }
    if running; then
        osascript -e "tell application \"$installed\" to quit"
        for _ in {1..50}; do running || break; sleep 0.2; done
        ! running || fail "PixelShot is still open. Quit it and try again."
    fi
    rm -rf $installed && mv $app $installed
    open -g $installed
    print "Installed PixelShot $version in /Applications."
    exit
fi

ditto -c -k --sequesterRsrc --keepParent $app $output/PixelShot.zip
rm -rf $app $entitlements
cp $notes $output/PixelShot.md
print -r -- $update_key | $tools/generate_appcast --ed-key-file - --embed-release-notes --maximum-deltas 0 \
    --link $repository --download-url-prefix $repository/releases/download/$tag/ $output

print "\n$output has PixelShot.zip and appcast.xml. To publish them:\n"
print "gh release create $tag $output/PixelShot.zip $output/appcast.xml --title 'PixelShot $version' --notes-file ${(q)notes} --target $(git rev-parse HEAD)"
