#!/bin/sh
# Start E&C Note on Linux: sh start.sh
cd "$(dirname "$0")" || exit 1
command -v python3 >/dev/null || { echo "Install python3 first, for example: sudo apt install python3"; exit 1; }
exec python3 telenote.py
