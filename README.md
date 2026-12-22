# PixelShot

Screenshots and pixel measurements for macOS, in one app that never leaves your Mac.

One shortcut freezes every display, with open menus and tooltips still in place. From there you drag to
capture an area, click to capture a window, or measure the distance between two things on screen. Whatever
you measure can go along with the capture as an editable layer.

- **Capture** an area, a window on its own, a whole display or a page that scrolls.
- **Measure** gaps and objects to the pixel, with guides that snap to edges.
- **Annotate** with arrows, shapes, text, counters, highlights and spotlights.
- **Redact** with solid bars. Covered pixels are removed from the stored original too.
- **Frame** a capture with your own wallpaper, a blurred version of it or a matching colour.
- **Find** past captures in a searchable history that cleans up after itself.

There is no account, no upload and no analytics.

## Requirements

macOS 26 or later. Building needs Xcode 26 or later.

## Build

```sh
git clone git@github.com:paulorsv01/PixelShot.git
cd PixelShot
open PixelShot.xcodeproj
```

Run the `PixelShot` scheme and allow it in **System Settings › Privacy & Security › Screen & System Audio
Recording**, then open it again.

The project signs to run locally, and macOS forgets that permission after each build signed this way. To keep
it, create `Config/Local.xcconfig` with your own signing settings. Git ignores that file.

```
CODE_SIGN_STYLE = Automatic
CODE_SIGN_IDENTITY = Apple Development
DEVELOPMENT_TEAM = YOURTEAMID
```

## Shortcuts

| Anywhere | |
|---|---|
| ⌘⇧3 | Capture the display under the pointer |
| ⌘⇧4 | Freeze the screen and capture |
| ⌘⇧5 | Freeze the screen and measure |
| ⌘⇧6 | Open the history |

macOS uses the first three by default. Turn them off in **System Settings › Keyboard › Keyboard Shortcuts ›
Screenshots**, or pick others in the PixelShot settings.

| On the frozen screen | |
|---|---|
| Drag, click, Return | Area, window, display |
| M, S | Measure, capture a page that scrolls |
| R | Repeat the last area |
| H, V | Drop a horizontal or vertical guide |
| Shift, Space, arrows | While dragging: keep it square, move it, adjust it by one pixel |
| ⌃ | While releasing: copy only, without keeping it in the history |
| ⇧ | While measuring: click to keep the longer side of a gap |
| ⌥ | While measuring: use the area exactly as drawn |
| `[` `]`, U | Edge sensitivity, unit (pixels, points or dp) |
| ⌘V | Lay a copied picture over the screen, to compare it with a design |

## Command line

`pixelshot` comes inside the app. **Settings › Command Line** copies the command that puts it in your path.

```sh
pixelshot capture window --app com.apple.Safari --output shot.png
pixelshot image measure --input shot.png --around 20,40,300,120 --json
pixelshot image compare --input before.png --with after.png --output diff.png
pixelshot history list --query safari --limit 5
```

Commands never see the screen by themselves. A capture freezes the screen and waits for you to press Return,
except for windows of the apps you allow in the same settings. `pixelshot help` lists everything else.

<img src="docs/images/annotate.png" width="480" alt="The iOS Settings app with the gap between two cards, a row and an icon measured, and an arrow drawn by pixelshot image annotate">

Coding agents can learn when and how to use it from the skill in [`skills/pixelshot`](skills/pixelshot/SKILL.md).
Copy that folder to where your agent looks for skills, such as `~/.claude/skills`.

## Where things are

Captures live in `~/Library/Application Support/com.paulorsv01.PixelShot/History`, one folder each, with the
original, the layers as JSON and a thumbnail. By default they are kept for 30 days or 5 GB, whichever comes
first, and favourites stay until you delete them.

`Packages/PixelKit` holds everything that doesn't need a screen: edge detection, the document format,
rendering, storage and the joining of scrolling captures. `App` is the macOS app on top of it and `CLI` the
command line.

## License

[MIT](LICENSE)
