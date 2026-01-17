#!/bin/bash
# monitor.sh - Main cct monitor loop for 'Claude, Code Thyself'
#
# Usage:
#   ./monitor.sh          - Run main monitoring loop (foreground)
#   ./monitor.sh --once   - Single check cycle (for testing)
#   ./monitor.sh --status - Show current agent/heartbeat status
#   ./monitor.sh --help   - Display this help message
#
# The monitor continuously checks agent health and takes corrective action:
# - If agent running but heartbeat stale: kill, rollback, spawn in recovery
# - If agent not running: check health, spawn new session
# - Tracks consecutive failures and enters safe mode after MAX_CONSECUTIVE_FAILURES
#
# Configuration (via environment or /etc/claude-code-thyself.conf):
#   HEARTBEAT_TIMEOUT          - Seconds before heartbeat considered stale (default: 300)
#   CHECK_INTERVAL             - Seconds between health checks (default: 30)
#   MAX_CONSECUTIVE_FAILURES   - Failures before safe mode (default: 3)

set -euo pipefail

# Source common library
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
source "${SCRIPT_DIR}/lib/cct-common.sh"

# Load configuration
load_cct_config

# Source commit stability tracking
source "${SCRIPT_DIR}/lib/commit-stability.sh"

# ============================================================================
# Script Paths
# ============================================================================

ALERT_SCRIPT="${SCRIPT_DIR}/alert.sh"
ROLLBACK_SCRIPT="${SCRIPT_DIR}/rollback.sh"
SPAWN_SCRIPT="${SCRIPT_DIR}/spawn-agent.sh"

# ============================================================================
# State
# ============================================================================

consecutive_failures=0
session_start_time=0
current_commit=""

# ============================================================================
# Usage
# ============================================================================

usage() {
    cat <<EOF
Usage: $(basename "$0") [OPTIONS]

Main cct monitor loop for 'Claude, Code Thyself'.

Options:
    --once       Run a single check cycle and exit (for testing)
    --status     Show current agent and heartbeat status
    --help       Show this help message

Configuration (defaults):
    HEARTBEAT_TIMEOUT=${HEARTBEAT_TIMEOUT}s    Heartbeat staleness threshold
    CHECK_INTERVAL=${CHECK_INTERVAL}s          Interval between checks
    MAX_CONSECUTIVE_FAILURES=${MAX_CONSECUTIVE_FAILURES}       Failures before safe mode

Examples:
    $(basename "$0")           # Run continuous monitoring
    $(basename "$0") --once    # Single health check
    $(basename "$0") --status  # Display current status

EOF
}

# ============================================================================
# Status Display
# ============================================================================

