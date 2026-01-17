#!/bin/bash
# spawn-agent.sh - Spawn agent session in various modes
#
# Usage: ./spawn-agent.sh [--mode normal|initializer|recovery] [--stash STASH_REF]
#                         [--restart]
#
# Modes:
#   normal     - Standard orchestrator session
#   initializer - Initial project setup session
#   recovery   - Recovery session after cct intervention
#
# Flags:
#   --restart  - Kill current agent process and spawn new one
#
# Creates session ID and log file, initializes heartbeat, and runs agent.
# Uses the TypeScript Agent SDK runner (agent-runner.ts) in the agent workspace.
# Agent runs as a detached background process (via setsid/nohup).

set -euo pipefail

# Source common library
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
source "${SCRIPT_DIR}/lib/cct-common.sh"

# Load configuration
load_cct_config

# ============================================================================
# Configuration
# ============================================================================

AGENT_HOME="${CLAUDE_CODE_THYSELF_AGENT_HOME:-/home/agent}"
AGENT_DEV_DIR="${AGENT_HOME}/dev"
CONFIG_DIR="${CLAUDE_CODE_THYSELF_HOME:-/opt/claude-code-thyself}/config"
TOOLS_DIR="${CLAUDE_CODE_THYSELF_HOME:-/opt/claude-code-thyself}/tools"
SESSIONS_LOG_DIR="${LOG_DIR}/sessions"
CLAUDE_MEM_DATA_DIR="${AGENT_HOME}/.claude-mem"
AGENT_RUNNER="${AGENT_DEV_DIR}/agent-runner.ts"

# ============================================================================
# Agent PID Management
# ============================================================================

AGENT_PID_FILE="${STATE_DIR}/agent.pid"
AGENT_STDOUT_LOG="${LOG_DIR}/agent-stdout.log"

# Check if agent is running via PID file
is_agent_running_by_pid() {
    if [[ ! -f "$AGENT_PID_FILE" ]]; then
        return 1
    fi

    local pid
    pid="$(cat "$AGENT_PID_FILE" 2>/dev/null)" || return 1

    # Verify PID is a number
    if ! [[ "$pid" =~ ^[0-9]+$ ]]; then
        rm -f "$AGENT_PID_FILE" 2>/dev/null || true
        return 1
    fi

    # Check if process is still running
    if kill -0 "$pid" 2>/dev/null; then
        return 0
    else
        # Stale PID file - process is gone
        rm -f "$AGENT_PID_FILE" 2>/dev/null || true
        return 1
    fi
}

# Get agent PID from file
get_agent_pid_from_file() {
    if [[ -f "$AGENT_PID_FILE" ]]; then
        cat "$AGENT_PID_FILE" 2>/dev/null || echo ""
    else
        echo ""
    fi
}

# Kill agent process using PID file
kill_agent_process() {
    log_cct "INFO" "Killing agent process..."

    local pid
    pid="$(get_agent_pid_from_file)"

    if [[ -n "$pid" ]] && [[ "$pid" =~ ^[0-9]+$ ]]; then
        # Try graceful termination first (need sudo to kill agent user's processes)
        sudo kill "$pid" 2>/dev/null || true
        sleep 2
        # Force kill if still running
        sudo kill -9 "$pid" 2>/dev/null || true
    fi

    # Also kill any remaining agent processes (fallback)
    sudo pkill -u "$AGENT_USER" -f "agent-runner" 2>/dev/null || true
    sudo pkill -u "$AGENT_USER" -f "ts-node" 2>/dev/null || true

    # Clean up PID file
    rm -f "$AGENT_PID_FILE" 2>/dev/null || true
}

# ============================================================================
# Arguments
# ============================================================================

MODE="normal"
STASH_REF=""
DO_RESTART=false

usage() {
    cat <<EOF
Usage: $(basename "$0") [OPTIONS]

Spawn an agent session in the specified mode. The agent runs as a detached
background process.

Options:
    --mode MODE      Session mode: normal, initializer, recovery (default: normal)
    --stash REF      Git stash reference (for recovery mode)
    --restart        Kill current agent process and spawn new one
    --help           Show this help message

Modes:
    normal       Standard orchestrator session
    initializer  Initial project setup session
    recovery     Recovery session after cct intervention

Examples:
    $(basename "$0") --mode normal
    $(basename "$0") --restart --mode recovery

EOF
}

