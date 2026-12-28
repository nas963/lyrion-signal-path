#!/usr/bin/env bash
# Copies src/SignalPath into the Lyrion Plugins folder on .202 (no sudo).
# The folder is made once: sudo install -d -o audio -g nogroup -m 755 /var/lib/squeezeboxserver/Plugins/SignalPath
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
DEST=/var/lib/squeezeboxserver/Plugins/SignalPath
SSH=(ssh -o BatchMode=yes -o HostName=192.168.1.202 -o User=audio lyrion)
"${SSH[@]}" "test -w '$DEST' || { echo 'once: sudo install -d -o audio -g nogroup -m 755 $DEST' >&2; exit 1; }; rm -rf '$DEST'/*"
tar -C "$ROOT/src/SignalPath" -cf - . | "${SSH[@]}" "tar -C '$DEST' -xf - && chmod -R a+rX '$DEST'"
echo "deploy ok: $DEST"