show_status() {
    local agent_pid
    local heartbeat_age
    local heartbeat_status
    local heartbeat_timeout
    local session_id
    local last_session
    local last_healthy

    agent_pid="$(get_agent_pid)"
    heartbeat_age="$(get_heartbeat_age)"
    heartbeat_status="$(get_heartbeat_status)"
    heartbeat_timeout="$(get_heartbeat_timeout_for_status)"
    session_id="$(get_session_id)"
    last_session="$(get_last_session_status)"
    last_healthy="$(get_last_healthy_commit 2>/dev/null || echo "none")"

    echo "'Claude, Code Thyself' Status"
    echo "=============================="
    echo ""
    echo "Monitor Daemon:"
    local monitor_pid_file="${STATE_DIR}/monitor.pid"
    local monitor_pid=""
    local monitor_running=false
    if [[ -f "$monitor_pid_file" ]]; then
        monitor_pid="$(cat "$monitor_pid_file" 2>/dev/null)" || true
        if [[ -n "$monitor_pid" ]] && [[ "$monitor_pid" =~ ^[0-9]+$ ]]; then
            if kill -0 "$monitor_pid" 2>/dev/null; then
                monitor_running=true
            fi
        fi
    fi
    if [[ "$monitor_running" == "true" ]]; then
        echo "  Status:     RUNNING (PID: $monitor_pid)"
    else
        echo "  Status:     NOT RUNNING"
    fi
    echo ""
    echo "Agent Process:"
    if [[ -n "$agent_pid" ]]; then
        echo "  Status:     RUNNING"
        echo "  PID:        $agent_pid"
    else
        echo "  Status:     NOT RUNNING"
    fi
    echo ""
    echo "Heartbeat:"
    echo "  File:       $HEARTBEAT_FILE"
    if [[ -f "$HEARTBEAT_FILE" ]]; then
        echo "  Status:     $heartbeat_status"
        echo "  Age:        ${heartbeat_age}s"
        echo "  Timeout:    ${heartbeat_timeout}s (based on status)"
        echo "  Session:    ${session_id:-N/A}"
        if (( heartbeat_age > heartbeat_timeout )); then
            echo "  Health:     STALE (${heartbeat_age}s > ${heartbeat_timeout}s)"
        else
            echo "  Health:     OK"
        fi
    else
        echo "  Status:     MISSING"
    fi
    echo ""
    echo "Session:"
    echo "  Last Status: $last_session"
    echo "  Consecutive Failures: $consecutive_failures"
    echo ""
    echo "Commit Stability:"
    echo "  Last Healthy: ${last_healthy:-none}"
    if [[ -n "$current_commit" ]]; then
        local restart_count
        restart_count="$(get_restart_count "$current_commit" 2>/dev/null || echo 0)"
        echo "  Current:      $current_commit (restarts: $restart_count)"
    fi
    echo ""
    echo "Configuration:"
    echo "  HEARTBEAT_TIMEOUT:        ${HEARTBEAT_TIMEOUT}s (default, status-based in use)"
    echo "  CHECK_INTERVAL:           ${CHECK_INTERVAL}s"
    echo "  MAX_CONSECUTIVE_FAILURES: ${MAX_CONSECUTIVE_FAILURES}"
}

# ============================================================================
# Agent Management
# ============================================================================

kill_agent() {
    log_cct "INFO" "Terminating agent process..."

    # Kill agent user processes matching agent-runner
    pkill -u "$AGENT_USER" -f "agent-runner" 2>/dev/null || true
    sleep 1
    pkill -9 -u "$AGENT_USER" -f "agent-runner" 2>/dev/null || true

    # Kill any remaining ts-node processes
    pkill -u "$AGENT_USER" -f "ts-node" 2>/dev/null || true
    sleep 1

    # Clean up PID file
    rm -f "${STATE_DIR}/agent.pid" 2>/dev/null || true

    log_cct "INFO" "Agent process terminated"
}

perform_rollback() {
    local reason="$1"

    log_cct "INFO" "Initiating rollback: $reason"

    if [[ -x "$ROLLBACK_SCRIPT" ]]; then
        "$ROLLBACK_SCRIPT" --reason "$reason"
    else
        log_cct "ERROR" "Rollback script not found or not executable: $ROLLBACK_SCRIPT"
        return 1
    fi
}

spawn_agent() {
    local mode="${1:-normal}"

    log_cct "INFO" "Spawning agent in $mode mode..."

    if [[ ! -x "$SPAWN_SCRIPT" ]]; then
        log_cct "ERROR" "Spawn script not found or not executable: $SPAWN_SCRIPT"
        return 1
    fi

    # Spawn agent (runs as detached background process)
    "$SPAWN_SCRIPT" --mode "$mode"
    local result=$?

    if [[ $result -eq 0 ]]; then
        # Wait for agent to start and heartbeat to appear
        local wait_time=10
        log_cct "INFO" "Waiting ${wait_time}s for agent to initialize..."
        sleep "$wait_time"

        if is_agent_running; then
            log_cct "INFO" "Agent started successfully"
            # Record session start time for stability tracking
            session_start_time=$(date +%s)

            # Get current commit for stability tracking
            local agent_dev_dir="/home/${AGENT_USER}/dev"
            if [[ -d "${agent_dev_dir}/.git" ]]; then
                current_commit=$(sudo -u "$AGENT_USER" git -C "$agent_dev_dir" rev-parse --short HEAD 2>/dev/null || echo "")
                log_cct "INFO" "Current commit: ${current_commit:-unknown}"
            else
                current_commit=""
            fi

            return 0
        else
            log_cct "WARN" "Agent may not have started properly"
            return 1
        fi
    else
        log_cct "ERROR" "spawn-agent.sh failed with exit code $result"
        return 1
    fi
}