while [[ $# -gt 0 ]]; do
    case $1 in
        --mode)
            MODE="$2"
            shift 2
            ;;
        --stash)
            STASH_REF="$2"
            shift 2
            ;;
        --restart)
            DO_RESTART=true
            shift
            ;;
        --help)
            usage
            exit 0
            ;;
        *)
            log_cct "ERROR" "Unknown option: $1"
            usage >&2
            exit 1
            ;;
    esac
done

# Validate mode
case "$MODE" in
    normal|initializer|recovery)
        ;;
    *)
        log_cct "ERROR" "Invalid mode: $MODE"
        usage >&2
        exit 1
        ;;
esac

# ============================================================================
# Prompt Selection
# ============================================================================

get_prompt_file() {
    local mode="$1"
    case "$mode" in
        initializer)
            echo "${CONFIG_DIR}/prompts/initializer.md"
            ;;
        recovery|normal)
            echo "${CONFIG_DIR}/prompts/orchestrator.md"
            ;;
    esac
}

get_recovery_context() {
    local rollback_reason=""
    local stash_info=""

    # Get rollback reason if available
    if [[ -f "${STATE_DIR}/last_rollback_reason" ]]; then
        rollback_reason=$(cat "${STATE_DIR}/last_rollback_reason" 2>/dev/null || echo "Reason unknown")
    else
        rollback_reason="Reason unknown"
    fi

    # Get stash info if available
    if [[ -f "${STATE_DIR}/last_rollback_stash" ]]; then
        stash_info=$(cat "${STATE_DIR}/last_rollback_stash" 2>/dev/null || echo "")
    fi

    cat <<EOF

## RECOVERY MODE

Your previous session was terminated by cct.
Reason: ${rollback_reason}

$(if [[ -n "$stash_info" ]]; then echo "A stash of your work-in-progress is available: $stash_info"; fi)

Before continuing:
1. Review what happened using \`git stash list\` and \`git stash show -p\` if available
2. Check postmortems/ for any relevant history
3. Run the smoke test to verify current state
4. Document what you learn in postmortems/

Do NOT immediately retry what you were doing. Diagnose first.
EOF
}

# ============================================================================
# Session Management
# ============================================================================

create_session() {
    local mode="$1"
    local session_id
    session_id="$(date +%Y%m%d-%H%M%S)-${mode}"

    # Ensure sessions log directory exists
    mkdir -p "$SESSIONS_LOG_DIR" 2>/dev/null || true

    local session_log="${SESSIONS_LOG_DIR}/${session_id}.log"

    echo "$session_id"
}

initialize_heartbeat() {
    local session_id="$1"
    local status="$2"
    local timestamp
    timestamp="$(date +%s)"

    # Ensure state directory exists
    mkdir -p "$STATE_DIR" 2>/dev/null || true

    cat > "$HEARTBEAT_FILE" <<EOF
{
    "timestamp": ${timestamp},
    "status": "${status}",
    "session": "${session_id}",
    "mode": "${MODE}",
    "started_at": "$(date -Iseconds)"
}
EOF

    log_cct "INFO" "Heartbeat initialized: session=$session_id status=$status"
}

# ============================================================================
# Claude-mem Worker Management
# ============================================================================

CLAUDE_MEM_WORKER_SCRIPT="${CLAUDE_MEM_DATA_DIR}/start-worker.sh"
CLAUDE_MEM_PORT="${CLAUDE_MEM_PORT:-37777}"

# Check if claude-mem worker is running by checking if port is listening
is_claude_mem_running() {
    # Check if port is in use
    if command -v ss &>/dev/null; then
        ss -tlnp 2>/dev/null | grep -q ":${CLAUDE_MEM_PORT}" && return 0
    elif command -v netstat &>/dev/null; then
        netstat -tlnp 2>/dev/null | grep -q ":${CLAUDE_MEM_PORT}" && return 0
    fi
    return 1
}

# Start claude-mem worker if not running
start_claude_mem_worker() {
    if is_claude_mem_running; then
        log_cct "INFO" "claude-mem worker is already running on port ${CLAUDE_MEM_PORT}"
        return 0
    fi

    if [[ ! -x "$CLAUDE_MEM_WORKER_SCRIPT" ]]; then
        log_cct "WARN" "claude-mem worker script not found at: $CLAUDE_MEM_WORKER_SCRIPT"
        log_cct "WARN" "Run 06-agent-sdk.sh to install claude-mem"
        return 1
    fi

    log_cct "INFO" "Starting claude-mem worker..."

    # Use the wrapper script created by 06-agent-sdk.sh
    sudo -u "$AGENT_USER" "$CLAUDE_MEM_WORKER_SCRIPT" 2>&1 | while read -r line; do
        log_cct "INFO" "[claude-mem] $line"
    done &

    # Wait a moment for startup
    sleep 3

    if is_claude_mem_running; then
        log_cct "INFO" "claude-mem worker started successfully on port ${CLAUDE_MEM_PORT}"
        return 0
    else
        log_cct "WARN" "claude-mem worker may not have started properly"
        return 1
    fi
}

# ============================================================================
# Agent Runner
# ============================================================================

# Check if agent runner exists and is valid
check_agent_runner() {
    if [[ ! -f "$AGENT_RUNNER" ]]; then
        log_cct "ERROR" "Agent runner not found: $AGENT_RUNNER"
        return 1
    fi
    return 0
}

# Create temporary prompt file with full prompt content
create_prompt_file() {
    local prompt="$1"
    local session_id="$2"
    local temp_prompt_file="${STATE_DIR}/prompts/${session_id}.md"

    # Ensure prompts directory exists
    mkdir -p "${STATE_DIR}/prompts" 2>/dev/null || true

    # Write prompt to temp file
    echo "$prompt" > "$temp_prompt_file"

    echo "$temp_prompt_file"
}

# Run the TypeScript agent runner as a detached background process
run_agent_runner() {
    local session_id="$1"
    local prompt_file="$2"
    local session_log="$3"

    # ANTHROPIC_API_KEY is loaded from /etc/claude-code-thyself.conf via load_cct_config()
    if [[ -z "${ANTHROPIC_API_KEY:-}" ]]; then
        log_cct "ERROR" "ANTHROPIC_API_KEY not set in /etc/claude-code-thyself.conf"
        return 1
    fi

    log_cct "INFO" "Spawning agent-runner.ts as detached process"
    log_cct "INFO" "Session log: $session_log"
    log_cct "INFO" "Stdout log: $AGENT_STDOUT_LOG"

    # Create env file for agent (avoids exposing secrets in ps/command line)
    local env_file="${STATE_DIR}/agent-env-${session_id}.sh"
    cat > "$env_file" <<ENVEOF
export ANTHROPIC_API_KEY='$ANTHROPIC_API_KEY'
export HOME='$AGENT_HOME'
export PATH='${TOOLS_DIR}:${AGENT_DEV_DIR}/node_modules/.bin:/usr/local/bin:/usr/bin:/bin'
export AGENT_SESSION_ID='$session_id'
export AGENT_WORKING_DIR='$AGENT_DEV_DIR'
export NODE_PATH='${AGENT_DEV_DIR}/node_modules'
ENVEOF
    chmod 640 "$env_file"
    chown "${CCT_USER}:${AGENT_USER}" "$env_file"

    # Ensure stdout log exists and is writable
    touch "$AGENT_STDOUT_LOG" 2>/dev/null || true
    chown "${CCT_USER}:${AGENT_USER}" "$AGENT_STDOUT_LOG" 2>/dev/null || true
    chmod 664 "$AGENT_STDOUT_LOG" 2>/dev/null || true

    # Log session start marker
    {
        echo ""
        echo "=== Claude, Code Thyself Session: $session_id ==="
        echo "Mode: $MODE"
        echo "Started: $(date -Iseconds)"
        echo "Session log: $session_log"
        echo ""
    } >> "$AGENT_STDOUT_LOG"

    # Build the agent command
    # setsid creates a new session (survives parent exit)
    # nohup ignores SIGHUP
    # The command: source env file, run agent, clean up env file when done
    local agent_script="${STATE_DIR}/agent-run-${session_id}.sh"
    cat > "$agent_script" <<RUNEOF
#!/bin/bash
cd '$AGENT_DEV_DIR'
source '$env_file'
npx --yes ts-node '$AGENT_RUNNER' '$prompt_file' '$session_id' '$MODE' 2>&1 | tee -a '$session_log'
EXIT_CODE=\$?
rm -f '$env_file'
rm -f '$agent_script'
rm -f '$AGENT_PID_FILE'
exit \$EXIT_CODE
RUNEOF
    chmod 750 "$agent_script"
    # Change group to agent so agent user can execute (cct is in agent group)
    chgrp "$AGENT_USER" "$agent_script" 2>/dev/null || chmod 755 "$agent_script"

    # Spawn the detached process
    # Use setsid to create new session, nohup to survive terminal close
    # Run as agent user, redirect output to agent-stdout.log
    setsid nohup sudo -u "$AGENT_USER" \
        HOME="$AGENT_HOME" \
        bash "$agent_script" \
        >> "$AGENT_STDOUT_LOG" 2>&1 &

    local agent_pid=$!

    # Brief sleep to let process start
    sleep 1

    # The actual agent process might be a child of sudo, find it
    # First try: the immediate background job
    if kill -0 "$agent_pid" 2>/dev/null; then
        echo "$agent_pid" > "$AGENT_PID_FILE"
        log_cct "INFO" "Agent spawned with PID: $agent_pid"
    else
        # Fallback: find agent process by pattern
        local found_pid
        found_pid=$(pgrep -u "$AGENT_USER" -f "agent-runner" 2>/dev/null | head -1)
        if [[ -n "$found_pid" ]]; then
            echo "$found_pid" > "$AGENT_PID_FILE"
            log_cct "INFO" "Agent spawned with PID: $found_pid (found by pattern)"
        else
            log_cct "WARN" "Could not determine agent PID, process may have failed to start"
            return 1
        fi
    fi

    return 0
}

# ============================================================================
# Agent Spawning
# ============================================================================

spawn_agent() {
    local session_id="$1"
    local prompt_file
    local prompt=""
    local session_log="${SESSIONS_LOG_DIR}/${session_id}.log"

    # Ensure session log directory exists
    mkdir -p "$SESSIONS_LOG_DIR" 2>/dev/null || true

    # Check agent runner exists
    if ! check_agent_runner; then
        log_cct "ERROR" "Agent runner check failed"
        echo "failure" > "${STATE_DIR}/last_session_status"
        return 1
    fi

    # Get prompt file for mode
    prompt_file=$(get_prompt_file "$MODE")

    # Load prompt
    if [[ -f "$prompt_file" ]]; then
        prompt=$(cat "$prompt_file")
    else
        log_cct "WARN" "Prompt file not found: $prompt_file"
        prompt="You are the orchestrator agent. Continue your work."
    fi

    # Add recovery context if in recovery mode
    if [[ "$MODE" == "recovery" ]]; then
        prompt="${prompt}$(get_recovery_context)"
    fi

    # Create temporary prompt file (kept for the duration of the session)
    local temp_prompt_file
    temp_prompt_file=$(create_prompt_file "$prompt" "$session_id")
    log_cct "INFO" "Created prompt file: $temp_prompt_file"

    # Mark session as running
    echo "running" > "${STATE_DIR}/last_session_status"
    echo "$session_id" > "${STATE_DIR}/current_session_id"

    log_cct "INFO" "Spawning agent: mode=$MODE session=$session_id"
    log_cct "INFO" "Session log: $session_log"

    # Run the agent as detached process
    local exit_code=0
    run_agent_runner "$session_id" "$temp_prompt_file" "$session_log" || exit_code=$?

    # Note: Agent runs as detached background process
    # The cct monitor will track agent status via heartbeat and PID file

    return $exit_code
}

# ============================================================================
# Main
# ============================================================================

main() {
    log_cct "INFO" "spawn-agent.sh starting: mode=$MODE"

    # Handle --restart flag (kill current, then spawn new)
    if [[ "$DO_RESTART" == "true" ]]; then
        kill_agent_process
        sleep 2
    fi

    # Check if agent is already running (and we're not restarting)
    if [[ "$DO_RESTART" != "true" ]] && is_agent_running_by_pid; then
        log_cct "INFO" "Agent is already running (PID: $(get_agent_pid_from_file))"
        echo "Agent is already running. Use --restart to restart."
        return 0
    fi

    # Create session
    local session_id
    session_id=$(create_session "$MODE")
    log_cct "INFO" "Created session: $session_id"

    # Initialize heartbeat
    initialize_heartbeat "$session_id" "starting"

    # Start claude-mem worker if available
    start_claude_mem_worker || log_cct "WARN" "claude-mem worker not started"

    # Spawn agent as detached process
    spawn_agent "$session_id"
    local result=$?

    # Enable auto-respawn by monitor (so crashes get restarted)
    if [[ $result -eq 0 ]]; then
        echo "$session_id" > "${STATE_DIR}/spawn_enabled"
        log_cct "DEBUG" "Spawn enabled for auto-respawn"
    fi

    log_cct "INFO" "spawn-agent.sh completed: session=$session_id"
    return $result
}

main
