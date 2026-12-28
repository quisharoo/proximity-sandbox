#!/bin/bash
# Runs real copies of the game against each other, headless.
#   tests/smoke.sh                     clean network
#   tests/smoke.sh --lag=0.08 --loss=0.02
#   tests/smoke.sh --soak=300          4 players wander, talk and throw for 300 s
cd "$(dirname "$0")/.." || exit 1
[ -f .godot/global_script_class_cache.cfg ] || godot --headless --import >/dev/null 2>&1   # first run
PORT=$((25000 + RANDOM % 5000))
LOGS=$(mktemp -d)
PIDS=()
bot() { # role connection extra...
  local role=$1 link=$2; shift 2
  godot --headless --path . -- --test="$role" --name="$role" --port=$PORT "$link" "$@" >"$LOGS/$role.log" 2>&1 &
  PIDS+=($!)
}
trap 'kill "${PIDS[@]}" 2>/dev/null' EXIT
bot host --host "$@"; HOST=$!; sleep 1.5
bot talker --join=127.0.0.1 "$@"; sleep 0.7       # join order fixes the slots
bot thrower --join=127.0.0.1 "$@"; sleep 0.7
bot cheat --join=127.0.0.1 "$@"
if [[ "$*" != *--soak* ]]; then
  sleep 1.2; bot fifth --join=127.0.0.1
  sleep 9; bot late --join=127.0.0.1
  sleep 28; bot spare --join=127.0.0.1 "$@"       # takes the crashed player's place
fi
wait $HOST; sleep 6
grep -hE '^(CHECK|BALL|SOAK|POS)' "$LOGS"/*.log
grep -HE 'ERROR|WARNING|Parse Error|^ +at:' "$LOGS"/*.log | head -40
echo "logs: $LOGS"
FAILS=$(cat "$LOGS"/*.log | grep -cE '^CHECK FAIL|SCRIPT ERROR')
OKS=$(cat "$LOGS"/*.log | grep -c '^CHECK ok')
echo "$OKS ok, $FAILS failed"
[[ $FAILS == 0 && $OKS -gt 0 ]]
