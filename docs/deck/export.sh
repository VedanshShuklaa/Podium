#!/usr/bin/env sh
# Prints the deck to docs/podium-deck.pdf with headless Chrome: one 16:9 page (1920 x 1080 CSS px) per slide.
# Run from anywhere: sh docs/deck/export.sh   (set CHROME=/path/to/chrome to pick a browser)
set -eu
here=$(cd "$(dirname "$0")" && pwd)
root=$(cd "$here/../.." && pwd)
chrome=${CHROME:-$(command -v google-chrome || command -v chromium || command -v chromium-browser)}

python3 "$here/make_data.py"
"$chrome" --headless=new --disable-gpu --no-pdf-header-footer --virtual-time-budget=8000 \
  --print-to-pdf="$root/docs/podium-deck.pdf" "file://$here/index.html" 2>/dev/null
echo "wrote docs/podium-deck.pdf"
