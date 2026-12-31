# Samsung Frame Publisher for Lightroom Classic

Publish photos from Lightroom Classic straight to Art Mode on a Samsung Frame TV. No USB stick, and no SmartThings app.

- **Keep the TV in step with a Lightroom collection.** Add a photo and it's uploaded, edit it and it's replaced, remove it and it's deleted from the TV.
- **Use any shape of photo.** Squares, portraits, 3:2 photos and panoramas are centred and given a border to make exactly 3840 x 2160. Nothing is stretched.
- **Choose the border.** Use a blurred copy of the photo, or solid black or white.
- **Run more than one Frame.** Each TV gets its own connection, photos and border style.
- **Or export to a folder,** for a USB stick or anything else.

## Requirements

- macOS 13 or later. There is no Windows version.
- Lightroom Classic. Developed on version 16; the plugin allows 10 and later, but older versions are untested.
- Xcode 16 or later, to build the helper tools
- For publishing: a Samsung Frame TV on the same network as your Mac

## Install

1. Clone the repository and build the helper tools:

   ```sh
   git clone https://github.com/lyverovski/samsung-frame-publisher-for-lightroom.git
   cd samsung-frame-publisher-for-lightroom
   ./build.sh
   ```

2. In Lightroom Classic, open **File > Plug-in Manager**, click **Add**, and choose `SamsungFrame.lrplugin`.

Lightroom loads the plugin from that folder, so keep it where it is.

## Publish to a TV

### Set up the connection

1. Switch the TV on and put it in Art Mode.
2. In the Library module, find **Samsung Frame TV** in the **Publish Services** panel and click **Set Up**.
3. Click **Find My Frame** and choose your TV. If it isn't found, type its address and click **Test Connection**.
4. If macOS asks whether Lightroom can access devices on your local network, allow it.
5. Choose a border, name the connection, and save.

For another TV, right-click the connection and create another one. Give each a different **Collection name** in its settings so you can tell them apart.

### Publish photos

Drag photos into the connection's **On the Frame** collection and click **Publish**. The TV must be in Art Mode.

When you publish again, the plugin uploads new photos, replaces ones you've edited, and deletes ones you've removed from the collection.

### What it does to your TV

- It only deletes images it published itself. Before deleting, it checks both the image's ID and its upload date.
- If the TV never gave an upload date for an image, the plugin leaves it alone and tells you to delete it there.
- It doesn't change what's on screen, unless you update the photo that's showing. Then the new version takes its place.
- It checks the TV's name and model before sending, so photos don't go to the wrong TV if addresses change.
- If you delete a published photo using the TV, Lightroom won't know, and will still show it as published.

### Supported TVs

| Frame | Status |
|---|---|
| 2024 | Tested: upload, replace and delete |
| 2018 | Tested: upload, replace and delete |
| 2017 | Should work, using the same older upload method as 2018, but untested |
| Other years | Should work, but untested |

Some Frames ask you to approve a new device. The plugin doesn't remember that approval yet, so those TVs may ask every time.

Publishing uses an unofficial interface that Samsung could change or remove in a firmware update. If that happens, exporting to a folder will still work.

## Export to a folder

1. Select your photos and choose **File > Export**.
2. Set **Export To** to **Samsung Frame**.
3. Choose a folder and a border, then export.

To reuse your settings, click **Add** under the preset list in the Export dialog.

Existing files are never overwritten. If a name is taken, the new file gets a number.

## Borders

| Option | Result |
|---|---|
| Blurred photo, auto base (default) | An enlarged, blurred copy of the photo at 50% opacity over black, or over white for very light photos |
| Blurred photo on dark / on light | The same, always over black or always over white |
| Solid, auto | Black, or white for very light photos |
| Solid black / Solid white | Always that colour |

## How photos are prepared

- Your Lightroom edits and crop are applied. Original photos are never changed.
- Photos within 4 pixels of filling the frame are scaled to fill it, trimming a few edge pixels instead of leaving a hairline border.
- Photos smaller than the frame are enlarged, and listed afterwards because they may look soft.
- Camera details, location, keywords and other metadata are not included.
- Every finished image is reopened to check that it is exactly 3840 x 2160.

## How it works

Lightroom renders each photo as a temporary sRGB TIFF, and the plugin (Lua) passes it to two small Swift tools:

- `frame-fit` adds the border and saves a JPEG at quality 0.95.
- `frame-tv` finds TVs, and uploads, replaces or deletes images in Art Mode.

Both use only Apple's frameworks, with no third-party packages.

## Develop

Run all the tests with `./test.sh`, which also needs Lua (`brew install lua`). They use a simulated TV and a mock Lightroom SDK, so they never contact a real TV.

After changing Swift code, run `./build.sh`. After changing Lua code, click **Reload Plug-in** in the Plug-in Manager.

The look of the borders is set in `helper/Sources/FrameFitCore/FrameFitter.swift`:

| Constant | Effect |
|---|---|
| `lightThreshold` | How bright a photo's median tone must be (0-100) for auto to choose white |
| `backdropBlur` | Blur strength, in finished pixels |
| `backdropOpacity` | How strongly the blurred copy shows over its base |

`CLAUDE.md` has the design decisions and notes on the TV protocol.

## Credits

Publishing to the TV is only possible because other people worked out Samsung's undocumented interface and shared what they learned:

- [NickWaterton/samsung-tv-ws-api](https://github.com/NickWaterton/samsung-tv-ws-api): the main reference for this project. Its code and notes explained the Art Mode messages, both upload methods, and how Frames from different years behave. Its Python library also ran the first uploads that proved publishing would work.
- [xchwarze/samsung-tv-ws-api](https://github.com/xchwarze/samsung-tv-ws-api): the original project that Nick Waterton's version is forked from.
- [marysieek/samsung-tv-api](https://github.com/marysieek/samsung-tv-api): the earlier work both were originally based on.

The message formats used here come from their work. The Swift code was written separately, and their libraries aren't included or needed. If you'd rather control a Frame from Python, start with theirs.

## License

[MIT](LICENSE)

This project is not affiliated with or endorsed by Samsung or Adobe.
