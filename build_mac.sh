#!/bin/bash
# Makes build/ProximitySandbox.zip, a Mac app you can send to a friend.
cd "$(dirname "$0")" || exit 1
mkdir -p build && rm -f build/ProximitySandbox.zip
godot --headless --import >/dev/null 2>&1
godot --headless --export-release macOS build/ProximitySandbox.zip || exit 1
ls -lh build/ProximitySandbox.zip