send_alert() {
    local level="$1"
    local message="$2"

    if [[ -x "$ALERT_SCRIPT" ]]; then
        "$ALERT_SCRIPT" "$level" "$message"
    else
        log_cct "WARN" "Alert script not available: $ALERT_SCRIPT"
        log_cct "$level" "ALERT: $message"
    fi
}

enter_safe_mode() {
    local reason="$1"

    log_cct "CRITICAL" "Entering safe mode: $reason"
    send_alert "critical" "Agent in safe mode: $reason"

    # Record safe mode state
    echo "safe_mode" > "${STATE_DIR}/cct_mode"
    echo "$reason" > "${STATE_DIR}/safe_mode_reason"
    echo "$(date -Iseconds)" > "${STATE_DIR}/safe_mode_entered"

    # Wait for human intervention (check every hour)
    local safe_mode_wait=3600
    log_cct "INFO" "Safe mode active. Waiting ${safe_mode_wait}s before retry (or until manual intervention)"
    sleep "$safe_mode_wait"

    # After wait, reset failure counter and try again
    consecutive_failures=0
    rm -f "${STATE_DIR}/cct_mode" "${STATE_DIR}/safe_mode_reason"
    log_cct "INFO" "Exiting safe mode, resuming normal monitoring"
}

# ============================================================================
# Health Check Logic
# ============================================================================

