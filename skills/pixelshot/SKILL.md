---
name: pixelshot
description: Capture, measure, compare and annotate screenshots on macOS with the `pixelshot` command. Use to check a size or a gap against a spec, prove what a visual change did, or mark up a screenshot for someone else.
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
2. **A past capture.** `pixelshot history list --query <words> --json`, then `pixelshot history export`.
3. **A new capture.** `pixelshot capture window --app <bundle id> --output shot.png --json`. Prefer `window`
   over `area` and `display`: it leaves out whatever covers the window and everything else on screen.

A capture freezes the user's screen until they press Return, so say what you are about to capture and why
first, and give the command a timeout of a few minutes. Exit code 3 means they refused: go on without the
image, or ask. Windows of apps the user allowed in the settings are captured right away.

## Measure

Coordinates are pixels of the file, from its top-left corner. When you were shown the image at another size,
convert first: `sips -g pixelWidth shot.png` gives the real width.

- `--at x,y` finds the **free space** around a point. Use it for gaps and padding.
- `--around x,y,width,height` finds the **object** inside a loose rectangle. Use it for buttons, icons and text.

Specs are in points or dp. Divide the pixels by the scale of the image: the `scale` field of a capture, 2 or 3
for an iPhone, `adb shell wm density` ÷ 160 for Android.

When the result is the whole image or cuts through the object, the edge is softer or harder than expected:
lower `--tolerance` for faint borders, raise it for gradients and shadows.

## Prove a change

Capture before editing, repeat the same capture after, and compare:

```sh
pixelshot image compare --input before.png --with after.png --output diff.png --json
```

Exit code 2 means they differ, which is the expected answer after a visual change. The change is proven when
`bounds` covers what you meant to change and nothing else; look at `diff.png` when it covers more. Both images
need the same size, so keep the window or the device the same. Clocks, carets and animations also show up as
differences; `xcrun simctl status_bar booted override --time 9:41` stops the clock of a simulator.

## Mark up

`pixelshot image annotate` takes a JSON list of layers. Place them with numbers from `image measure`, pass
`--scale 3` or `--scale 2` for a phone screenshot so that the labels can be read, then look at the result. Cover private data with a `redaction` before the image leaves this Mac.
