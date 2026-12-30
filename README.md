# PixelShot

[![Release](https://img.shields.io/github/v/release/paulorsv01/PixelShot?label=release&color=ffc61a)](https://github.com/paulorsv01/PixelShot/releases/latest)
[![CI](https://github.com/paulorsv01/PixelShot/actions/workflows/ci.yml/badge.svg?branch=main)](https://github.com/paulorsv01/PixelShot/actions/workflows/ci.yml)
![macOS 26 or later](https://img.shields.io/badge/macOS-26%2B-black?logo=apple)
[![MIT license](https://img.shields.io/github/license/paulorsv01/PixelShot?color=black)](LICENSE)

Screenshots, screen recordings and pixel measurements for macOS, in one app that never leaves your Mac.

One shortcut freezes every display, with open menus and tooltips still in place. From there you drag over an
area, pick a window, or measure the distance between two things on screen. Whatever you measure can go along
with the capture as an editable layer.

There is no account, no upload and no analytics. The only request it makes is to GitHub, once a day, to know whether
there is a new version. You can turn that off.

## What it does

**Capture** an area, a window on its own, a whole display or a page that scrolls. An area can be held to 16:9, 1:1 or 9:16,
or have an exact size. Scroll at your own pace, down a page or up a chat, and PixelShot joins what appears. A part it can't
place is refused and it tells you, so the picture never skips or repeats content. Desktop icons, widgets and notifications can stay out of it,
while your desktop stays as it is.

**Record** an area, a window or a whole display, with the sound of the Mac, a microphone and the pointer if you
want them. Clicks can be highlighted and keys shown, only the shortcuts or everything you type. Your camera can float over
it, and you see yourself before the recording starts: drag it to another corner, or double-click to fill the recording with it. Draw and measure on the screen while it records, and what you
measured before stays where it is. Afterwards, trim the ends, cut out what went
wrong in the middle, and let the slow parts play faster. Zoom in on every click with one button, and let the picture
follow the pointer. Crop it, to 9:16 for a phone if you like, and put it on your wallpaper. It goes out as MP4, as
large as it is or smaller, or as a GIF.

**Caption** a recording with what is said in it, written down on your Mac in more than forty languages and accents. Correct the words, and
have them drawn on the movie or saved as a file of subtitles. Once it knows where the words are, it can also cut the pauses
between them.

**Copy the text** of anything on the screen, even where it can't be selected. Click a paragraph, drag around some words, or
click a QR code or barcode to copy what it says.

**Measure** gaps and objects to the pixel. Point at a gap to see its size and click to keep it, or drag roughly
around an object and the measurement snaps to its edges. Gradients, soft shadows and noise don't stop it, and you choose whether
only strong edges do or even the faintest ones. The colour under the pointer is there too, and whatever you
measure says whether its text has enough contrast. The lines are yellow until you choose another of the eight accents in the
settings.

**Annotate** with arrows, shapes, text, counters, highlights and spotlights, in clean lines or as if drawn by hand.
Shapes and arrows carry notes, and an arrow follows what it points at. Pull it by its middle to take it around something.
A loupe shows a detail larger, there or somewhere else on the picture. Paste or drop other pictures on a capture, with or
without their background. Coding agents can annotate too: ask one what is wrong with a screen, and it shows you on the screen
itself.

**Frame** the result with your own wallpaper, a blurred version of it, a matching colour or one of eight gradients. Set how much
room there is around it, how round its corners are and how deep its shadow is.

**Redact** with solid bars or a pixelated look, or erase something as if it had never been there. The blocks are made up and
erasing only looks at what is around, so nothing can be read back, and what is covered is removed from the stored original too. PixelShot suggests what to cover: e-mails, phone numbers, keys and cards
by their shape, and with Apple Intelligence also amounts, messages and names. Both work on your Mac. In a recording, a
redaction lasts for as long as you want it to, and what is under it is gone from the original as well.

**Save** as PNG, JPEG, HEIC or AVIF, at full size or at the size it had on the screen, and with names made of the app, the
window, the date or the time.

**Pin** a capture or a recording above other windows. Fade it, nudge it with the arrows and let clicks through, and a mock-up
lies exactly over the page that should look like it.

**Compare** two captures under a slider or next to each other, with everything that changed marked.

**Open** any picture or movie, from the menu, the clipboard or Open With in the Finder, and use everything above on it.

**Find** past captures by app, by name or by what is written on them, in a history that cleans up after itself.

## Install

PixelShot needs macOS 26 or later, and speaks English and Brazilian Portuguese.

```sh
curl -fsSL https://github.com/paulorsv01/PixelShot/releases/latest/download/install.sh | bash
```

**Scary?** You can [read what it runs](install.sh) first. It downloads the latest release, throws it away unless it is
signed by PixelShot, moves the app to Applications and opens it. It never asks for your password.

You can also ask your agent about it:

```text
Read https://github.com/paulorsv01/PixelShot/releases/latest/download/install.sh without running it.
Tell me what it would do to my Mac: what it downloads and from where, what it checks before installing, which files it
writes, replaces or deletes, and whether it needs administrator access. Point out anything suspicious, then tell me
whether you would run it.
```

**By hand:** download `PixelShot.zip` from the [latest release](https://github.com/paulorsv01/PixelShot/releases/latest),
open it and move PixelShot to Applications. PixelShot is not notarized by Apple, so macOS refuses to open a copy that came
from a browser. Allow it once in **System Settings › Privacy & Security** with **Open Anyway**.

Either way, new versions install themselves from then on, after you agree.

**Is it really this code?** GitHub builds each release from this repository and vouches for the commit. The maintainer only
adds the signature. From a clone of the repository, this downloads a release, compares it with that build file by file, and
never opens it:

```sh
scripts/verify.sh v0.4.0
```

## What it can reach

An app that sees the screen deserves questions. macOS keeps PixelShot in a sandbox, and these are its limits:

| | |
|---|---|
| Network | None. Looking for a new version is up to a process of its own, [Sparkle](https://sparkle-project.org), which asks GitHub once a day |
| Files | The history, your Pictures folder, and what you open or choose |
| Screen and sound of the Mac | After you allow it in System Settings, and only when you capture or record |
| Microphone and camera | Only for recordings where you turn them on. macOS asks at that moment, and the camera shows you from when you choose what to record |
| Other programs | Not listened to, unless you turn on the [command line](#command-line). Even then a capture waits for your Return, except of apps you choose |
| Keys | Only [while a recording shows them](App/Recording/KeyMonitor.swift), and never in password fields |
| Pointer | Only [while a recording shows it](App/Recording/PointerRecorder.swift), so that a zoom can follow it. It is kept with the recording |

You don't have to believe this page. macOS says what it allows, and there is no `network` in the list:

```sh
codesign --display --entitlements - /Applications/PixelShot.app
```

[SECURITY.md](SECURITY.md) has what counts as a vulnerability, and what a signature without Apple can't give you.

## Build

Building needs Xcode 27 or later.

```sh
git clone git@github.com:paulorsv01/PixelShot.git
cd PixelShot
open PixelShot.xcodeproj
```

Run the `PixelShot` scheme. The introduction shows how to allow PixelShot Debug in **System Settings › Privacy &
Security › Screen & System Audio Recording**.

The project signs to run locally, and macOS forgets that permission after each build signed this way. To keep
it, create `Config/Local.xcconfig` with your own signing settings. Git ignores that file.

```
CODE_SIGN_STYLE = Automatic
CODE_SIGN_IDENTITY = Apple Development
DEVELOPMENT_TEAM = YOURTEAMID
```

## Shortcuts

No shortcut is taken before you choose. The introduction offers the ones macOS uses, below, or the same numbers with ⌃⇧,
which leave the ones of macOS alone.

| Anywhere | |
|---|---|
| ⌘⇧2 | Freeze the screen and measure. While recording, draw and measure on what is being recorded, and again to go back to the app |
| ⌘⇧3 | Capture the display under the pointer |
| ⌘⇧4 | Freeze the screen and capture |
| ⌘⇧5 | Choose what to record. Again, or ⌘⌃Esc, stops the recording |
| ⌥ | While recording, keeps the bar under the pointer. Without it, the bar steps aside so that you can click what is behind it |
| ⌘⇧6 | Open the history |

macOS keeps answering to ⌘⇧3, ⌘⇧4 and ⌘⇧5 until you turn them off in **System Settings › Keyboard › Keyboard Shortcuts ›
Screenshots**. Each one can be changed in the PixelShot settings.

| On the frozen screen | |
|---|---|
| Drag | Capture an area |
| Space | Switch to windows, then click one |
| Return | Capture the display, or record what is chosen |
| V | Switch between photo and video |
| M, S, T | Measure, capture a page that scrolls, copy text |
| R | Repeat the last area |
| H, V | While measuring: drop a horizontal or vertical guide |
| Shift, Space, arrows | While dragging: keep it square, move it, adjust it by one pixel |
| ⌃ | While releasing: copy only, without keeping it in the history |
| ⇧ | While measuring: click to keep the longer side of a gap |
| ⌥ | While measuring: use the area exactly as drawn |
| C | While measuring: copy the colour under the pointer |
| `[` `]` | While measuring: stop only at strong edges, or at faint ones too |
| U | Unit of what is measured (pixels, points or dp) |
| ⌘V | Lay a copied picture over the screen, to compare it with a design |

| While drawing on a recording | |
|---|---|
| M, D, A, R, N, T | Measure, pencil, arrow, rectangle, counter, text |
| ⇧ | Keep a shape square and an arrow straight, or the longer side of a gap |
| `[` `]`, U | Which edges stop a measurement, unit of what is measured |
| ⌘Z, Delete, ⌘Delete | Undo, remove the last one, clear everything |
| Esc | Back to the app. What was drawn stays |

| On a capture in the corner | |
|---|---|
| Drag it to the side of the screen, or swipe with two fingers | Dismiss it. It stays in the history |
| Drag it any other way | Take the file to another app |
| Double-click | Open it in the editor |

And in the editor:

| Key | What it does |
|---|---|
| Double-click | Write anywhere, or change a text or a note |
| Return | Write the note of the selected shape or arrow |
| Esc, ⌘Return | Finish writing |
| ⇧ | Select more, or keep a shape square and an arrow straight |
| ⌘ | While drawing an arrow: leave it loose instead of tying it to what is under it |
| ⌘V, or drop a file | Put a picture on the capture |
| ⌘D, ⌘A | Duplicate, select everything |
| ⌘], ⌘[ | Bring to the front, send to the back |
| Return | While redacting: cover everything checked in the suggestions |

And in the history, T copies the text of a capture, A copies a message that lets a coding agent find it, and B compares it
with the one before. ⌘-click several to join them in one picture, side by side or in a column, in the order you clicked.

Spotlight, Siri and the Shortcuts app also start a capture, a recording or a measurement. They freeze the screen like the keys
do, and what gets captured is still up to you. For a picture you already have, there are two more steps: **Cover Private Data**
and **Add Backdrop**.

## Command line

`pixelshot` comes inside the app. In **Settings › Command Line** you let commands use it and copy the one that puts it in
your path. Until then the app listens to no other program.

```sh
pixelshot capture window --app com.apple.Safari --output shot.png
pixelshot image measure --input shot.png --around 20,40,300,120 --json
pixelshot image compare --input before.png --with after.png --output diff.png
pixelshot image text --input shot.png --find "Save changes"
pixelshot image color --input shot.png --around 20,40,300,24
pixelshot image private --input shot.png
pixelshot image join --input cart.png pay.png done.png --output flow.png
pixelshot show --input shot.png --annotations notes.json
pixelshot show --input after.png --before before.png
pixelshot history list --query safari --limit 5
```

Commands never see the screen by themselves. A capture freezes the screen and waits for you to press Return,
except for windows of the apps you allow in the same settings.

Files don't need the screen. Measuring, reading, comparing, annotating and joining them works on its own, and `pixelshot help`
lists everything else.

<img src="docs/images/annotate.png" width="480" alt="The iOS Settings app with the gap between two cards, a row and an icon measured, and an arrow drawn by pixelshot image annotate">

`pixelshot show` opens a picture in the editor with annotations on it. Each one is a line of JSON, and a note finds a
free place by itself:

```json
[
  {"id": "search", "type": "rectangle", "rect": [88, 673, 250, 36]},
  {"type": "arrow", "to": "search", "label": "Covers the last row"},
  {"type": "arrow", "to": [212, 330], "label": "Says nothing about what it does", "color": "blue"}
]
```

You can move, change or answer everything it drew. `--wait --json` gives the result back to whoever called it, so an
agent can ask you to point at something and read where you did.

Coding agents can learn when and how to use it from the skill in [`skills/pixelshot`](skills/pixelshot/SKILL.md).

An agent without a terminal gets the same commands as tools through `pixelshot mcp`, which speaks the
[Model Context Protocol](https://modelcontextprotocol.io) and shows it the pictures too:

```json
{
  "mcpServers": {
    "pixelshot": {
      "command": "/Applications/PixelShot.app/Contents/Helpers/pixelshot",
      "args": ["mcp"]
    }
  }
}
```

It asks for nothing more than the commands do: a capture still waits for you, and no tool deletes one.
Copy that folder to where your agent looks for skills, such as `~/.claude/skills`.

## Where things are

Captures live in `~/Library/Application Support/com.pixelshot.app/History`, one folder each, with the original,
the layers as JSON, a thumbnail and the text that was read on it. Reading can be turned off in the settings, which also
deletes those texts. By default they are kept for 30 days, up to 5 GB of pictures and 20 GB of
recordings, and favourites stay until you delete them.

`Packages/PixelKit` holds everything that doesn't need a screen: edge detection, the document format,
rendering, storage, movies, GIFs and the joining of scrolling captures. `App` is the macOS app on top of it and
`CLI` the command line.

## Contributing

Bug reports, ideas, translations and code are welcome. [CONTRIBUTING.md](CONTRIBUTING.md) says how to start, and
[AGENTS.md](AGENTS.md) explains the code to people and to coding agents. Found a way to read what was redacted, or anything
else that exposes a capture? [Report it in private](SECURITY.md).

## License

[MIT](LICENSE). Updates come through [Sparkle](https://sparkle-project.org), and the command line is built with
[Swift Argument Parser](https://github.com/apple/swift-argument-parser).
