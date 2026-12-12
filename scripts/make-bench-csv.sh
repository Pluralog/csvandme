#!/bin/sh
# Generates a synthetic CSV for `make bench`: id, name, city, amount (German decimal comma), date,
# free text with commas in quotes. Usage: scripts/make-bench-csv.sh ROWS OUT.csv
set -e
ROWS=${1:-1000000}
OUT=${2:-bench.csv}
awk -v n="$ROWS" 'BEGIN {
  srand(42)
  split("Köln Bonn Berlin München Hamburg Leipzig Dresden Essen Münster Aachen", city, " ")
  split("Müller Schmidt Schneider Fischer Weber Meyer Wagner Becker Schulz Hoffmann", name, " ")
  print "id;name;city;amount;date;note"
  for (i = 1; i <= n; i++) {
    printf "%d;%s;%s;%d,%02d;2026-%02d-%02d;\"note %d; with separator\"\n", i, name[int(rand()*10)+1], city[int(rand()*10)+1], int(rand()*100000), int(rand()*100), int(rand()*12)+1, int(rand()*28)+1, i
  }
}' > "$OUT"
