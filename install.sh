#!/bin/bash
# Installs the latest release of PixelShot, or replaces the copy that is already there.
#
#   curl -fsSL https://github.com/paulorsv01/PixelShot/releases/latest/download/install.sh | bash
#
# 1. Downloads PixelShot.zip from the latest GitHub release to a temporary folder.
# 2. Stops unless the app in it is signed with the certificate of PixelShot.
# 3. Moves PixelShot.app to /Applications and opens it.
#
# It asks for no password and changes nothing else. For another folder, end the command with
# PIXELSHOT_FOLDER=~/Applications bash
set -euo pipefail

fail() {
    echo "$1" >&2
    exit 1
}

main() {
    local folder=${PIXELSHOT_FOLDER:-/Applications}
    local app=$folder/PixelShot.app
    local release=https://github.com/paulorsv01/PixelShot/releases/latest/download/PixelShot.zip
    # macOS only checks what a browser downloads, so this is what tells the real app from any other.
    local signature='identifier "com.pixelshot.app" and certificate leaf = H"9b9324b18ec96071996fc37f6e08d508f0c30beb"'

    [[ $(uname) == Darwin && $(sw_vers -productVersion | cut -d. -f1) -ge 26 ]] || fail "PixelShot needs macOS 26 or later."
    mkdir -p "$folder" 2> /dev/null || true
    [[ -w $folder ]] || fail "You can't add apps to $folder. End the command with PIXELSHOT_FOLDER=~/Applications bash instead."
    ! pgrep -qf "^$app/Contents/MacOS/PixelShot" || fail "PixelShot is open. Quit it and run this again."

    temporary=$(mktemp -d)
    trap 'rm -rf "$temporary"' EXIT
    echo "Downloading PixelShot from $release"
    curl -fL --progress-bar -o "$temporary/PixelShot.zip" "$release" || fail "The download failed. Nothing was changed."
    ditto -x -k "$temporary/PixelShot.zip" "$temporary" || fail "The download is damaged. Nothing was changed."
    codesign --verify --deep --strict -R="$signature" "$temporary/PixelShot.app" 2> /dev/null ||
        fail "The download is not signed by PixelShot, so it was thrown away. Nothing was changed."

    [[ ! -e $app ]] || mv "$app" "$temporary/previous.app"
    if ! mv "$temporary/PixelShot.app" "$app"; then
        [[ ! -e $temporary/previous.app ]] || mv "$temporary/previous.app" "$app"
        fail "PixelShot could not be moved to $folder."
    fi
    echo "PixelShot $(plutil -extract CFBundleShortVersionString raw "$app/Contents/Info.plist") is in $folder."
    open "$app"
}

# On the last line, so that a download of this script that was cut short does nothing.
main
