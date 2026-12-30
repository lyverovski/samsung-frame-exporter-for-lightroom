# Samsung Frame Exporter for Lightroom Classic

A Lightroom Classic plugin that exports photos of any shape as JPEGs of exactly 3840 x 2160 pixels, ready for a Samsung Frame TV. It can save them to a folder, or publish them straight to the TV over your network.

Lightroom's own export can resize a photo but can't add space around it, so squares, portraits, 3:2 photos and panoramas don't come out at 16:9. This plugin centres each photo and fills the rest of the frame, without stretching it.

## Requirements

- macOS 13 or later
- Lightroom Classic (developed on version 16; the plugin allows 10 and later, but older versions are untested)
- Xcode 16 or later, to build the image helper

There is no Windows version.

## Install

1. Clone the repository and build the helper:

   ```sh
   git clone https://github.com/lyverovski/samsung-frame-exporter-for-lightroom.git
   cd samsung-frame-exporter-for-lightroom
   ./build.sh
   ```

2. In Lightroom Classic, open **File > Plug-in Manager**, click **Add**, and choose `SamsungFrame.lrplugin`.

Lightroom loads the plugin from that folder, so keep it where it is.

## Use

1. Select your photos and choose **File > Export**.
2. Set **Export To** to **Samsung Frame**.
3. Choose a folder and a border, then export.
4. Copy the JPEGs to a USB stick, or transfer them to the TV however you prefer.

To skip the USB stick, publish straight to the TV instead (see below).

To reuse your settings, click **Add** under the preset list in the Export dialog.

### Publish straight to the TV

1. In the Library module's **Publish Services** panel, set up **Samsung Frame TV**. Add one connection per TV.
2. Click **Find My Frame**, or type the TV's address and click **Test Connection**. macOS may ask whether Lightroom can access devices on your local network; allow it.
3. Drag photos into the connection's **On the Frame** collection, put the TV in Art Mode, and click **Publish**.

With more than one TV, change **Collection name** in each connection's settings to tell them apart.

Publishing again uploads photos you've edited and removes photos you've taken out of the collection. The plugin only deletes images it published itself.

If you delete a photo using the TV, Lightroom won't know, and will still show it as published.

This uses an unofficial interface that Samsung could change at any time. It has been tested on a 2024 Frame.

### Borders

| Option | Result |
|---|---|
| Blurred photo, auto base (default) | An enlarged, blurred copy of the photo at 50% opacity over black, or over white for very light photos |
| Blurred photo on dark / on light | The same, always over black or always over white |
| Solid, auto | Black, or white for very light photos |
| Solid black / Solid white | Always that colour |

### Good to know

- Your edits and crop are applied. Original photos are never changed.
- Photos within 4 pixels of filling the frame are scaled to fill it, trimming a few edge pixels instead of leaving a hairline border.
- Photos smaller than the frame are enlarged, and listed after the export because they may look soft.
- Files are never overwritten. If a name is taken, the new file gets a number.
- Camera details, location, keywords and other metadata are not copied to the JPEG.
- Each file is reopened and checked for size before it appears in your folder.

## How it works

Lightroom renders each photo as a temporary sRGB TIFF. The plugin (Lua) passes it to `frame-fit`, a small Swift command-line tool that uses only macOS's built-in imaging. The tool adds the border and saves a JPEG at quality 0.95. A second tool, `frame-tv`, finds TVs and adds, replaces or deletes photos in Art Mode.

## Develop

Run all the tests with `./test.sh`, which also needs Lua (`brew install lua`). They cover the Swift helper, and run the plugin against a mock Lightroom SDK with the real helper.

After changing Swift code, run `./build.sh`. After changing Lua code, click **Reload Plug-in** in the Plug-in Manager.

The look of the borders is set in `helper/Sources/FrameFitCore/FrameFitter.swift`:

| Constant | Effect |
|---|---|
| `lightThreshold` | How bright a photo's median tone must be (0-100) for auto to choose white |
| `backdropBlur` | Blur strength, in finished pixels |
| `backdropOpacity` | How strongly the blurred copy shows over its base |

## License

[MIT](LICENSE)

This project is not affiliated with or endorsed by Samsung or Adobe.
