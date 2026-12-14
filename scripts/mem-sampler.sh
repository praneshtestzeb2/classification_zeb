#!/usr/bin/env bash
# Samples memory (RSS) of the PSE proxy while the build runs.
#   scripts/mem-sampler.sh start   -> starts a background sampler (every ${MEM_SAMPLE_SECS:-2}s)
#   scripts/mem-sampler.sh stop    -> stops it and prints peak/avg per process
# Uses /proc directly so it works on slim images without procps.
# If a docker container whose name contains "pse" exists (Jenkins / GitHub sidecar), it is sampled too.
set -u
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
OUT="$ROOT/results/mem-samples.csv"
PIDF="/tmp/ir-mem-sampler.pid"
PATTERN="${MEM_PROCESS_PATTERN:-pse|invisirisk|mitm|squid}"
mkdir -p "$ROOT/results"

sample_once() {
  local ts; ts=$(date -u +%FT%TZ)
  for d in /proc/[0-9]*; do
    [ -r "$d/cmdline" ] || continue
    local cmd; cmd=$(tr '\0' ' ' < "$d/cmdline" 2>/dev/null | cut -c1-120)
    [ -n "$cmd" ] || continue
    echo "$cmd" | grep -Eiq "$PATTERN" || continue
    echo "$cmd" | grep -q "mem-sampler" && continue
    local rss; rss=$(awk '/VmRSS/{print $2}' "$d/status" 2>/dev/null)
    [ -n "$rss" ] && printf '%s,proc,%s,"%s",%s\n' "$ts" "${d#/proc/}" "${cmd//\"/}" "$rss"
  done
  if command -v docker >/dev/null 2>&1; then
    docker ps --format '{{.Names}}' 2>/dev/null | grep -Ei 'pse' | while read -r c; do
      local mem; mem=$(docker stats --no-stream --format '{{.MemUsage}}' "$c" 2>/dev/null | awk '{print $1}')
      # convert e.g. 123.4MiB / 1.2GiB to KiB
      local kb; kb=$(echo "$mem" | awk '/GiB/{sub("GiB","");printf "%d",$1*1048576;next}/MiB/{sub("MiB","");printf "%d",$1*1024;next}/KiB/{sub("KiB","");printf "%d",$1;next}{print 0}')
      printf '%s,docker,%s,"%s",%s\n' "$ts" "$c" "$c" "$kb"
    done
  fi
}

case "${1:-}" in
  start)
    echo "timestamp,source,pid_or_container,command,rss_kb" > "$OUT"
    ( while true; do sample_once >> "$OUT"; sleep "${MEM_SAMPLE_SECS:-2}"; done ) &
    echo $! > "$PIDF"
    echo "mem-sampler started (pid $(cat "$PIDF")), writing $OUT"
    ;;
  stop)
    [ -f "$PIDF" ] && kill "$(cat "$PIDF")" 2>/dev/null; rm -f "$PIDF"
    sample_once >> "$OUT"
    echo "=== PSE memory summary (RSS) ==="
    awk -F, 'NR>1 {k=$3" "$4; if($5>max[k])max[k]=$5; sum[k]+=$5; n[k]++}
      END { if (length(n)==0) {print "no matching processes found (pattern may need MEM_PROCESS_PATTERN)"; exit}
            for (k in n) printf "peak %8.1f MiB | avg %8.1f MiB | samples %4d | %s\n", max[k]/1024, sum[k]/n[k]/1024, n[k], k }' "$OUT" \
      | tee "$ROOT/results/mem-summary.txt"
    ;;
  *) echo "usage: $0 start|stop" >&2; exit 2 ;;
esac
