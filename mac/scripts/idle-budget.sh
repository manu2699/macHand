#!/bin/sh
# Measures the Idle budget of docs/decisions/008-background-mode.md for the running MacHands:
#   CPU <= 0.2 % average, memory <= 60 MB, idle wakeups <= 5 per second.
#
# Usage: scripts/idle-budget.sh [minutes=10] [pid]      (pid defaults to the running AndMacApp)
#
# Samples `top -l` (%CPU, MEM, IDLEW) every INTERVAL seconds (default 5), then prints the figures against the budgets:
#   CPU      average of the samples (the first one is dropped: it reports CPU since the process began)
#   MEM      average of top's MEM, the physical footprint (what Activity Monitor calls Memory). `ps` RSS is shown
#            too but counts shared system libraries, so it is not judged.
#   IDLEW    top reports a running total of idle wakeups, so the rate is (last - first) / elapsed time.
# Close the MacHands window and wait for it to settle to Idle (30 s) before starting; the phone must be connected.
set -eu
minutes=${1:-10}
pid=${2:-$(pgrep -x AndMacApp | head -1)}
interval=${INTERVAL:-5}
[ -n "$pid" ] || { echo "MacHands is not running" >&2; exit 2; }
samples=$((minutes * 60 / interval))
[ "$samples" -ge 1 ] || samples=1

echo "pid $pid, $minutes min, every ${interval}s ($samples samples)"
rss_file=$(mktemp)
trap 'rm -f "$rss_file"' EXIT
# RSS alongside, once per interval, in the background until top finishes.
( i=0; while [ $i -le "$samples" ]; do ps -o rss= -p "$pid" >> "$rss_file" 2>/dev/null || true; sleep "$interval"; i=$((i+1)); done ) &
sampler=$!

top -l $((samples + 1)) -s "$interval" -pid "$pid" -stats pid,cpu,mem,idlew |
awk -v pid="$pid" -v iv="$interval" '
    function mb(s,   n, u) {            # "42M", "512K", "1G", "812B" -> megabytes
        n = s + 0; u = substr(s, length(s), 1)
        if (u == "K") return n / 1024
        if (u == "G") return n * 1024
        if (u == "B") return n / 1048576
        return n
    }
    $1 == pid { seen++; if (seen == 1) next; n++; cpu += $2; mem += mb($3); wk = $4 + 0; if (n == 1) w0 = wk; if ($2 > maxcpu) maxcpu = $2 }
    END {
        if (n == 0) { print "no samples (is the pid right?)"; exit 2 }
        rate = n > 1 ? (wk - w0) / ((n - 1) * iv) : 0
        printf "top: samples=%d  CPU avg=%.2f%% (max %.1f%%)  MEM avg=%.1f MB  idle wakeups %.2f/s\n", n, cpu / n, maxcpu, mem / n, rate
        printf "AVG_CPU=%.3f\nAVG_MEM=%.2f\nAVG_IDLEW=%.3f\n", cpu / n, mem / n, rate > "/dev/stderr"
    }' 2> "$rss_file.top" || true
kill "$sampler" 2>/dev/null || true; wait "$sampler" 2>/dev/null || true

rss_avg=$(awk '{ s += $1; n++ } END { if (n) printf "%.1f", s / n / 1024 }' "$rss_file")
rss_max=$(awk '$1 > m { m = $1 } END { printf "%.1f", m / 1024 }' "$rss_file")
cpu=$(sed -n 's/^AVG_CPU=//p' "$rss_file.top"); mem=$(sed -n 's/^AVG_MEM=//p' "$rss_file.top"); wk=$(sed -n 's/^AVG_IDLEW=//p' "$rss_file.top")
rm -f "$rss_file.top"
echo "ps : RSS avg=${rss_avg} MB (max ${rss_max} MB), shared libraries included, not judged"
echo
verdict() { awk -v v="$1" -v b="$2" 'BEGIN { exit !(v <= b) }' && echo ok || echo OVER; }
printf '%-14s %10s %10s  %s\n' metric measured budget verdict
printf '%-14s %10s %10s  %s\n' "CPU %"        "$cpu"     0.2  "$(verdict "$cpu" 0.2)"
printf '%-14s %10s %10s  %s\n' "MEM MB"       "$mem"     60   "$(verdict "$mem" 60)"
printf '%-14s %10s %10s  %s\n' "wakeups/s"    "$wk"      5    "$(verdict "$wk" 5)"
awk -v c="$cpu" -v r="$mem" -v w="$wk" 'BEGIN { exit !(c <= 0.2 && r <= 60 && w <= 5) }'
