#!/usr/bin/env bash
set -euo pipefail

OUT="logs/run_$(date +%Y%m%d_%H%M%S)"
mkdir -p "$OUT"
echo "[INFO] Capturing stats to $OUT (Ctrl+C to stop)"

# Trap Ctrl+C to cleanly kill all background collectors
cleanup() {
  echo -e "\n[INFO] Stopping collectors..."
  kill $(jobs -p) 2>/dev/null || true
  wait 2>/dev/null || true
  echo "[INFO] Logs saved in $OUT"
}
trap cleanup EXIT INT TERM

# 1. Dirty page writeback & RAM pressure (every 1s)
(
  while true; do
    ts=$(date -u +%Y-%m-%dT%H:%M:%S.%3NZ)
    dirty=$(awk '/^Dirty:/ {print $2}' /proc/meminfo)
    wb=$(awk '/^Writeback:/ {print $2}' /proc/meminfo)
    echo "$ts,$dirty,$wb"
    sleep 1
  done
) > "$OUT/meminfo_dirty.csv" &

# 2. Disk IOPS, throughput, %util, and w_await (every 1s)
iostat -xzt 1 > "$OUT/iostat.log" &

# 3. CPU usage, %steal, and context switches for TP, RDB, and FHs (every 1s)
PIDS=$(pgrep -d, -f "q/tick\.q|q/rdb\.q|fh_uds_tq" || true)
if [ -n "$PIDS" ]; then
  pidstat -u -w -t 1 -p "$PIDS" > "$OUT/pidstat.log" &
else
  echo "[WARN] No TP/RDB/FH processes found at start; skipping pidstat" > "$OUT/pidstat.log"
fi

# 4. System-wide CPU & %steal / run-queue (every 1s)
vmstat -t 1 > "$OUT/vmstat.log" &

# 5. Live UDS socket status snapshot (every 1s)
(
  while true; do
    echo "=== $(date -u +%Y-%m-%dT%H:%M:%S.%3NZ) ==="
    sudo ss -xapn | grep -E "State|pid=($(pgrep -d'|' -f 'q/tick\.q|q/rdb\.q|fh_uds_tq' || echo 0))" || true
    sleep 1
  done
) > "$OUT/ss_uds.log" &

wait
chmod +x monitor.sh
