#!/bin/bash
# Double-click to start E&C Note on a Mac.
cd "$(dirname "$0")" || exit 1
command -v python3 >/dev/null || { echo "Install Python from python.org, then try again."; read -r; exit 1; }
if xcode-select -p >/dev/null 2>&1; then
  if [ ! -x bar/telenote-bar ] || [ -n "$(find bar -name '*.swift' -newer bar/telenote-bar)" ]; then
    echo "Building the bar (first time only)..."
    swiftc -O bar/*.swift -o bar/telenote-bar && strip -x bar/telenote-bar
  fi
fi
# caffeinate keeps the Mac from sleeping on its own while E&C Note runs.
caffeinate -i python3 telenote.py
