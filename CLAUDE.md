# Samsung Frame Publisher for Lightroom Classic

A Lightroom Classic plugin (macOS only) that prepares photos at exactly 3840 x 2160 and publishes them straight to Samsung Frame TVs, or exports them to a folder.

**State:** finished and in daily use. v1.1.0 is public at https://github.com/lyverovski/samsung-frame-publisher-for-lightroom, and no work is in progress. See Status for known gaps.

The repo was renamed from "exporter" to "publisher", but the local folder keeps its old name because Lightroom loads the plugin from that path. Don't move or rename it.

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

Flow: Lightroom renders a temporary sRGB TIFF, Lua runs `frame-fit <border> <input> <output>`, and the helper writes the JPEG, reopens it to check its size, then moves it into place. When publishing, Lua then runs `frame-tv send` or `replace` with that JPEG, and `frame-tv delete` for removed photos. Run `frame-tv` with no arguments for its usage.

Lua is the only language Lightroom plugins can use, and its SDK can't edit pixels, hence the Swift tools.

## Settled decisions

- Output is exactly 3840 x 2160, baseline sRGB JPEG, quality 0.95. Never stretch; centre and pad. If the borders total 4 px or fewer, fill and trim instead. Enlarge small photos and list them afterwards.
- The default border is an enlarged, blurred copy of the photo (sigma 70) at 50% opacity over black, or over white when the median L* is 80 or more. The owner tuned these by eye (blur down from 120, white cutoff up from 50 because most photos look better on black); don't change them unasked.
- Solid auto, black and white borders stay available.
- Existing files are never overwritten. Metadata is not copied to the JPEG.
- The helper does its own fitting, because some Lightroom versions reportedly ignore `updateExportSettings`.
- Keep `LrToolkitIdentifier` as it is, despite the old "exporter" name. Lightroom ties existing publish connections to it.
- No third-party packages. Swift uses Apple frameworks only.
- Keep the connection name `Frame Exporter` in `NetworkTransport.swift`. TVs remember approval by device, so a new name may prompt again.
- Folder export stays, for USB. There is no "send to TV" option in Export; that is what Publish is for.

## Publish Service design

- One plugin, one Lightroom publish connection per TV. No multi-TV logic inside a connection.
- Each connection has its own TV address, border and "On the Frame" collection. Adding, editing and removing photos there adds, replaces and deletes them on the TV when the user clicks Publish.
- Only delete images this plugin uploaded. Before deleting, both the content ID and the upload date must match what was recorded, in case the TV reuses an ID. If the date was never learned, leave the image and tell the user.
- Once a TV confirms an upload, always return its ID, even if the art list can't be read afterwards.
- Connections may publish at the same time, so temporary file names must be unique before the file exists.
- Replacing a photo uploads the new version first, then deletes the old one.
- Don't change what is on screen, with one exception: if a photo being replaced is showing, show its new version. Upload with matte `none`.
- Lightroom stores `<content id>|<image date>` as each photo's published ID.
- A connection remembers its TV's name and model. If the address stops matching, it searches the network, so photos never go to the wrong TV.
- Each connection has one fixed collection, so a photo can't be on the same TV twice. Lightroom won't let users rename it, so the plugin does, from the **Collection name** setting.
- An upload that times out may have worked, so check the art list before reporting failure or retrying.
- TV code goes in its own UI-free Swift module that builds for macOS and iOS. It was kept separate for an iPhone app that has since been dropped.

## Considered and ruled out

Don't propose these again unless the owner brings them up.

- **Intel or Windows builds, or a signed download.** The plugin stays build-from-source.
- **An export preset instead of a plugin.** Presets can resize but can't add canvas.
- **One connection serving several TVs.** Lightroom's separate connections already do this better.
- **A picture in the README,** for now.
- **An iPhone app** for sending photos from the share sheet. The owner decided against it.

## Samsung art protocol

Unofficial and local; firmware updates may break it. Confirmed on a 2018 and a 2024 Frame.

- Info: `GET http://<ip>:8001/api/v2/`, then `device.FrameTVSupport` and `device.modelName`.
- Channel: `wss://<ip>:8002/api/v2/channels/com.samsung.art-app?name=<base64 name>`, plus `&token=` if one was issued. Self-signed certificate. Wait for `ms.channel.ready`.
- The TV must be in Art Mode, or the channel may not answer. A TV that is off doesn't answer at all.
- A TV may show an Allow prompt for a new device. The 2018 Frame did, but accepted uploads without waiting for the answer.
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
- Commit locally after each piece of work, but push only when the owner says so. On the owner's Mac, a global pre-push hook checks outgoing commits for private details and secrets. If it stops a push, show the owner what it found; never bypass it. On any other machine, search the commits by hand.
- Automated tests never contact a real TV. Keep it that way.
- Copying to FAT32 or exFAT can create hidden `._*.jpg` files for photos opened on the Mac. `dot_clean -m /Volumes/<stick>` removes them.

### Testing on a real TV

Ask the owner first, and use only the TV they name.

1. Run `frame-tv check <host>` and confirm the model is the one you expect.
2. Record the art list and the image on screen. `frame-tv` has no list command, so use the `samsungframetv` Python library in a temporary virtual environment, never as a project dependency.
3. Make test images with `frame-fit` from a macOS wallpaper, not the owner's photos.
4. Send, replace and delete, keeping each ID and date that `frame-tv` prints. Delete only those.
5. Record the state again and confirm it is identical.

Avoid selecting images during a test. It changes the screen, and selecting an Art Store image adds it to the TV's list.

## Status

Confirmed by the owner inside Lightroom:

- Folder export, all border styles, and publishing to a 2018 and a 2024 Frame through separate connections
- The **Collection name** setting, and macOS local network access

Confirmed by scripted tests on both TVs: upload, replace and delete, with each TV's art list unchanged afterwards.

Known gaps, none of them urgent:

- Access tokens aren't stored, so a TV that relies on them would ask for permission each time. The 2018 Frame asked once and remembered.
- Each photo opens its own connection to the TV. If a TV prompts repeatedly or its art service stalls, use one connection per batch.
- Photos deleted using the TV still show as published in Lightroom.
- What happens to photos on the TV when a whole connection is deleted in Lightroom hasn't been tested.
- Frames other than 2018 and 2024 are untested.
- Two Frames with the same name and model can't be told apart. A unique device ID from the TV's information page might fix this.
- If another device uploads at the same moment and the TV omits the request ID, or our upload times out, that image could be recorded as ours.
- Any certificate from the TV's address is accepted, so someone on the local network could pose as the TV.

The published code was reviewed on 2026-12-31. The fixes passed the automated tests, and the owner confirmed the plugin works in Lightroom with them. They came after v1.1.0 and aren't in a tagged release yet.

No features are planned.
