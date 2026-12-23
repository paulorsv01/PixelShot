# Contributing

Bug reports, ideas, translations and code are all welcome.

- **Something is broken:** [open a bug report](https://github.com/paulorsv01/PixelShot/issues/new?template=bug.yml).
- **Something is missing:** [describe the problem](https://github.com/paulorsv01/PixelShot/issues/new?template=idea.yml)
  before writing the code, so that nobody works on something that won't fit.
- **A vulnerability:** [report it in private](SECURITY.md).

Small fixes don't need an issue first.

## What fits

PixelShot is native, small and local. It won't get accounts, uploads, analytics or versions for other systems. A new
dependency needs a strong reason: today there are two, Sparkle for the updates and Swift Argument Parser for the command
line.

## Set up

You need Xcode 27 and macOS 26 or later. [Build](README.md#build) has the steps, and how to keep the screen recording
permission between builds.

What you build is another app, PixelShot Debug, with a purple icon and its own permission, history and settings. It runs
next to the one you use every day.

## Where things are

[AGENTS.md](AGENTS.md) is the guide to the code, for people as much as for coding agents. It says where each thing goes,
which rules the code depends on and why, and how the interface is put together. Read the part about what you are
changing.

## Before you open a pull request

```sh
swift test --package-path Packages/PixelKit
xcodebuild test -project PixelShot.xcodeproj -scheme PixelShot -destination 'platform=macOS'
```

- Start a bug fix with a test that fails without it.
- Look at a change to the interface in the running app, in light and dark, and add a picture of it to the pull request.
  Cover private data first.
- After changing a text, run `scripts/strings.sh`. It lists what has no translation. If you don't speak Portuguese, say so
  and leave that to the review.
- Keep to one subject. Two fixes are two pull requests.

Commits look like `fix(editor): keep the crop after undoing`: a type, the part of the app and what changes. Below comes a
short paragraph with the reason, and what you ran to check it. `git log` has plenty of examples.

Code written with an agent is fine. You answer for it like for the rest: read it, run it, and say what you didn't check.

## Translations

The texts are in [`App/Localizable.xcstrings`](App/Localizable.xcstrings), which Xcode opens as a table. English is written
in the code. To add a language, add it to that file and to `App/InfoPlist.xcstrings`, and name things of macOS as macOS
does in that language.

## License

What you contribute is published under the [MIT license](LICENSE) of the project. Everyone here follows the
[code of conduct](CODE_OF_CONDUCT.md).
