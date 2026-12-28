#!/bin/bash
# Opens several copies on this computer, already in one lobby: ./play_local.sh 3
# Press Start in the first window. Use headphones; only the focused window
# hears your V key. Press 0 then 2 in a window to send a tone instead of your mic.
cd "$(dirname "$0")" || exit 1
[ -f .godot/global_script_class_cache.cfg ] || godot --headless --import >/dev/null 2>&1   # first run
N=${1:-2}; (( N > 4 )) && N=4
trap 'kill $(jobs -p) 2>/dev/null' EXIT
godot --path . $GODOT_ARGS -- --host --name=Host --slot=0 & sleep 2
for ((i = 1; i < N; i++)); do
  godot --path . $GODOT_ARGS -- --join=127.0.0.1 --name="Player $((i + 1))" --slot=$i &
done
wait
