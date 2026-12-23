#!/bin/zsh
# Shows that a release is what GitHub built from the public code, and that signing it changed nothing else.
#
#   scripts/verify.sh v0.4.0    a published release
#   scripts/verify.sh folder    the PixelShot.zip and PixelShot-unsigned.zip in it
#
# It downloads and compares, and never opens the app. It needs gh and the command line tools of Xcode.
set -euo pipefail

fail() { print -u2 "$1"; exit 1 }

[[ $# == 1 ]] || fail "usage: scripts/verify.sh v0.4.0 | folder"
repository=paulorsv01/PixelShot
work=$(mktemp -d)
trap 'rm -rf $work' EXIT

if [[ -d $1 ]]; then
    cp $1/PixelShot.zip $1/PixelShot-unsigned.zip $work
else
    gh release download $1 --repo $repository --dir $work --pattern PixelShot.zip --pattern PixelShot-unsigned.zip
fi
commit=$(gh attestation verify $work/PixelShot-unsigned.zip --repo $repository --deny-self-hosted-runners \
    --signer-workflow $repository/.github/workflows/build.yml \
    --format json --jq '.[0].verificationResult.signature.certificate.sourceRepositoryDigest') ||
    fail "GitHub does not vouch for PixelShot-unsigned.zip."

# What each file of an app holds, apart from signatures. Programs get the same empty one, because it is inside of them.
contents() {
    local file
    for file in $1/**/*(DN@); do print -r -- "${file#$1/} -> $(readlink $file)"; done
    for file in $1/**/*(DN.); do
        [[ $file != */_CodeSignature/* ]] || continue
        cp $file $work/file
        if [[ $(file -b $file) == Mach-O* ]]; then
            codesign --remove-signature $work/file
            codesign --force --sign - --identifier file $work/file 2> /dev/null
        fi
        print -r -- "${file#$1/} $(shasum -a 256 < $work/file)"
        rm -f $work/file
    done
}

for name in PixelShot PixelShot-unsigned; do ditto -x -k $work/$name.zip $work/$name; done
contents $work/PixelShot > $work/signed.txt
contents $work/PixelShot-unsigned > $work/unsigned.txt
diff $work/unsigned.txt $work/signed.txt >&2 || fail "The release is not what GitHub built. The lines above differ."

print "PixelShot.zip is what GitHub built from https://github.com/$repository/tree/$commit"
