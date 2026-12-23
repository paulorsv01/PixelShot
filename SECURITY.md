# Security

Please report a vulnerability in private, with a
[security advisory](https://github.com/paulorsv01/PixelShot/security/advisories/new) and not an issue. Say what someone
could do with it, and the steps to see it happen. Made-up data is enough: don't send a capture with real private data.

Fixes go into the next release, and only the latest one gets them. PixelShot offers it from its menu.

## What counts

PixelShot promises these, so breaking any of them is a vulnerability:

- **What is redacted is gone.** Nothing under a bar or a mosaic can be read back from an exported picture or movie, from
  the stored original or from the text that the history searches.
- **What is cut from a recording is gone** from the file too.
- **A command gets no picture of the screen without Return**, except from the windows of apps that you allowed in the
  settings.
- **Nothing leaves the Mac.** The app runs in a sandbox without a network. The only request goes to GitHub, to look for a new
  version, and another process makes it: the one that downloads for Sparkle.
- **Updates only come from the maintainer.** An update that isn't signed with the project's key is refused.
- **A release is the public code.** GitHub builds it and vouches for the commit, and `scripts/verify.sh` shows that signing it
  changed nothing else.
- **Keys are only watched while recording**, when you asked to show them, and never in a password field.
- **The pointer is only followed while recording**, when it is part of the picture. Where it went stays next to the recording and is
  deleted with it.

## What it can't promise

PixelShot has no Apple Developer account, which leaves two gaps that are better known than found:

- **Apple doesn't know the maintainer and has not scanned the app.** Its certificate is self-signed, and it isn't notarized.
- **The app may load libraries signed by others** (`disable-library-validation`), since without an account macOS sees no
  relation between it and the copy of Sparkle inside of it. Whoever changes a file of the app still breaks its signature.

Any program that runs as you can read the history, like the rest of your files.

Suggestions of what to redact can miss something. That is a bug, and a normal issue with a made-up example is the
place for it.
