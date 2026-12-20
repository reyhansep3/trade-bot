#!/bin/zsh
set -e
cd "${0:A:h}"
python3 backend/main.py &
bot_backend_pid=$!
trap 'kill "$bot_backend_pid" 2>/dev/null || true' EXIT INT TERM
flutter run -d macos
