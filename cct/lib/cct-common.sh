#!/bin/bash
# Shared functions for 'Claude, Code Thyself' cct scripts
# Source this file: source "$(dirname "$0")/lib/cct-common.sh"

set -euo pipefail

# ============================================================================
# Configuration Defaults
# ============================================================================

# These can be overridden by /etc/claude-code-thyself.conf or environment variables
CCT_HOME="${CLAUDE_CODE_THYSELF_HOME:-/opt/claude-code-thyself}/cct"
STATE_DIR="${CLAUDE_CODE_THYSELF_HOME:-/opt/claude-code-thyself}/state"
LOG_DIR="${CLAUDE_CODE_THYSELF_LOG_DIR:-/var/log/claude-code-thyself}"
HEARTBEAT_FILE="${STATE_DIR}/heartbeat.json"
LOG_FILE="${LOG_DIR}/cct.log"
ALERTS_LOG="${LOG_DIR}/alerts.log"

# Timeouts and thresholds
HEARTBEAT_TIMEOUT="${CLAUDE_CODE_THYSELF_HEARTBEAT_TIMEOUT:-300}"
CHECK_INTERVAL="${CLAUDE_CODE_THYSELF_CHECK_INTERVAL:-30}"
MAX_CONSECUTIVE_FAILURES="${CLAUDE_CODE_THYSELF_MAX_FAILURES:-3}"

# User configuration
AGENT_USER="${CLAUDE_CODE_THYSELF_AGENT_USER:-agent}"
CCT_USER="${CLAUDE_CODE_THYSELF_CCT_USER:-cct}"

# Agent process pattern for pgrep
AGENT_PROCESS_PATTERN="${CLAUDE_CODE_THYSELF_AGENT_PATTERN:-claude-agent-sdk}"

# ============================================================================
# Configuration Loading
# ============================================================================

# Load cct configuration from config file
# Sets up all paths and variables needed by cct scripts
load_cct_config() {
    local config_file=""
    local script_dir
    script_dir="$(cd "$(dirname "${BASH_SOURCE[1]}")" && pwd)"

    # Search order for config file
    if [[ -n "${CLAUDE_CODE_THYSELF_CONFIG:-}" && -f "$CLAUDE_CODE_THYSELF_CONFIG" ]]; then
        config_file="$CLAUDE_CODE_THYSELF_CONFIG"
    elif [[ -f "/etc/claude-code-thyself.conf" ]]; then
        config_file="/etc/claude-code-thyself.conf"
    elif [[ -f "${script_dir}/../config/claude-code-thyself.conf" ]]; then
        config_file="${script_dir}/../config/claude-code-thyself.conf"
    elif [[ -f "${script_dir}/../../config/claude-code-thyself.conf" ]]; then
        config_file="${script_dir}/../../config/claude-code-thyself.conf"
    fi

    if [[ -n "$config_file" ]]; then
        # shellcheck source=/dev/null
        source "$config_file"
        log_cct "DEBUG" "Loaded configuration from: $config_file"
    else
        log_cct "WARN" "No configuration file found, using defaults"
    fi

    # Update paths based on loaded config
    CCT_HOME="${CLAUDE_CODE_THYSELF_HOME:-/opt/claude-code-thyself}/cct"
    STATE_DIR="${CLAUDE_CODE_THYSELF_HOME:-/opt/claude-code-thyself}/state"
    LOG_DIR="${CLAUDE_CODE_THYSELF_LOG_DIR:-/var/log/claude-code-thyself}"
    HEARTBEAT_FILE="${STATE_DIR}/heartbeat.json"
    LOG_FILE="${LOG_DIR}/cct.log"
    ALERTS_LOG="${LOG_DIR}/alerts.log"

    # Ensure critical directories exist
    if [[ ! -d "$STATE_DIR" ]]; then
        mkdir -p "$STATE_DIR" 2>/dev/null || true
    fi

    # Export for child processes
    export CCT_HOME STATE_DIR LOG_DIR HEARTBEAT_FILE LOG_FILE ALERTS_LOG
    export HEARTBEAT_TIMEOUT CHECK_INTERVAL MAX_CONSECUTIVE_FAILURES
    export AGENT_USER CCT_USER AGENT_PROCESS_PATTERN
}

# ============================================================================
# Logging Functions
# ============================================================================

# Log a message to the cct log file with timestamp
# Usage: log_cct <level> <message>
# Levels: DEBUG, INFO, WARN, ERROR, CRITICAL
# Set CCT_DAEMON=1 to suppress stderr output (avoids double logging)
log_cct() {
    local level="${1:-INFO}"
    local message="${2:-}"
    local timestamp
    timestamp="$(date -Iseconds)"
    local log_entry="[$timestamp] [$level] $message"

    # Ensure log directory exists
    if [[ ! -d "$LOG_DIR" ]]; then
        mkdir -p "$LOG_DIR" 2>/dev/null || true
    fi

    # Write to log file
    echo "$log_entry" >> "$LOG_FILE" 2>/dev/null || true

    # Also output to stderr for interactive use (unless DEBUG or daemon mode)
    if [[ "$level" != "DEBUG" ]] && [[ "${CCT_DAEMON:-}" != "1" ]]; then
        echo "$log_entry" >&2
    fi
}

# ============================================================================
# Process Management Functions
# ============================================================================

# Agent PID file location
AGENT_PID_FILE="${STATE_DIR}/agent.pid"