perform_health_check() {
    local heartbeat_age
    local heartbeat_timeout
    heartbeat_age="$(get_heartbeat_age)"
    heartbeat_timeout="$(get_heartbeat_timeout_for_status)"

    log_cct "DEBUG" "Health check: agent_running=$(is_agent_running && echo yes || echo no) heartbeat_age=${heartbeat_age}s timeout=${heartbeat_timeout}s"

    if is_agent_running; then
        # Skip heartbeat timeout checks if agent is paused
        if is_agent_paused; then
            log_cct "DEBUG" "Agent is paused - skipping heartbeat timeout check"
            return
        fi

        # Agent is running - check heartbeat freshness using status-based timeout
        if (( heartbeat_age > heartbeat_timeout )); then
            log_cct "WARN" "Agent running but heartbeat stale (${heartbeat_age}s > ${heartbeat_timeout}s threshold for status '$(get_heartbeat_status)')"

            # Record session end as timeout
            local duration=0
            if [[ $session_start_time -gt 0 ]]; then
                duration=$(( $(date +%s) - session_start_time ))
            fi
            if [[ -n "$current_commit" ]]; then
                if ! record_session_end "$current_commit" "timeout" "$duration"; then
                    log_cct "WARN" "Commit $current_commit is unstable, forcing rollback"
                fi
            fi

            # Kill the stuck agent
            kill_agent

            # Rollback to known-good state
            perform_rollback "Heartbeat timeout after ${heartbeat_age}s"

            # Reset session tracking
            session_start_time=0

            # Increment failure counter
            consecutive_failures=$((consecutive_failures + 1))
            log_cct "INFO" "Consecutive failures: $consecutive_failures"

            if (( consecutive_failures >= MAX_CONSECUTIVE_FAILURES )); then
                enter_safe_mode "$consecutive_failures consecutive failures (heartbeat timeouts)"
            else
                # Log the restart reason
                log_cct "INFO" "Session restart: heartbeat timeout (${heartbeat_age}s)"

                # Spawn agent in recovery mode (don't exit monitor if spawn fails)
                if ! spawn_agent "recovery"; then
                    log_cct "WARN" "Failed to spawn agent in recovery mode, will retry on next check"
                fi
            fi
        else
            # Agent is healthy
            log_cct "DEBUG" "Agent healthy (heartbeat age: ${heartbeat_age}s, timeout: ${heartbeat_timeout}s)"
            consecutive_failures=0
        fi
    else
        # Agent is not running
        log_cct "INFO" "Agent not running"

        # Check if agent has been explicitly started (spawn enabled)
        # If not, skip auto-spawn - user must run 'cct agent-start' first
        if [[ ! -f "${STATE_DIR}/spawn_enabled" ]]; then
            log_cct "DEBUG" "Spawn not enabled - waiting for 'cct agent-start'"
            return
        fi

        # Record session end if we were tracking a session
        if [[ $session_start_time -gt 0 ]]; then
            local duration=$(( $(date +%s) - session_start_time ))
            local exit_type="crash"

            # Check if last session was successful
            if check_session_health; then
                exit_type="clean"
            fi

            if [[ -n "$current_commit" ]]; then
                if ! record_session_end "$current_commit" "$exit_type" "$duration"; then
                    log_cct "WARN" "Commit $current_commit is unstable, will rollback"
                    log_cct "INFO" "Session restart: commit ${current_commit} unstable"
                    perform_rollback "Commit unstable after repeated failures"
                fi
            fi

            session_start_time=0
        fi

        # Check if last session failed
        if ! check_session_health; then
            log_cct "WARN" "Last session failed"
            consecutive_failures=$((consecutive_failures + 1))
            log_cct "INFO" "Consecutive failures: $consecutive_failures"

            if (( consecutive_failures >= MAX_CONSECUTIVE_FAILURES )); then
                log_cct "WARN" "Too many consecutive failures, rolling back before spawn"
                perform_rollback "Repeated session failures ($consecutive_failures consecutive)"
                log_cct "INFO" "Session restart: repeated session failures ($consecutive_failures consecutive)"
                consecutive_failures=0
            fi
        else
            # Last session was successful or unknown - reset counter
            consecutive_failures=0
        fi

        # Spawn new agent session (don't exit monitor if spawn fails)
        if ! spawn_agent "normal"; then
            log_cct "WARN" "Failed to spawn agent, will retry on next check"
        fi
    fi
}

# ============================================================================
# Main Loop
# ============================================================================

run_monitor_loop() {
    log_cct "INFO" "CCT monitor starting..."
    log_cct "INFO" "Configuration: HEARTBEAT_TIMEOUT=${HEARTBEAT_TIMEOUT}s CHECK_INTERVAL=${CHECK_INTERVAL}s MAX_FAILURES=${MAX_CONSECUTIVE_FAILURES}"

    # Initialize stability tracking
    init_stability_tracking

    # Record cct start
    echo "running" > "${STATE_DIR}/cct_mode"
    echo "$(date -Iseconds)" > "${STATE_DIR}/cct_started"

    while true; do
        perform_health_check
        log_cct "DEBUG" "Sleeping ${CHECK_INTERVAL}s until next check"
        sleep "$CHECK_INTERVAL"
    done
}

run_single_check() {
    log_cct "INFO" "Running single health check..."
    perform_health_check
    log_cct "INFO" "Single health check complete"
}

# ============================================================================
# Main Entry Point
# ============================================================================

main() {
    local mode="loop"

    # Parse arguments
    while [[ $# -gt 0 ]]; do
        case $1 in
            --once)
                mode="once"
                shift
                ;;
            --status)
                mode="status"
                shift
                ;;
            --help|-h)
                usage
                exit 0
                ;;
            *)
                echo "Error: Unknown option: $1" >&2
                usage >&2
                exit 1
                ;;
        esac
    done

    # Ensure state directory exists
    mkdir -p "$STATE_DIR" 2>/dev/null || true

    # Execute based on mode
    case "$mode" in
        loop)
            run_monitor_loop
            ;;
        once)
            run_single_check
            ;;
        status)
            show_status
            ;;
    esac
}

main "$@"
