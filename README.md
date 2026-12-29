# Samsung Frame exporter for Lightroom Classic

Exports photos as sRGB JPEGs of exactly 3840 x 2160 pixels. Photos that aren't 16:9 are centred over a blurred copy of themselves or a solid black or white canvas, never stretched. macOS only.

## Install

1. Run `./build.sh` (needs Xcode).
2. In Lightroom, open **File > Plug-in Manager**, click **Add**, and choose `SamsungFrame.lrplugin`.

Lightroom loads the plugin from this folder, so keep it here. After changing the Lua files, click **Reload Plug-in** in the Plug-in Manager.

## Use

1. Select photos, choose **File > Export**, and set **Export To** to **Samsung Frame**.
2. Choose a folder and a border, then export.

- **Blurred photo** fills the border with an enlarged, heavily blurred copy of the photo at 50% opacity over a dark or light base.
- **Auto** picks black (dark) unless the photo is mostly near-white (median perceived brightness of 80 or more out of 100).
- Photos within 4 px of filling the frame are scaled to fill, trimming a few edge pixels instead of leaving a hairline bar.
- Small photos are enlarged and listed after the export.
- Existing files are never overwritten; the new file gets a number.
- Photo metadata is not copied to the JPEG.

## Develop

`./test.sh` runs all tests (needs `lua`). To adjust Auto, change `lightThreshold`; for the blurred border, change `backdropOpacity` and `backdropBlur`. All three are in `helper/Sources/FrameFitCore/FrameFitter.swift`. Raising `lightThreshold` makes black more common. Then run `./build.sh`.
