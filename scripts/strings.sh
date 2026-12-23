#!/bin/zsh
# Brings the string catalogs up to date with the texts in the code, and fails when one of them has no translation.
set -euo pipefail
cd "${0:h:h}"

# The second one has what people say to Siri.
catalogs=(App/Localizable.xcstrings App/AppShortcuts.xcstrings)
data=${PIXELSHOT_DERIVED_DATA:-.build/strings}
log=$(mktemp)
trap 'rm -f "$log"' EXIT

xcodebuild build -project PixelShot.xcodeproj -scheme PixelShot -configuration Debug -destination 'platform=macOS' \
    -derivedDataPath "$data" SWIFT_EMIT_LOC_STRINGS=YES > "$log" 2>&1 || { tail -40 "$log" >&2; exit 1 }

# The engine has no catalog of its own: its errors are looked up in the app that shows them.
objects=("$data"/Build/Intermediates.noindex/PixelShot.build/Debug/PixelShot.build
    "$data"/Build/Intermediates.noindex/PixelKit.build/Debug)
found=(${(f)"$(find $objects -name '*.stringsdata')"})
(( $#found )) || { print -u2 "The build left no list of texts."; exit 1 }

for catalog in $catalogs; do
    xcrun xcstringstool sync "$catalog" --stringsdata ${(ps:\n:)"${(pj:\n--stringsdata\n:)found}"}
done

missing=$(jq -r '
    .strings | to_entries[]
    | select(.value.shouldTranslate != false)
    | if .value.extractionState == "stale" then "not used anymore: \(.key)"
      elif [.value.localizations["pt-BR"] | .. | objects | .state // empty] | . == [] or any(. != "translated") then "not translated: \(.key)"
      else empty end' $catalogs)
[[ -z $missing ]] || { print -u2 -- "$missing"; exit 1 }
print "Every text has a translation."
