# PixelShot

A macOS app that freezes the screen to capture it and to measure what is on it, with a command line for scripts
and agents. Native, small and local: it looks like part of macOS 26, and nothing leaves the Mac.

To use the command line on images or on other apps, follow [skills/pixelshot/SKILL.md](skills/pixelshot/SKILL.md).

## Where code goes

- `Packages/PixelKit`: everything that runs without a screen. Pixels, edges, layers, rendering, storage, joining
  of scrolled frames, movies and GIFs, reading text and finding private data. Logic belongs here when a synthetic image
  can test it.
- `App`: the macOS app. `AppModel` connects the parts. Each folder is one surface: introduction, stage, thumbnail,
  editor, comparison, history, scroll, recording, movie, settings, and the steps for the Shortcuts app.
- `CLI`: `pixelshot`, embedded in the app at `Contents/Helpers`. It reads the history itself and asks the running
  app for anything that needs the screen or the editor.
- `site`: the page at pixelshot.macintosh.cafe. Vite and Tailwind, served by a Cloudflare Worker that only has files.

Files added to `App`, `AppTests` and `CLI` join their targets by themselves. Leave `project.pbxproj` alone.

## Checks

```sh
swift test --package-path Packages/PixelKit
xcodebuild test -project PixelShot.xcodeproj -scheme PixelShot -destination 'platform=macOS'
```

The app tests draw synthetic screens and replace `ScreenCapturing`, so they need no permission. A change to a
view also needs a look at the running app, in light and dark.

Screen recording permission belongs to a signature. Builds signed to run locally lose it every time, so set
`Config/Local.xcconfig` as the README describes before testing captures.

Debug builds are another app, `PixelShot Debug`, with a purple icon, the identifier `com.pixelshot.app.debug` and their
own permission, history and settings. They run next to the released one, which is what people use every day, the
maintainer included. The command line only talks to the app it is embedded in.

## Rules that the code depends on

- **Coordinates are image pixels from the top-left.** `PixelPoint` and `PixelRect` say so. Screen points, which
  start at the bottom, are converted only where windows are placed and events arrive.
- **The screen belongs to the user.** A command never gets a picture without Return on the frozen screen, except
  for the apps allowed in the settings, and there is no socket to ask on until they turn it on. Keep that decision in
  `AppModel.respond(to:)`. A script can also run a shortcut, so the steps in `App/Shortcuts` freeze the screen and never capture it.
- **The app lives in a sandbox without a network.** Whatever needs more doesn't belong in it. A folder opens only when people
  choose it, and a bookmark is what remembers that. Files for other apps go to `URL.untilNextLaunch`, because macOS keeps
  everybody out of the container, where only the socket of the command line is. `AppFolder.home` is the home of the user.
- **Redaction destroys.** Done burns the bars into the stored original, and the text read from it is read again. A
  redaction that only draws over the picture is a leak, and so is a word that the history still finds. The blocks
  of `Mosaic` are made up, and two colors are all it takes from the picture, because real pixelation can be undone.
  `Eraser` only looks at pixels outside of every redaction, since one next to another shows what that one hides.
  Pictures that people paste on a capture are burned with the first redaction, or their layer would still have what is covered.
  For a recording, `MovieSession.commit()` writes the original again with its `MovieCover`s in it.
- **Private data is a suggestion.** Nothing gets covered without a click, and the app never says that a picture is safe.
  Apple Intelligence runs on this Mac only: use `SystemLanguageModel` and never Private Cloud Compute.
- **What is said stays here too.** `SpeechReader` uses `SpeechAnalyzer`, which has no server to ask, and macOS itself downloads
  the languages. `SFSpeechRecognizer` can send the sound to Apple, so leave it alone.
- **Annotations have two formats.** `ShotDocument` is what is stored and can change. `Annotation` is what scripts and
  agents write, so it only grows, and it refuses what it doesn't know instead of leaving it out.
- **Words are drawn and typed with the same measures.** `TextBlock` draws them and `WritingArea` tells the editor where
  they go. Change both, or the text jumps when the typing ends.
- **A capture is never wrong in silence.** The stitcher refuses a frame it can't place and the user sees why.
- **A cut is really gone.** `FinishedMovie` encodes every movie with an edit again, because copied frames keep the seconds before the
  cut inside the file.
- **The way to the permission depends on macOS.** Since 27.3 a request shows nothing and the list takes no drops, only
  apps chosen with its + button. `ScreenAccessRoute` picks what people are told, so look at both when changing it.
- **Keys are only watched while recording.** `KeyMonitor` listens and never changes an event, skips password fields, and
  ends with the recording. `PointerRecorder` follows the pointer under the same condition, and only when the recording shows it.
- **A recorded window has no floating panels in it.** An area is recorded with the keys, the camera and the drawings on the screen. For a
  window, `MovieFile.addOverlays` writes them into the movie afterwards, so whatever happens to them on the screen also has
  to reach `KeyTrack`, `CameraTrack` and `DrawingTrack`.
