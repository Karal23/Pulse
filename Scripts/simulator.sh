#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."
run="${1:?Pass the temporary directory printed by ui_evidence.py begin pulse}"
test -f "$run/.ui-review.json"
swift package dump-package >/dev/null
xtool dev build -c debug --triple arm64-apple-ios26.0-simulator
python3 Scripts/check-icons.py xtool/Pulse.app
app="$run/Pulse.app"
mkdir -p "$app"
cp -a xtool/Pulse.app/. "$app/"
python3 - "$app/Info.plist" <<'PY'
from pathlib import Path
import plistlib, sys
path = Path(sys.argv[1])
info = plistlib.loads(path.read_bytes())
info["CFBundleIdentifier"] += ".sim"
path.write_bytes(plistlib.dumps(info))
team = "PULSELOCAL"
identifier = team + "." + info["CFBundleIdentifier"]
(path.parent.parent / "sim.plist").write_bytes(plistlib.dumps({
    "application-identifier": identifier,
    "com.apple.developer.team-identifier": team,
    "keychain-access-groups": [identifier],
}))
PY
ldid -S"$run/sim.plist" "$app/Pulse"
x86sim --phone pro install "$app"
x86sim --phone pro launch --terminate-running-process cc.pulsemonitor.Pulse.sim
x86sim --phone pro wait-for Pulse --timeout 150 > "$run/launch.log"
