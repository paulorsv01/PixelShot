---
name: pixelshot
description: Capture, measure, read, compare and annotate screenshots on macOS with the `pixelshot` command. Use to check a size, a gap, a color or a contrast against a spec, find where some words are on a picture, prove what a visual change did, explain something on a screen by drawing on it, or cover private data before a picture is shared.
---

# PixelShot

`pixelshot` gives exact pixels where looking at an image only gives an impression. Get an image, then
**measure** it; report numbers the command printed.

`pixelshot help <command>` has the flags, the annotation format and the exit codes. If the command is not in
the path, it is at `/Applications/PixelShot.app/Contents/Helpers/pixelshot`.

## Get an image

Pick the first source that fits:

1. **A file you can already produce.** Everything under `pixelshot image` works on any image file, without the
   app or the user. For a phone, take the picture from the device, because a simulator window is scaled and
   its pixels are not the device's:
   `xcrun simctl io booted screenshot shot.png` or `adb exec-out screencap -p > shot.png`.
2. **A past capture.** `pixelshot history list --query <words> --json`, then `pixelshot history export`. The words can be
   in the name, the app, or written on the picture.
3. **A new capture.** `pixelshot capture window --app <bundle id> --output shot.png --json`. Prefer `window`
   over `area` and `display`: it leaves out whatever covers the window and everything else on screen.

A capture freezes the user's screen until they press Return, so say what you are about to capture and why
first, and give the command a timeout of a few minutes. Exit code 3 means they refused: go on without the
image, or ask. Windows of apps the user allowed in the settings are captured right away.

`capture`, `show` and `window list` reach the app and the screen, which a sandbox doesn't let them do. Run those outside
of yours from the start; an error from inside says nothing about the app. They also need “Let commands use PixelShot”, which is
off at first. When the error says so, ask the user to turn it on in the app's settings, under Command Line.

## Measure

Coordinates are pixels of the file, from its top-left corner. When you were shown the image at another size,
convert first: `sips -g pixelWidth shot.png` gives the real width.

- `--at x,y` finds the **free space** around a point. Use it for gaps and padding.
- `--around x,y,width,height` finds the **object** inside a loose rectangle. Use it for buttons, icons and text.

Specs are in points or dp. Divide the pixels by the scale of the image: the `scale` field of a capture, 2 or 3
for an iPhone, `adb shell wm density` ÷ 160 for Android.

Words are the quickest way to a place: `pixelshot image text --input shot.png --find "Save" --json` gives the rectangle of
every match. The reader leaves some room around the letters, so pass that rectangle to `--around` when you need the exact
size. What QR codes and barcodes say comes after the text. The first reading on a Mac takes a minute or two; let it finish.

`pixelshot image color` gives the hex of a pixel with `--at`, and with `--around` the text and background of a line with
the contrast and the WCAG level. Tell a wrong color by that hex, since a color seen in a picture is only an impression.

By default, `image measure` uses `--sensitivity medium`, which looks past smooth gradients, soft shadows,
translucent backgrounds and faint noise while catching subtle cards and dividers. Pass `--sensitivity high`
when a faint hairline or low-contrast border is missed, and `--sensitivity low` when a strong shadow, heavy
noise or colour fringe around text stops the measurement too early. Use `--tolerance` (2 to 80) when you
need a fixed per-channel threshold instead of the adaptive levels.

## Prove a change

Capture before editing, repeat the same capture after, and compare:

```sh
pixelshot image compare --input before.png --with after.png --output diff.png --json
```

Exit code 2 means they differ, which is the expected answer after a visual change. The change is proven when
`regions` has what you meant to change and nothing else; look at `diff.png` when it has more. Both images
need the same size, so keep the window or the device the same. Clocks, carets and animations also show up as
differences; `xcrun simctl status_bar booted override --time 9:41` stops the clock of a simulator.

To let the user see it, `pixelshot show --input after.png --before before.png` opens both under a slider with the changes
marked.

## Explain on the picture

Annotations say *where*; use them whenever the answer is about something the user can see. The format is in
`pixelshot image annotate --help`. Pick by who looks at the result:

- **The user, now:** `pixelshot show --input shot.png --annotations - --output seen.png` opens it in the editor of
  the app and gives you a copy. For a past or new capture, pass `--capture <id>` instead of `--input`.
- **Someone else, or a document:** `pixelshot image annotate … --output out.png` writes a file.

Steps:

1. **Look at the picture** and list what you want to say, most important first. Five notes are read, fifteen are not.
2. **Find what each one is about** with `image text --find` or `image measure --around`. A guess from a scaled
   preview lands beside its target.
3. **Frame it and point at the frame:** a `rectangle` with an `id`, a few pixels bigger than what it holds, and an arrow
   with a `label` and that `id` in `to`. The arrow stops at the frame instead of covering the words inside, and without
   a `from` its note looks for a calm place by itself. Point at a coordinate only when there is nothing to frame.

   ```json
   [
     {"id": "list", "type": "rectangle", "rect": [448, 822, 716, 130], "lineWidth": 2, "color": "red"},
     {"type": "arrow", "to": "list", "label": "Repeats the sidebar. Remove it.", "color": "red"}
   ]
   ```

   Say what is wrong and what would fix it, in one sentence and in the user's language. Keep one colour per meaning,
   such as red for problems and green for what works.
4. **Look at the copy before you talk about it.** Fix what covers something important, and whatever a `Warning:`
   names, by sending that annotation again with the same `id`. Done when every note reads on its own and points at
   the right thing.

`show` again with `--capture <id>` adds to the open editor, so the picture goes along with the conversation.
To let the user answer on the picture, add `--wait --json` and a timeout of a few minutes: the command prints
everything on it once they press Done, their own drawings included. Exit code 3 means they closed it. Later,
`pixelshot history annotations --id <id>` prints the same list.

For a flow of several screens, `pixelshot image join --input one.png two.png --output flow.png --json` puts them side by
side and says where each one went, so that one set of annotations covers them all.

A phone screenshot says nothing about its scale, so pass `--scale 3` or `--scale 2` for labels that can be read.

## Cover private data

Before a picture leaves this Mac, cover what is private in it:

```sh
pixelshot image private --input shot.png --smart --names --json |
  pixelshot image annotate --input shot.png --annotations - --output safe.png
```

`--smart` asks Apple Intelligence on this Mac; when the command says it is off, go on without it and tell the user. Both
miss things, so look at `safe.png` and cover the rest with a `redaction` of your own. Done when nobody could be named,
reached or charged from what is still readable. Share the new file and never the original.
