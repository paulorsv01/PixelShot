# PixelShot

Screenshots, screen recordings and pixel measurements for macOS, in one app that never leaves your Mac.

One shortcut freezes every display, with open menus and tooltips still in place. From there you drag over an
area, pick a window, or measure the distance between two things on screen. Whatever you measure can go along
with the capture as an editable layer.

There is no account, no upload and no analytics. The only request it makes is to GitHub, once a day, to know whether
there is a new version. You can turn that off.

## What it does

**Capture** an area, a window on its own, a whole display or a page that scrolls. Scroll at your own pace and
PixelShot joins what appears. A part it can't place is refused and it tells you, so the picture never skips or
repeats content.

**Record** an area, a window or a whole display, with the sound of the Mac, a microphone and the pointer if you
want them. Pause, go on, and trim the ends. What stays goes out as MP4 or as a GIF.

**Measure** gaps and objects to the pixel. Point at a gap to see its size and click to keep it, or drag roughly
around an object and the measurement snaps to its edges.

**Annotate** with arrows, shapes, text, counters, highlights and spotlights, in clean lines or as if drawn by hand.
Shapes and arrows carry notes, and an arrow follows what it points at. Coding agents can annotate too: ask one what is
wrong with a screen, and it shows you on the screen itself.

**Frame** the result with your own wallpaper, a blurred version of it or a matching colour. **Redact** with solid bars.
Covered pixels are removed from the stored original too.

**Find** past captures in a searchable history that cleans up after itself.

## Install

PixelShot needs macOS 26 or later, and speaks English and Brazilian Portuguese.

```sh
curl -fsSL https://raw.githubusercontent.com/paulorsv01/PixelShot/main/install.sh | bash
```

**Scary?** You can [read what it runs](install.sh) first. It downloads the latest release, throws it away unless it is
signed by PixelShot, moves the app to Applications and opens it. It never asks for your password.

You can also ask your agent about it:

```text
Read https://raw.githubusercontent.com/paulorsv01/PixelShot/main/install.sh without running it.
Tell me what it would do to my Mac: what it downloads and from where, what it checks before installing, which files it
writes, replaces or deletes, and whether it needs administrator access. Point out anything suspicious, then tell me
whether you would run it.
```

**By hand:** download `PixelShot.zip` from the [latest release](https://github.com/paulorsv01/PixelShot/releases/latest),
open it and move PixelShot to Applications. PixelShot is not notarized by Apple, so macOS refuses to open a copy that came
from a browser. Allow it once in **System Settings › Privacy & Security** with **Open Anyway**.

Either way, new versions install themselves from then on, after you agree.

## Build

Building needs Xcode 26 or later.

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
| ⌘⇧2 | Freeze the screen and measure |
| ⌘⇧3 | Capture the display under the pointer |
| ⌘⇧4 | Freeze the screen and capture |
| ⌘⇧5 | Choose what to record. Again, or ⌘⌃Esc, stops the recording |
| ⌘⇧6 | Open the history |

macOS keeps answering to ⌘⇧3, ⌘⇧4 and ⌘⇧5 until you turn them off in **System Settings › Keyboard › Keyboard Shortcuts ›
Screenshots**. Each one can be changed in the PixelShot settings.

| On the frozen screen | |
|---|---|
| Drag | Capture an area |
| Space | Switch to windows, then click one |
| Return | Capture the display, or start recording |
| V | Switch between photo and video |
| M, S | Measure, capture a page that scrolls |
| R | Repeat the last area |
| H, V | While measuring: drop a horizontal or vertical guide |
| Shift, Space, arrows | While dragging: keep it square, move it, adjust it by one pixel |
| ⌃ | While releasing: copy only, without keeping it in the history |
| ⇧ | While measuring: click to keep the longer side of a gap |
| ⌥ | While measuring: use the area exactly as drawn |
| `[` `]`, U | Edge sensitivity, unit (pixels, points or dp) |
| ⌘V | Lay a copied picture over the screen, to compare it with a design |

And in the editor:

| Key | What it does |
|---|---|
| Double-click | Write anywhere, or change a text or a note |
| Return | Write the note of the selected shape or arrow |
| Esc, ⌘Return | Finish writing |
| ⇧ | Select more, or keep a shape square and an arrow straight |
| ⌘ | While drawing an arrow: leave it loose instead of tying it to what is under it |
| ⌘D, ⌘A | Duplicate, select everything |
| ⌘], ⌘[ | Bring to the front, send to the back |

## Command line

`pixelshot` comes inside the app. **Settings › Command Line** copies the command that puts it in your path.

```sh
pixelshot capture window --app com.apple.Safari --output shot.png
pixelshot image measure --input shot.png --around 20,40,300,120 --json
pixelshot image compare --input before.png --with after.png --output diff.png
pixelshot show --input shot.png --annotations notes.json
pixelshot history list --query safari --limit 5
```

Commands never see the screen by themselves. A capture freezes the screen and waits for you to press Return,
except for windows of the apps you allow in the same settings.

Files don't need the screen. Measuring, comparing and annotating them works on its own, and `pixelshot help`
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
Copy that folder to where your agent looks for skills, such as `~/.claude/skills`.

## Where things are

Captures live in `~/Library/Application Support/com.pixelshot.app/History`, one folder each, with the original,
the layers as JSON and a thumbnail. By default they are kept for 30 days, up to 5 GB of pictures and 20 GB of
recordings, and favourites stay until you delete them.

`Packages/PixelKit` holds everything that doesn't need a screen: edge detection, the document format,
rendering, storage, movies, GIFs and the joining of scrolling captures. `App` is the macOS app on top of it and
`CLI` the command line.

## License

[MIT](LICENSE)
