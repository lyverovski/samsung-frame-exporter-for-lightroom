# Samsung Frame Publisher for Lightroom Classic

A Lightroom Classic plugin (macOS only) that prepares photos at exactly 3840 x 2160 and publishes them straight to Samsung Frame TVs, or exports them to a folder. Folder export is public on `main`; publishing is on the `publish-service` branch until it is merged.

`CLAUDE.local.md` (git-ignored) holds the owner's TVs, addresses and test history. **This repo is public:** never commit TV addresses, tokens, room names or photos.

## Layout

| Path | What it is |
|---|---|
| `SamsungFrame.lrplugin/` | The plugin, in Lua. `bin/` holds the built helpers and is git-ignored |
| `.../FrameExportServiceProvider.lua` | Export to a folder |
| `.../FramePublishServiceProvider.lua` | Publish to a TV |
| `.../Renderer.lua` | Shared by both: render settings, borders, running the tools |
| `.../Support.lua` | Logic with no Lightroom dependencies |
| `helper/Sources/FrameFitCore/` | Layout, borders, blur, JPEG writing and checking |
| `helper/Sources/FrameTV/` | Finds TVs; uploads, replaces and deletes photos. No UI; also compiles for iOS |
| `helper/Sources/frame-fit/`, `frame-tv/` | Command-line tools the plugin runs |
| `helper/Tests/` | Swift Testing suites |
| `tests/plugin_test.lua` | Runs the plugin against a mock Lightroom SDK, with the real `frame-fit` and `tests/fake_frame_tv.lua` in place of `frame-tv` |
| `build.sh`, `test.sh` | Build the helpers into the plugin; run every test |

Flow: Lightroom renders a temporary sRGB TIFF, Lua runs `frame-fit <border> <input> <output>`, and the helper writes the JPEG, reopens it to check its size, then moves it into place.

## Settled decisions

- Output is exactly 3840 x 2160, baseline sRGB JPEG, quality 0.95. Never stretch; centre and pad. If the borders total 4 px or fewer, fill and trim instead. Enlarge small photos and list them afterwards.
- The default border is an enlarged, blurred copy of the photo (sigma 70) at 50% opacity over black, or over white when the median L* is 80 or more. The owner tuned these values by eye; don't change them unasked.
- Solid auto, black and white borders stay available.
- Existing files are never overwritten. Metadata is not copied to the JPEG.
- The helper does its own fitting, because some Lightroom versions reportedly ignore `updateExportSettings`.
- Keep `LrToolkitIdentifier` as it is, despite the old "exporter" name. Lightroom ties existing publish connections to it.
- No third-party packages. Swift uses Apple frameworks only.
- Folder export stays, for USB. There is no "send to TV" option in Export; that is what Publish is for.

## Publish Service design

- One plugin, one Lightroom publish connection per TV. No multi-TV logic inside a connection.
- Each connection has its own TV address, border and "On the Frame" collection. Adding, editing and removing photos there adds, replaces and deletes them on the TV when the user clicks Publish.
- Only delete images this plugin uploaded. Before deleting, both the content ID and the upload date must match what was recorded, in case the TV reuses an ID.
- Replacing a photo uploads the new version first, then deletes the old one.
- Don't change what is on screen, with one exception: if a photo being replaced is showing, show its new version. Upload with matte `none`.
- Lightroom stores `<content id>|<image date>` as each photo's published ID.
- A connection remembers its TV's name and model. If the address stops matching, it searches the network, so photos never go to the wrong TV.
- Each connection has one fixed collection, so a photo can't be on the same TV twice. Lightroom won't let users rename it, so the plugin does, from the **Collection name** setting.
- An upload that times out may have worked, so check the art list before reporting failure or retrying.
- TV code goes in its own UI-free Swift module that builds for macOS and iOS, because a planned iPhone app will reuse it.

## Samsung art protocol

Unofficial and local; firmware updates may break it. Confirmed on a 2018 and a 2024 Frame.

- Info: `GET http://<ip>:8001/api/v2/`, then `device.FrameTVSupport` and `device.modelName`.
- Channel: `wss://<ip>:8002/api/v2/channels/com.samsung.art-app?name=<base64 name>`, plus `&token=` if one was issued. Self-signed certificate. Wait for `ms.channel.ready`.
- The TV must be in Art Mode, or the channel may not answer.
- Requests are wrapped in `ms.channel.emit` / `art_app_request`, with `data` as a JSON string. Match replies by `request_id` or `id`.
- **Art API below 2 (2017, 2018):** `send_image` is one binary message: 2-byte big-endian header length, JSON envelope, JPEG bytes.
- **Art API 2 and above:** `send_image` returns `ready_to_use` with a socket address and key. Send a 4-byte big-endian header length, JSON header and JPEG bytes there, over TLS if `secured`.
- Both end with `image_added`, which carries the new `content_id`. Some versions omit the request ID.
- `get_content_list` repeats images that are in several categories; count unique IDs.
- Selecting an Art Store image adds it to the art list.

[NickWaterton/samsung-tv-ws-api](https://github.com/NickWaterton/samsung-tv-ws-api) documents model differences. It is LGPL-3.0 and this project is MIT: learn the protocol from it, but don't copy or translate its code.

## Working here

- `./test.sh` must pass before committing. It needs Xcode and `lua`.
- Plugin Lua must be valid Lua 5.1, although the tests run on a newer version.
- After Lua changes, use **Reload Plug-in** in Lightroom's Plug-in Manager.
- When testing on a real TV: ask first, record the art list and current image, remove only test images, then confirm the list matches.
- Copying to FAT32 or exFAT can create hidden `._*.jpg` files for photos opened on the Mac. `dot_clean -m /Volumes/<stick>` removes them.

## Status

- Done: folder export, borders, README, MIT license, direct upload and delete proven on both upload methods with the Python library.
- Built on `publish-service`: the Swift TV module and the Publish Service. The plugin code has published, replaced and removed photos on a real 2024 Frame, run outside Lightroom.
- The owner confirmed publishing works inside Lightroom, so macOS local network access is not a blocker.
- Not yet tested: the Swift binary upload on a 2018 Frame, and renaming the collection inside Lightroom.
- Known gap: TVs that issue an access token would ask for permission each time, because tokens aren't stored.
- Not pushed: `publish-service` stays local until the owner says to push.
