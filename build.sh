#!/usr/bin/env bash
# Compile l4d2_kf_perks and push it to the L4D2 server.
#
# Usage: ./build.sh [--no-push] [--force-config]
#   --no-push       Only compile into addons/sourcemod/plugins/.
#   --force-config  Overwrite the server's configs/kf_perks.cfg (by default it's
#                   only copied if the server doesn't have one yet, so tuned
#                   thresholds aren't lost).
#
# Override the server location with SERVER_SM=/path/to/addons/sourcemod.
set -euo pipefail

PLUGIN="l4d2_kf_perks"
PROJECT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PROJECT_SM="$PROJECT_DIR/addons/sourcemod"
SERVER_SM="${SERVER_SM:-$HOME/left4dead2/left4dead2/addons/sourcemod}"
SERVER_ROOT="$(cd "$SERVER_SM/../../.." && pwd)"

PUSH=1
FORCE_CONFIG=0
for arg in "$@"; do
	case "$arg" in
		--no-push) PUSH=0 ;;
		--force-config) FORCE_CONFIG=1 ;;
		-h|--help) sed -n '2,10p' "$0" | sed 's/^# \{0,1\}//'; exit 0 ;;
		*) echo "Unknown option: $arg" >&2; exit 1 ;;
	esac
done

# Use the compiler that matches the server's architecture.
if file -L "$SERVER_ROOT/srcds_linux" 2>/dev/null | grep -q "64-bit"; then
	SPCOMP="$SERVER_SM/scripting/spcomp64"
else
	SPCOMP="$SERVER_SM/scripting/spcomp"
fi
[[ -x "$SPCOMP" ]] || { echo "Compiler not found: $SPCOMP" >&2; exit 1; }

# --- Compile ---
mkdir -p "$PROJECT_SM/plugins"
OUT="$PROJECT_SM/plugins/$PLUGIN.smx"
echo "==> Compiling with $(basename "$SPCOMP")"
LOG="$("$SPCOMP" "$PROJECT_SM/scripting/$PLUGIN.sp" \
	-i"$PROJECT_SM/scripting/include" \
	-i"$SERVER_SM/scripting/include" \
	-o"$OUT" 2>&1)" || { echo "$LOG" >&2; echo "==> Compile FAILED" >&2; exit 1; }
echo "$LOG" | grep -iE "warning|error" || true
echo "==> Built $OUT"

[[ "$PUSH" -eq 1 ]] || exit 0

# --- Push ---
echo "==> Pushing to $SERVER_SM"
install -m 644 "$OUT" "$SERVER_SM/plugins/$PLUGIN.smx"
echo "    plugins/$PLUGIN.smx"

install -m 644 "$PROJECT_SM/scripting/include/$PLUGIN.inc" "$SERVER_SM/scripting/include/$PLUGIN.inc"
echo "    scripting/include/$PLUGIN.inc"

CFG="$SERVER_SM/configs/kf_perks.cfg"
if [[ ! -f "$CFG" || "$FORCE_CONFIG" -eq 1 ]]; then
	install -m 644 "$PROJECT_SM/configs/kf_perks.cfg" "$CFG"
	echo "    configs/kf_perks.cfg"
else
	echo "    configs/kf_perks.cfg kept (server copy exists; use --force-config to overwrite)"
fi

echo "==> Done. On the server: sm plugins reload $PLUGIN (or change map)."
