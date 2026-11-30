#!/bin/sh
set -eu

assets=build/Assets.xcassets
icon=$assets/AppIcon.appiconset
mkdir -p "$icon"
cp Icon/Contents.json "$assets/Contents.json"
cp Icon/AppIcon.json "$icon/Contents.json"

# App Store icons must use PNG without an alpha channel.
scratch=$(mktemp -d)
trap 'rm -rf "$scratch"' EXIT
sips -s format jpeg -s formatOptions best Icon/LabelPrint.svg --out "$scratch/icon.jpg" >/dev/null
sips -s format png "$scratch/icon.jpg" --out "$icon/LabelPrint.png" >/dev/null
