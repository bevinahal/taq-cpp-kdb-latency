#!/usr/bin/env bash
set -euo pipefail

# --- Configuration ---
BASE_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
LOG_DIR="${BASE_DIR}/logs"
PID_DIR="${BASE_DIR}/pids"
TPLOG_DIR="/mnt/tplog"

# Core pinning (leaves CPUs 4-7 free for monitor.sh)
TP_CORE="3"
RDB_CORE="0"
LOGGER_CORE="5"   # Move monitor.sh to 6-7 if you want strict isolation

# Ports
TP_PORT="5010"
RDB_PORT="5011"
LOGGER_PORT="5012"

# Scripts (adjust paths/names if needed)
TP_SCRIPT="${BASE_DIR}/q/tick.q"
RDB_SCRIPT="${BASE_DIR}/q/rdb.q"
LOGGER_SCRIPT="${BASE_DIR}/q/logger.q"

Q_BIN="${Q_BIN:-q}"

mkdir -p "$LOG_DIR" "$PID_DIR" "$TPLOG_DIR"
ulimit -n 65536

is_running() {
    local pidfile="$1"
    [[ -f "$pidfile" ]] && kill -0 "$(cat "$pidfile")" 2>/dev/null
}

start_proc() {
    local name="$1"
    local core="$2"
    local cmd="$3"
    local pidfile="${PID_DIR}/${name}.pid"
    local logfile="${LOG_DIR}/${name}.log"

    if is_running "$pidfile"; then
        echo "[SKIP] $name is already running (PID $(cat "$pidfile"))"
        return 0
    fi

    echo "[START] $name on CPU $core..."
    nohup taskset -c "$core" bash -c "exec $cmd" > "$logfile" 2>&1 &
    local pid=$!
    echo "$pid" > "$pidfile"
    sleep 1

    if is_running "$pidfile"; then
        echo "[OK] $name started (PID $pid) -> $logfile"
    else
        echo "[FAIL] $name exited immediately. Last lines of $logfile:"
        tail -n 10 "$logfile" || true
        exit 1
    fi
}

stop_proc() {
    local name="$1"
    local pidfile="${PID_DIR}/${name}.pid"

    if ! is_running "$pidfile"; then
        echo "[SKIP] $name is not running"
        rm -f "$pidfile"
        return 0
    fi

    local pid
    pid="$(cat "$pidfile")"
    echo "[STOP] $name (PID $pid)..."
    kill "$pid" 2>/dev/null || true

    for _ in $(seq 1 10); do
        if ! kill -0 "$pid" 2>/dev/null; then
            rm -f "$pidfile"
            echo "[OK] $name stopped"
            return 0
        fi
        sleep 0.5
    done

    echo "[WARN] $name did not exit cleanly; sending SIGKILL..."
    kill -9 "$pid" 2>/dev/null || true
    rm -f "$pidfile"
}

status_proc() {
    local name="$1"
    local port="$2"
    local pidfile="${PID_DIR}/${name}.pid"

    if is_running "$pidfile"; then
        echo "[UP]   $name (PID $(cat "$pidfile"), port $port)"
    else
        echo "[DOWN] $name (port $port)"
    fi
}

start_all() {
    # Clean start order: Primary TP -> Chained Async Logger -> RDB
    start_proc "tp"     "$TP_CORE"     "$Q_BIN $TP_SCRIPT -p $TP_PORT"
    sleep 1
    start_proc "logger" "$LOGGER_CORE" "$Q_BIN $LOGGER_SCRIPT -p $LOGGER_PORT"
    sleep 1
    start_proc "rdb"    "$RDB_CORE"    "$Q_BIN $RDB_SCRIPT -p $RDB_PORT"
}

stop_all() {
    # Stop in reverse order so subscribers disconnect cleanly
    stop_proc "rdb"
    stop_proc "logger"
    stop_proc "tp"
}

status_all() {
    echo "=== Pipeline Status ==="
    status_proc "tp"     "$TP_PORT"
    status_proc "logger" "$LOGGER_PORT"
    status_proc "rdb"    "$RDB_PORT"
    echo ""
    echo "=== Listening Sockets ==="
    ss -tlnpx | grep -E "($TP_PORT|$RDB_PORT|$LOGGER_PORT)" || true
}

case "${1:-status}" in
    start)   start_all ;;
    stop)    stop_all ;;
    restart) stop_all; sleep 1; start_all ;;
    status)  status_all ;;
    *)
        echo "Usage: $0 {start|stop|restart|status}"
        exit 1
        ;;
esac
