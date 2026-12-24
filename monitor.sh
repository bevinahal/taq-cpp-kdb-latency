#!/usr/bin/env bash
set -euo pipefail

OUT_DIR="${1:-./mon_$(date -u +%Y%m%d_%H%M%S)}"
INTERVAL=1
MON_CORES="6-7"   # Keep monitoring off hot cores (0-3)

mkdir -p "$OUT_DIR"

cleanup() {
    echo ""
    echo "[monitor] Stopping collectors..."
    kill "${PIDS[@]}" 2>/dev/null || true
    wait "${PIDS[@]}" 2>/dev/null || true
    echo "[monitor] Saved logs to: $OUT_DIR"
}
trap cleanup INT TERM EXIT

# Snapshot system state at start
{
    echo "=== Start (UTC): $(date -u +%Y-%m-%dT%H:%M:%SZ) ==="
    echo "--- Memory ---"
    free -h
    echo "--- Mounts (/dev/shm, /mnt/taq, /mnt/tplog) ---"
    df -h /dev/shm /mnt/taq /mnt/tplog 2>/dev/null || true
    echo "--- Block Devices ---"
    lsblk -o NAME,SIZE,TYPE,MOUNTPOINT
    echo "--- Dirty / THP Settings ---"
    sysctl vm.dirty_background_bytes vm.dirty_bytes 2>/dev/null || true
    cat /sys/kernel/mm/transparent_hugepage/enabled 2>/dev/null || true
} > "$OUT_DIR/env_start.txt"

PIDS=()

# 1. Disk I/O (per-device in MB/s with timestamps)
taskset -c "$MON_CORES" iostat -xzmt "$INTERVAL" > "$OUT_DIR/iostat.log" 2>&1 &
PIDS+=($!)

# 2. CPU, blocked procs (b), free/cache, swap, bi/bo
taskset -c "$MON_CORES" vmstat -t "$INTERVAL" > "$OUT_DIR/vmstat.log" 2>&1 &
PIDS+=($!)

# 3. Per-thread CPU & context switches for q and fh_uds_tq
taskset -c "$MON_CORES" pidstat -t -u -w -C "q|fh_uds_tq" "$INTERVAL" > "$OUT_DIR/pidstat.log" 2>&1 &
PIDS+=($!)

# 4. Dirty & Writeback memory (CSV: ts,dirty_kb,writeback_kb)
(
    echo "ts,dirty_kb,writeback_kb"
    while true; do
        ts=$(date -u +%Y-%m-%dT%H:%M:%S.%3NZ)
        read -r dirty wb < <(awk '/^Dirty:/{d=$2} /^Writeback:/{w=$2} END{print d, w}' /proc/meminfo)
        echo "${ts},${dirty},${wb}"
        sleep "$INTERVAL"
    done
) > "$OUT_DIR/meminfo_dirty.csv" &
PIDS+=($!)

# 5. Unix Domain Socket queue depth (@/tmp/kx.5010 & @/tmp/kx.5011)
(
    while true; do
        echo "=== $(date -u +%Y-%m-%dT%H:%M:%S.%3NZ) ==="
        ss -xlnp | grep -E "kx\.(5010|5011)" || true
        sleep "$INTERVAL"
    done
) > "$OUT_DIR/ss_uds.log" &
PIDS+=($!)

echo "[monitor] Recording to $OUT_DIR (pinned to CPUs $MON_CORES). Press Ctrl+C to stop."
wait
