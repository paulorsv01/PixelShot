#!/bin/zsh
# Builds the app of a release into .build/release/PixelShot-unsigned.zip, without anything secret.
#
#   scripts/build.sh
#
# GitHub runs this and vouches for the commit it came from. scripts/release.sh signs what GitHub built, and
# scripts/verify.sh shows that nothing else changed in between.
set -euo pipefail
cd "${0:A:h:h}"

derived=$PWD/.build/xcode
output=$PWD/.build/release
rm -rf $output && mkdir -p $output

# Signed to run locally, which needs no certificate. Without the base entitlements, because one of them lets other apps look
# into this one. Sparkle compares the build numbers, so each release needs a higher one than the last.
xcodebuild build -quiet -project PixelShot.xcodeproj -scheme PixelShot -configuration Release \
    -destination 'generic/platform=macOS' -derivedDataPath $derived \
    CODE_SIGN_IDENTITY=- DEVELOPMENT_TEAM= CODE_SIGN_INJECT_BASE_ENTITLEMENTS=NO \
    CURRENT_PROJECT_VERSION=$(git rev-list --count HEAD)
ditto -c -k --sequesterRsrc --keepParent $derived/Build/Products/Release/PixelShot.app $output/PixelShot-unsigned.zip
print "$output/PixelShot-unsigned.zip"