# Get the PID of the running agent process from PID file
# Returns empty string if agent is not running or PID file is stale
get_agent_pid() {
    local pid_file="${STATE_DIR}/agent.pid"

    if [[ ! -f "$pid_file" ]]; then
        echo ""
        return
    fi

    local pid
    pid="$(cat "$pid_file" 2>/dev/null)" || { echo ""; return; }

    # Verify PID is a number
    if ! [[ "$pid" =~ ^[0-9]+$ ]]; then
        rm -f "$pid_file" 2>/dev/null || true
        echo ""
        return
    fi

    # Check if process is still running
    if kill -0 "$pid" 2>/dev/null; then
        echo "$pid"
    else
        # Stale PID file - process is gone, clean up
        rm -f "$pid_file" 2>/dev/null || true
        echo ""
    fi
}

# Check if the agent process is running
# Returns 0 if running, 1 if not
# Uses PID file as primary check, falls back to pgrep for robustness
is_agent_running() {
    local pid
    pid="$(get_agent_pid)"

    if [[ -n "$pid" ]]; then
        return 0
    fi

    # Fallback: check for agent process via pgrep (catches cases where PID file is missing)
    if pgrep -u "$AGENT_USER" -f "agent-runner" >/dev/null 2>&1; then
        return 0
    fi

    return 1
}

# Get all PIDs for agent user processes
get_all_agent_pids() {
    pgrep -u "$AGENT_USER" 2>/dev/null || true
}

# ============================================================================
# Heartbeat Functions
# ============================================================================

# Get the age of the last heartbeat in seconds
# Returns 999999 if heartbeat file doesn't exist or is unreadable
get_heartbeat_age() {
    if [[ -f "$HEARTBEAT_FILE" ]]; then
        local last_beat
        last_beat=$(jq -r '.timestamp // 0' "$HEARTBEAT_FILE" 2>/dev/null || echo 0)
        local now
        now=$(date +%s)
        echo $((now - last_beat))
    else
        echo 999999
    fi
}

# Get the current heartbeat status
# Returns the status field from heartbeat.json or "unknown"
get_heartbeat_status() {
    if [[ -f "$HEARTBEAT_FILE" ]]; then
        jq -r '.status // "unknown"' "$HEARTBEAT_FILE" 2>/dev/null || echo "unknown"
    else
        echo "missing"
    fi
}

# Get the current session ID from heartbeat
get_session_id() {
    if [[ -f "$HEARTBEAT_FILE" ]]; then
        jq -r '.session // ""' "$HEARTBEAT_FILE" 2>/dev/null || echo ""
    else
        echo ""
    fi
}

# Get heartbeat timeout based on current status
# Returns timeout in seconds
get_heartbeat_timeout_for_status() {
    local status
    status=$(get_heartbeat_status)

    case "$status" in
        ok)          echo 600 ;;    # 10 minutes
        working)     echo 1800 ;;   # 30 minutes
        waiting)     echo 300 ;;    # 5 minutes
        *)           echo 600 ;;    # default to 10 minutes
    esac
}

# Check if heartbeat is healthy (within timeout based on status)
is_heartbeat_healthy() {
    local age timeout
    age=$(get_heartbeat_age)
    timeout=$(get_heartbeat_timeout_for_status)
    (( age < timeout ))
}

# ============================================================================
# Session Status Functions
# ============================================================================

# Get the last session status
# Returns: success, failure, running, or unknown
get_last_session_status() {
    local status_file="${STATE_DIR}/last_session_status"
    if [[ -f "$status_file" ]]; then
        cat "$status_file" 2>/dev/null || echo "unknown"
    else
        echo "unknown"
    fi
}

# Check if the last session was successful
check_session_health() {
    local status
    status="$(get_last_session_status)"
    [[ "$status" == "success" || "$status" == "unknown" ]]
}

# ============================================================================
# User Check Functions
# ============================================================================

# Check if a user exists on the system
user_exists() {
    local username="$1"
    id "$username" &>/dev/null
}

# Check if the agent user exists
check_agent_user() {
    user_exists "$AGENT_USER"
}

# Check if the cct user exists
check_cct_user() {
    user_exists "$CCT_USER"
}

# ============================================================================
# Utility Functions
# ============================================================================

# Get hostname for alerts and logging
get_hostname() {
    hostname -f 2>/dev/null || hostname 2>/dev/null || echo "unknown"
}

# Check if a command exists
command_exists() {
    command -v "$1" &>/dev/null
}

# Ensure we're running as the expected user
require_user() {
    local expected_user="$1"
    local current_user
    current_user="$(whoami)"

    if [[ "$current_user" != "$expected_user" ]]; then
        log_cct "ERROR" "Must run as $expected_user (currently $current_user)"
        return 1
    fi
}

# Format bytes to human readable
format_bytes() {
    local bytes="$1"
    if (( bytes >= 1073741824 )); then
        echo "$(( bytes / 1073741824 ))G"
    elif (( bytes >= 1048576 )); then
        echo "$(( bytes / 1048576 ))M"
    elif (( bytes >= 1024 )); then
        echo "$(( bytes / 1024 ))K"
    else
        echo "${bytes}B"
    fi
}

# Get current timestamp in ISO format
get_timestamp() {
    date -Iseconds
}

# Get current Unix timestamp
get_unix_timestamp() {
    date +%s
}

# ============================================================================
# Pause State Functions
# ============================================================================

# Check if the agent is paused
# Returns 0 if paused, 1 if not paused
is_agent_paused() {
    local pause_file="${STATE_DIR}/agent-paused"
    [[ -f "$pause_file" ]]
}
