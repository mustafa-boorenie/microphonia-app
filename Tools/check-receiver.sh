#!/bin/bash
# Probe the receiver without sending pairing credentials or changing cursor state.
set -eu
status=$(curl --noproxy '*' --silent --show-error --max-time 5 --output /dev/null --write-out '%{http_code}' -H 'Content-Type: application/json' -d '{}' http://127.0.0.1:8765/flow) || {
  echo 'No local response. Start MicrophoniaMac and check its status banner.' >&2
  exit 1
}
if [[ "$status" != 403 ]]; then
  echo "Unexpected local response (HTTP $status). Check port 8765 before continuing." >&2
  exit 1
fi
echo 'Local service rejected an unpaired request as expected (403).'
if command -v tailscale >/dev/null; then
  tailscale serve status
elif [[ -x /Applications/Tailscale.app/Contents/MacOS/Tailscale ]]; then
  /Applications/Tailscale.app/Contents/MacOS/Tailscale serve status
else
  echo 'Tailscale CLI unavailable. Check your Mac installation.'
fi
