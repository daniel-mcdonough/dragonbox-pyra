#!/bin/bash
# Runs bmeasure.py for Falkon (software-mode env) and Firefox ESR: cold, two warm, local copy.
# Moves both browsers' profiles aside first and back at the end. Copy bmeasure.py to ~ beside it.
set -u
mkdir -p /tmp/r151; cd /tmp/r151 || exit 1
LIVE=https://en.wikipedia.org/wiki/OMAP
[ -d local ] || { mkdir local; (cd local && wget -q -p -k -E "$LIVE"); }
LOCAL="file://$(find /tmp/r151/local -name 'OMAP*.html' | head -1)"
du -sk local
FALK=(env QT_XCB_GL_INTEGRATION=none QT_QUICK_BACKEND=software QTWEBENGINE_CHROMIUM_FLAGS=--disable-gpu falkon)
FF=(firefox-esr)
stamp=$(date +%s)
for d in ~/.config/falkon ~/.cache/falkon ~/.local/share/falkon ~/.mozilla ~/.config/mozilla ~/.cache/mozilla; do
  [ -e "$d" ] && mv "$d" "$d.r151-$stamp"
done
cold() { sync; echo 3 | sudo tee /proc/sys/vm/drop_caches >/dev/null; sleep 5; }
run() { python3 ~/bmeasure.py "$@"; sleep 8; }
cold; run falkon-cold-live 'falkon|QtWebEngine' "$LIVE" -- "${FALK[@]}"
run falkon-warm1-live 'falkon|QtWebEngine' "$LIVE" -- "${FALK[@]}"
run falkon-warm2-live 'falkon|QtWebEngine' "$LIVE" -- "${FALK[@]}"
run falkon-warm-local 'falkon|QtWebEngine' "$LOCAL" -- "${FALK[@]}"
cold; run ff-cold-live 'firefox|Web Content|WebExtensions|Isolated|RDD|Socket|Privileged|Utility' "$LIVE" -- "${FF[@]}"
run ff-warm1-live 'firefox|Web Content|WebExtensions|Isolated|RDD|Socket|Privileged|Utility' "$LIVE" -- "${FF[@]}"
run ff-warm2-live 'firefox|Web Content|WebExtensions|Isolated|RDD|Socket|Privileged|Utility' "$LIVE" -- "${FF[@]}"
run ff-warm-local 'firefox|Web Content|WebExtensions|Isolated|RDD|Socket|Privileged|Utility' "$LOCAL" -- "${FF[@]}"
# plain falkon, no env, for the record
run falkon-plain 'falkon|QtWebEngine' "$LIVE" -- falkon
mkdir -p r151-profiles
for d in ~/.config/falkon ~/.cache/falkon ~/.local/share/falkon ~/.mozilla ~/.config/mozilla ~/.cache/mozilla; do
  [ -e "$d" ] && mv "$d" "r151-profiles/$(echo "$d" | tr / _)"
  [ -e "$d.r151-$stamp" ] && mv "$d.r151-$stamp" "$d"
done
echo DONE
