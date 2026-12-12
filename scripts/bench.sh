#!/bin/sh
# Performance regression check (`make bench`). Runs the headless benchmark of the release build on
# a generated file several times, takes the median per step and compares it with a baseline that
# is kept per machine in .build/bench/baseline.txt (timings are not comparable across Macs).
#   scripts/bench.sh BINARY [ROWS]      compare (first run writes the baseline)
#   BENCH_SAVE=1 scripts/bench.sh ...   write a new baseline
# Fails if a step is more than BENCH_TOLERANCE percent (default 10) slower than the baseline.
set -e
BIN=$1
ROWS=${2:-${BENCH_ROWS:-2000000}}
RUNS=${BENCH_RUNS:-5}
TOL=${BENCH_TOLERANCE:-10}
DIR=.build/bench
mkdir -p "$DIR"
DATA="$DIR/bench-$ROWS.csv"
[ -f "$DATA" ] || { echo "Generating $ROWS rows …"; scripts/make-bench-csv.sh "$ROWS" "$DATA"; }

RAW="$DIR/runs.txt"
: > "$RAW"
for i in $(seq "$RUNS"); do
    CSVANDME_CONVERT="$DATA" CSVANDME_BENCH=1 "$BIN" | sed -E 's/ \(.*\)//' >> "$RAW"
done
# step → median seconds
CUR="$DIR/current.txt"
awk -F': ' '{ gsub(/ s$/, "", $2); v[$1] = v[$1] " " $2 } END {
    for (k in v) { n = split(v[k], a, " "); for (i = 1; i <= n; i++) for (j = i + 1; j <= n; j++) if (a[j] < a[i]) { t = a[i]; a[i] = a[j]; a[j] = t }
                   printf "%s: %.2f\n", k, a[int((n + 1) / 2)] } }' "$RAW" | sort > "$CUR"

BASE="$DIR/baseline-$ROWS.txt"
if [ -n "$BENCH_SAVE" ] || [ ! -f "$BASE" ]; then
    cp "$CUR" "$BASE"
    echo "Baseline written ($BASE):"; cat "$BASE"
    exit 0
fi
echo "Median of $RUNS runs, $ROWS rows (baseline → now):"
awk -F': ' -v tol="$TOL" 'NR == FNR { b[$1] = $2; next } {
    base = b[$1]; d = (base > 0.05) ? ($2 - base) / base * 100 : 0
    flag = (d > tol && $2 - base > 0.05) ? "  ← slower" : ""
    if (flag != "") bad = 1
    printf "  %-28s %6.2f s → %6.2f s  (%+.0f %%)%s\n", $1, base, $2, d, flag
} END { exit bad }' "$BASE" "$CUR" || { echo "Regression above $TOL %."; exit 1; }
