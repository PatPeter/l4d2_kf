#!/usr/bin/env bash
# Compile l4d2_kf_perks (and its add-on plugins) and push them to the L4D2 server.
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
PLUGINS=("l4d2_kf_perks" "l4d2_kf_loadouts" "l4d2_kf_bonuses" "l4d2_kf_doors")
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
echo "==> Compiling with $(basename "$SPCOMP")"
for P in "${PLUGINS[@]}"; do
	OUT="$PROJECT_SM/plugins/$P.smx"
	LOG="$("$SPCOMP" "$PROJECT_SM/scripting/$P.sp" \
		-i"$PROJECT_SM/scripting/include" \
		-i"$SERVER_SM/scripting/include" \
		-o"$OUT" 2>&1)" || { echo "$LOG" >&2; echo "==> Compile of $P FAILED" >&2; exit 1; }
	echo "$LOG" | grep -iE "warning|error" || true
	echo "==> Built $OUT"
done

[[ "$PUSH" -eq 1 ]] || exit 0

# --- Push ---
echo "==> Pushing to $SERVER_SM"
for P in "${PLUGINS[@]}"; do
	install -m 644 "$PROJECT_SM/plugins/$P.smx" "$SERVER_SM/plugins/$P.smx"
	echo "    plugins/$P.smx"
done

install -m 644 "$PROJECT_SM/scripting/include/$PLUGIN.inc" "$SERVER_SM/scripting/include/$PLUGIN.inc"
echo "    scripting/include/$PLUGIN.inc"

CFG="$SERVER_SM/configs/kf_perks.cfg"
if [[ ! -f "$CFG" || "$FORCE_CONFIG" -eq 1 ]]; then
	install -m 644 "$PROJECT_SM/configs/kf_perks.cfg" "$CFG"
	echo "    configs/kf_perks.cfg"
else
	echo "    configs/kf_perks.cfg kept (server copy exists; use --force-config to overwrite)"
fi

echo "==> Done. On the server: sm plugins reload $PLUGIN / l4d2_kf_loadouts / l4d2_kf_bonuses / l4d2_kf_doors (or change map)."