- **Drawing on a recording takes two panels.** The sheet has what is drawn, is part of the video and never leaves the screen. The
  glass over it takes the pointer and the keyboard, and has to go away to give them back to the app. Whatever only helps who
  draws belongs on the glass.
- **Heavy work leaves the main actor.** Everything is `@MainActor` by default; reading pixels and joining frames
  are not.

## Interface

Start from the system component. Our own touch is limited to what makes PixelShot recognizable:

- The accent, yellow unless people choose another one, is scarce: a line one point thick, or a fill with `Color.ink` on top
  for the main action and small chips. Large surfaces stay neutral, and it is unreadable as text.
- It comes from `Color.accent` and `Accent.current`, since `accentColor` is the one of macOS. Tint controls and never a
  whole window, which would color the words of its buttons. `MainActionStyle` and `AccentToggleStyle` do that.
- Lines sit on whole pixels and never cover more than they have to. Over light content, measurements use a deeper
  shade; `ShotRenderer` picks it.
- Sizes and distances use `Font.readout`. They are what people came for.
- Spacing comes from `Space`, corners from `Radius`. An outer corner is the inner one plus the padding.
- What floats over other apps, such as the stage bar and the recording control, often lacks the keyboard, and system
  buttons look disabled there. Build it from `Glass.swift` and `PillButtonStyle`, and set `appearsActive`.
- In a floating bar each group is one capsule of glass, and the next thing to do has its own, tinted with the accent. Glass
  never goes inside glass.
- Every control in those bars is `pointerOnly()`. Swapping focusable controls on the screen hangs the app.

## Languages

The app speaks English and Brazilian Portuguese. English is written in the code and Portuguese in
`App/Localizable.xcstrings`, or in `App/AppShortcuts.xcstrings` for what people say to Siri. After changing a text, run
`scripts/strings.sh`: it brings the catalogs up to date and lists what has no translation. Name things of macOS as macOS does
in that language, down to the panes of System Settings. The command line and what it prints stay in English.

## Command line

A change to a command, its output or an exit code also changes its `--help` and, when an agent would act
differently, the skill. Data goes to stdout and messages to stderr. An error names the way out.

`pixelshot mcp` makes a tool of every command out of its help, so an option has to make sense to who only reads that. A command
that destroys something is left out in `ToolCommand`.

## Tests

The first time a program reads text, Vision prepares itself for about a minute, and each build of the tests is a new
program. Pass a `ReadText` to whatever reads in the app tests. Only `TextReaderTests`, in the engine, uses the real one.

Swift Testing, on what a user or a caller can observe. Name the regression a test would catch, and start a bug fix
with the test that fails.

## Releasing

Installed copies look for `appcast.xml` in the latest GitHub release and install the zip it names, through Sparkle.
What makes that work is in 1Password, in the item `PixelShot releases`, and losing any of it strands every installed
copy:

- **The update key** (`update key`, `update public key`) signs the feed and the zip. The public half is also
  `SPARKLE_PUBLIC_KEY[config=Release]` in `Config/PixelShot.xcconfig`. A key with `//` in it is cut there, because that
  starts a comment: make another one.
- **The certificate** (`certificate`, `certificate key`) is self-signed for code signing. macOS ties the screen
  recording permission to it, so another certificate makes everyone give the permission again. `install.sh` only
  accepts apps signed with it, so its hash there changes too.

Keep every secret of the project in 1Password and read it with `op` when it is needed. The keychain only exists on one
Mac. Secrets go through pipes and variables, and never into a file, an argument or the output.

To release, raise `MARKETING_VERSION`, commit, push, and run `scripts/release.sh notes.md`. It waits for GitHub to build
that commit, signs what came out, checks with `scripts/verify.sh` that nothing else changed, and writes the feed. Then it
prints the command that publishes. Run that one only when the maintainer asks for it.

- GitHub builds and vouches for the commit, but has none of the secrets above. With them there, whoever got into the account
  could send an update to everybody.
- `install.sh` is a file of the release, and that copy is the one people are told to run.
- A published release can't be changed. A mistake in one needs a new version.

Builds without the public key, such as every debug build, have no updater and don't show it.

## Images

Pictures in `docs/images` come from the running app over public content. Check every frame for names, accounts,
notifications and other windows before committing.

## Site

`pnpm dev` and `pnpm build` in `site`. `pnpm run deploy` publishes, so run it only when the maintainer asks. A login with more
than one account needs `CLOUDFLARE_ACCOUNT_ID`.

- The page loads nothing from other servers and counts nobody. `public/_headers` holds it to that, and the page says so.
- What looks like macOS has to pass for it. The windows are real ones, drawn by the system, and the bar is photographed from
  the app. Only the wallpaper is ours, and the menu bar, which has the measures and symbols of the real one.
- `src/measure.js` finds edges like `EdgeDetector`, on the pixels of the picture. Every number on the page comes from the
  app, the command or that file, so new pictures need new numbers, in both appearances.

## Commits

`type(scope): description`, then a short paragraph with the reason, bullets with what changed, and `Validation:`
with what ran and what was not verified. Each commit builds and passes its tests.
