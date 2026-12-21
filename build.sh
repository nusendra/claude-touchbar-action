#!/bin/sh
# Builds with Xcode's toolchain; unsets SDKROOT so a Nix shell's SDK does not get in the way.
cd "$(dirname "$0")" && env -u SDKROOT DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer \
  /usr/bin/xcrun swiftc -O touchbar-approve.swift -o touchbar-approve && install -m 755 touchbar-approve ~/.local/bin/touchbar-approve
