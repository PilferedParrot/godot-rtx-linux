#!/bin/bash
# run_checks.sh <godot binary> [log folder]: every run of the particles_mv check, one line each; exits 1 if any failed,
# 2 when the binary is not an executable file or the log folder cannot be made or written.
# Run from the repository root. GODOT_LAUNCH (a command put before the binary) and GODOT_ARGS (engine arguments for
# every run) adapt it to the machine. A run fails unless its log has exactly one "PT-CHECK particles_mv" line with
# verdict=PASS and the process exited 0, and on any "ERROR:", "USER ERROR:", "SCRIPT ERROR:" or leaked-object line. A
# traced run also fails without the path tracer's "RT pipeline [" log line. On this 4.6.3 line Mobile logs an older render
# graph error, "Command can't have itself as a dependency." (upstream godotengine/godot#120555, not in 4.6), on the
# public head as well: it is not counted as an engine error and is reported as OLDER-RDG=<count>.
B=$1
OUT=${2:-${TMPDIR:-/tmp}/particles-mv-checks}
[ -f "$B" ] && [ -x "$B" ] || { echo "usage: $0 <godot binary> [log folder]" >&2; exit 2; }
mkdir -p "$OUT" && [ -w "$OUT" ] || { echo "cannot write the log folder $OUT" >&2; exit 2; }
FAILED=0
run() { # name, engine args..., --, harness args
	local n=$1
	shift
	# shellcheck disable=SC2086 # GODOT_LAUNCH and GODOT_ARGS are word lists.
	out=$($GODOT_LAUNCH "$B" --path misc/pathtracing_checks/particles_mv $GODOT_ARGS --disable-vsync --audio-driver Dummy --fixed-fps 60 "$@" 2>&1)
	local rc=$? extra=""
	[ "$rc" != 0 ] && extra=" EXIT-CODE=$rc"
	echo "$out" >"$OUT/$n.log" || { rc=1; extra="$extra LOG-NOT-WRITTEN"; }
	local line nlines
	line=$(echo "$out" | grep '^PT-CHECK particles_mv ')
	nlines=$(echo "$out" | grep -c '^PT-CHECK particles_mv ')
	if [ "$nlines" != 1 ]; then
		rc=1
		extra="$extra PT-CHECK-LINES=$nlines"
	elif ! echo "$line" | grep -q 'verdict=PASS$'; then
		rc=1
	fi
	local errs rdg
	rdg=$(echo "$out" | grep -c "^ERROR: Command can't have itself as a dependency\.$")
	[ "$rdg" != 0 ] && extra="$extra OLDER-RDG=$rdg"
	errs=$(echo "$out" | grep -v "^ERROR: Command can't have itself as a dependency\.$" | grep -c '^ERROR:\|^USER ERROR:\|^SCRIPT ERROR:\|[Ll]eaked')
	[ "$errs" != 0 ] && { rc=1; extra="$extra ENGINE-ERRORS=$errs"; }
	if [[ $n == *traced* ]] && ! echo "$out" | grep -q '^RT pipeline \['; then
		rc=1
		extra="$extra NO-RT-PIPELINE"
	fi
	[ "$rc" != 0 ] && FAILED=1
	echo "$n rc=$rc$extra ${line#PT-CHECK particles_mv }"
}
F=(--rendering-method forward_plus -- --expect=forward_plus)
M=(--rendering-method mobile -- --expect=mobile)
run realloc-forward "${F[@]}" --case=realloc --velocity
run realloc-mobile "${M[@]}" --case=realloc
run realloc-traced "${F[@]}" --case=realloc --traced
run realloc-mobile-late "${M[@]}" --case=realloc --late
run trail-forward "${F[@]}" --case=trail
run trail-forward-mv "${F[@]}" --case=trail --mv
run trail-forward-velocity "${F[@]}" --case=trail --velocity
run trail-forward-realloc "${F[@]}" --case=trail --mv --realloc
run trail-mobile "${M[@]}" --case=trail
run trail-mobile-mv "${M[@]}" --case=trail --mv
run trail-traced-mv "${F[@]}" --case=trail --mv --traced
run viewdepth-forward "${F[@]}" --case=viewdepth
run viewdepth-mobile "${M[@]}" --case=viewdepth
run presim-forward "${F[@]}" --case=presim
run presim-mobile "${M[@]}" --case=presim
run presim-forward-first "${F[@]}" --case=presim --first
run presim-mobile-first "${M[@]}" --case=presim --first
run canvas-forward "${F[@]}" --case=canvas
run canvas-mobile "${M[@]}" --case=canvas
exit $FAILED
