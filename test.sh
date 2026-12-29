#!/bin/bash
# Runs the helper tests, then the plugin tests against a freshly built helper.
set -euo pipefail
cd "$(dirname "$0")"

swift test --package-path helper
./build.sh
lua tests/plugin_test.lua
