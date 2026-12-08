#!/bin/sh
# Renders the app icon from the SVG sources into the asset catalog. Needs rsvg-convert (brew install librsvg).
set -e
cd "$(dirname "$0")"
SET=../../App/Assets.xcassets/AppIcon.appiconset
mkdir -p "$SET"
# iOS: one opaque 1024 master (iOS rounds the corners itself)
rsvg-convert -w 1024 -b '#26385A' libri-icon-ios.svg -o "$SET/ios-1024.png"
# macOS: the rounded-square artwork at every size
for px in 16 32 64 128 256 512 1024; do
  rsvg-convert -w $px libri-icon-macos.svg -o "$SET/mac-$px.png"
done
cp libri-icon-macos.svg libri-icon-preview.svg 2>/dev/null || true
rsvg-convert -w 1024 libri-icon-macos.svg -o libri-icon-1024.png
