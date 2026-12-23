#!/bin/zsh
# Signs what GitHub built from this commit, and writes the feed that offers it to installed copies. Nothing is published:
# the last line it prints does.
#
#   scripts/release.sh notes.md     what to publish, in .build/release
#   scripts/release.sh --install    the same app in /Applications, for daily use on this Mac, from any commit and built here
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

never_started() { [[ $(gh run view $1 --json jobs --jq '[.jobs[].steps[]] | length') == 0 ]] }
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
    commit=$(git rev-parse HEAD)
    run=$(gh run list --workflow build.yml --commit $commit --limit 1 --json databaseId --jq '.[].databaseId')
    [[ -n $run ]] || fail "GitHub has no build of this commit. With it on main, run: gh workflow run build.yml"
fi

# Asked for before the build, so that nobody has to come back to unlock 1Password.
command -v op > /dev/null || fail "Install the 1Password command line first: brew install 1password-cli"
[[ $(op read "$item/update public key") == $public_key ]] ||
    fail "SPARKLE_PUBLIC_KEY is not the public half of the key in 1Password, so nobody could update from this release."
update_key=$(op read "$item/update key")
certificate=$(op read "$item/certificate"; op read "$item/certificate key")

if [[ $1 == --install ]]; then
    scripts/build.sh > /dev/null
else
    print "Waiting for the build on GitHub."
    # GitHub gives up on a build that got no machine in 15 minutes, and has no setting for that. It is asked again for 2 hours.
    until gh run watch $run --exit-status > /dev/null; do
        never_started $run && (( SECONDS < 7200 )) || fail "It failed. Look at it with: gh run view $run --log-failed"
        print "No machine was free. Asking for one again."
        gh run rerun $run
        sleep 10
    done
    rm -rf $output && mkdir -p $output
    gh run download $run --name PixelShot-unsigned --dir $output
    # For the tools of Sparkle.
    xcodebuild -resolvePackageDependencies -quiet -project PixelShot.xcodeproj -scheme PixelShot -derivedDataPath $derived
fi
app=$output/PixelShot.app
ditto -x -k $output/PixelShot-unsigned.zip $output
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
codesign --display --entitlements - --xml $app > $entitlements 2> /dev/null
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
[[ $(scripts/verify.sh $output) == *$commit ]] || fail "The build is of another commit."
# The feed offers every zip next to it.
feed=$output/feed
mkdir $feed && cp $output/PixelShot.zip $feed && cp $notes $feed/PixelShot.md
print -r -- $update_key | $tools/generate_appcast --ed-key-file - --embed-release-notes --maximum-deltas 0 \
    --link $repository --download-url-prefix $repository/releases/download/$tag/ $feed
mv $feed/appcast.xml $output && rm -rf $feed

files=($output/{PixelShot.zip,appcast.xml,PixelShot-unsigned.zip} $PWD/install.sh)
print "\nTo publish $tag, which can't be changed afterwards:\n"
print "gh release create $tag $files --title 'PixelShot $version' --notes-file ${(q)notes} --target $commit"
