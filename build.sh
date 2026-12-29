#!/bin/bash
# Builds the frame-fit helper and places it inside the Lightroom plugin.
set -euo pipefail
cd "$(dirname "$0")"

swift build --package-path helper -c release
bin_dir="$(swift build --package-path helper -c release --show-bin-path)"
mkdir -p SamsungFrame.lrplugin/bin
install -m 755 "$bin_dir/frame-fit" SamsungFrame.lrplugin/bin/frame-fit
echo "Ready: $PWD/SamsungFrame.lrplugin"
