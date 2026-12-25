#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."
run="${1:?Pass the simulator review directory}"
app="$run/Pulse.app"
shift
test -f "$run/.ui-review.json"
skill="$HOME/.codex/skills/ios-development"
runner="$(python3 "$skill/scripts/build-ui-runner.py" --app "$app" --output "$run" UITests/*.swift)"
x86sim --phone pro test --app "$app" --ui-test-runner "$runner" \
    --test-language zh-Hans --test-region CN --out "$run/results" --no-screen-recording "$@"
