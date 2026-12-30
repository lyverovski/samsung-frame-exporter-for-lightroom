#!/bin/bash
# Builds the command-line helpers and places them inside the Lightroom plugin.
set -euo pipefail
cd "$(dirname "$0")"

swift build --package-path helper -c release
bin_dir="$(swift build --package-path helper -c release --show-bin-path)"
mkdir -p SamsungFrame.lrplugin/bin
install -m 755 "$bin_dir/frame-fit" "$bin_dir/frame-tv" SamsungFrame.lrplugin/bin/
echo "Ready: $PWD/SamsungFrame.lrplugin"
