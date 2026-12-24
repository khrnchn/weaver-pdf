#!/bin/sh
set -eu
cd "$(dirname "$0")"
test "$(uname -sm)" = "Darwin arm64" || { echo "Requires Apple Silicon macOS" >&2; exit 1; }
mkdir -p .tools
cd .tools
archive=blood-0.0.21-macos-arm64.tar.gz
if [ ! -f "$archive" ]; then
    curl -fSL --retry 2 "https://github.com/anomalyco/blood/releases/download/v0.0.21/$archive" -o "$archive.part"
    mv "$archive.part" "$archive"
fi
echo "6e9ab48ee402bbec2d22ac5fcf414ab01d2fe5faec5a52c6204df1d299245f5a  $archive" | shasum -a 256 -c -
tar xzf "$archive"
./blood --version
