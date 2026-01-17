#!/bin/bash
# health-check.sh - Validate system health
#
# Usage: ./health-check.sh [--quiet]
#
# Returns: 0 if healthy, 1 if warnings, 2 if critical issues
#
# Options:
#   --quiet    Only output on errors
#
# Checks performed:
#   - Disk space (warn <10%, critical <5%)
#   - Memory usage (warn <10% free)
#   - Required directories exist and have correct permissions
#   - Required tools are available (git, jq, sqlite3)
#   - Claude-mem is responding (optional, warn if not)
#   - Agent user exists
#   - CCT user exists

set -euo pipefail

# Determine script directory and source common functions
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=lib/cct-common.sh
source "${SCRIPT_DIR}/lib/cct-common.sh"

# ============================================================================
# Configuration
# ============================================================================

QUIET=false
HAS_WARNINGS=false
HAS_CRITICAL=false

# Thresholds
DISK_WARN_PERCENT=10
DISK_CRITICAL_PERCENT=5
MEMORY_WARN_PERCENT=10

# Required tools
REQUIRED_TOOLS=(git jq sqlite3)

# Claude-mem endpoint (optional check)
CLAUDE_MEM_URL="${CLAUDE_MEM_URL:-http://localhost:${CLAUDE_MEM_PORT:-3456}/health}"

# ============================================================================
# Argument Parsing
# ============================================================================

while [[ $# -gt 0 ]]; do
    case $1 in
        --quiet|-q)
            QUIET=true
            shift
            ;;
        --help|-h)
            cat <<EOF
Usage: $(basename "$0") [--quiet]

Validate system health for 'Claude, Code Thyself'.

Options:
    --quiet, -q    Only output on errors
    --help, -h     Show this help message

Returns:
    0    All checks passed
    1    Warnings present
    2    Critical issues found

Checks performed:
    - Disk space (warn <10%, critical <5%)
    - Memory usage (warn <10% free)
    - Required directories exist with correct permissions
    - Required tools available (git, jq, sqlite3)
    - Claude-mem responding (optional)
    - Agent user exists
    - CCT user exists
EOF
            exit 0
            ;;
        *)
            echo "Unknown option: $1" >&2
            exit 1
            ;;
    esac
done

# ============================================================================
# Output Functions
# ============================================================================

# Print status with formatting
print_status() {
    local status="$1"
    local check="$2"
    local details="${3:-}"

    if [[ "$QUIET" == true ]]; then
        # In quiet mode, only output warnings and failures
        if [[ "$status" == "PASS" ]]; then
            return
        fi
    fi

    local status_formatted
    case "$status" in
        PASS) status_formatted="[PASS]" ;;
        WARN) status_formatted="[WARN]" ;;
        FAIL) status_formatted="[FAIL]" ;;
        *)    status_formatted="[????]" ;;
    esac

    if [[ -n "$details" ]]; then
        printf "%-8s %-40s %s\n" "$status_formatted" "$check" "$details"
    else
        printf "%-8s %s\n" "$status_formatted" "$check"
    fi
}

# Print section header
print_section() {
    local title="$1"
    if [[ "$QUIET" != true ]]; then
        echo ""
        echo "=== $title ==="
    fi
}

# Mark warning
mark_warning() {
    HAS_WARNINGS=true
}

# Mark critical
mark_critical() {
    HAS_CRITICAL=true
}

# ============================================================================
# Health Check Functions
# ============================================================================

# Check disk space usage
check_disk_space() {
    print_section "Disk Space"

    # Get disk usage for key mount points
    local mount_points=("/")

    # Add CLAUDE_CODE_THYSELF_HOME mount if different
    if [[ -n "${CLAUDE_CODE_THYSELF_HOME:-}" ]]; then
        local home_mount
        home_mount=$(df "${CLAUDE_CODE_THYSELF_HOME}" 2>/dev/null | tail -1 | awk '{print $6}') || true
        if [[ -n "$home_mount" && "$home_mount" != "/" ]]; then
            mount_points+=("$home_mount")
        fi
    fi

    # Add log directory mount if different
    if [[ -n "${CLAUDE_CODE_THYSELF_LOG_DIR:-}" && -d "${CLAUDE_CODE_THYSELF_LOG_DIR:-}" ]]; then
        local log_mount
        log_mount=$(df "${CLAUDE_CODE_THYSELF_LOG_DIR}" 2>/dev/null | tail -1 | awk '{print $6}') || true
        if [[ -n "$log_mount" && "$log_mount" != "/" ]]; then
            mount_points+=("$log_mount")
        fi
    fi

    # Check each mount point
    for mount in "${mount_points[@]}"; do
        local usage_percent
        usage_percent=$(df "$mount" 2>/dev/null | tail -1 | awk '{print $5}' | tr -d '%') || continue
        local free_percent=$((100 - usage_percent))

        if (( free_percent < DISK_CRITICAL_PERCENT )); then
            print_status "FAIL" "Disk space on $mount" "${free_percent}% free (critical <${DISK_CRITICAL_PERCENT}%)"
            mark_critical
        elif (( free_percent < DISK_WARN_PERCENT )); then
            print_status "WARN" "Disk space on $mount" "${free_percent}% free (warn <${DISK_WARN_PERCENT}%)"
            mark_warning
        else
            print_status "PASS" "Disk space on $mount" "${free_percent}% free"
        fi
    done
}

# Check memory usage
check_memory() {
    print_section "Memory"

    # Parse /proc/meminfo for memory stats
    if [[ ! -f /proc/meminfo ]]; then
        print_status "WARN" "Memory check" "Cannot read /proc/meminfo"
        mark_warning
        return
    fi

    local mem_total mem_available
    mem_total=$(grep '^MemTotal:' /proc/meminfo | awk '{print $2}')
    mem_available=$(grep '^MemAvailable:' /proc/meminfo | awk '{print $2}')

    if [[ -z "$mem_total" || -z "$mem_available" || "$mem_total" -eq 0 ]]; then
        print_status "WARN" "Memory check" "Could not parse memory info"
        mark_warning
        return
    fi

    local free_percent=$(( (mem_available * 100) / mem_total ))

    if (( free_percent < MEMORY_WARN_PERCENT )); then
        print_status "WARN" "Memory usage" "${free_percent}% available (warn <${MEMORY_WARN_PERCENT}%)"
        mark_warning
    else
        print_status "PASS" "Memory usage" "${free_percent}% available"
    fi
}

# Check required directories
check_directories() {
    print_section "Directories"

    local directories=(
        "${CLAUDE_CODE_THYSELF_HOME:-/opt/claude-code-thyself}"
        "${STATE_DIR:-/opt/claude-code-thyself/state}"
        "${LOG_DIR:-/var/log/agent}"
    )

    for dir in "${directories[@]}"; do
        if [[ -d "$dir" ]]; then
            # Check if readable
            if [[ -r "$dir" ]]; then
                print_status "PASS" "Directory: $dir" "exists and readable"
            else
                print_status "WARN" "Directory: $dir" "exists but not readable"
                mark_warning
            fi
        else
            print_status "FAIL" "Directory: $dir" "does not exist"
            mark_critical
        fi
    done
}

# Check required tools are available
check_tools() {
    print_section "Required Tools"

    for tool in "${REQUIRED_TOOLS[@]}"; do
        if command_exists "$tool"; then
            local version
            case "$tool" in
                git)
                    version=$(git --version 2>/dev/null | head -1) || version="unknown"
                    ;;
                jq)
                    version=$(jq --version 2>/dev/null) || version="unknown"
                    ;;
                sqlite3)
                    version=$(sqlite3 --version 2>/dev/null | awk '{print $1}') || version="unknown"
                    ;;
                *)
                    version="installed"
                    ;;
            esac
            print_status "PASS" "Tool: $tool" "$version"
        else
            print_status "FAIL" "Tool: $tool" "not found"
            mark_critical
        fi
    done

    # Check for optional but useful tools
    local optional_tools=(curl mail)
    for tool in "${optional_tools[@]}"; do
        if command_exists "$tool"; then
            print_status "PASS" "Optional tool: $tool" "available"
        else
            print_status "WARN" "Optional tool: $tool" "not available"
            # Don't mark as warning - truly optional
        fi
    done
}

# Check if claude-mem is responding
check_claude_mem() {
    print_section "Claude-Mem Service"

    # Only check if curl is available
    if ! command_exists curl; then
        print_status "WARN" "Claude-mem health" "curl not available, skipping check"
        return
    fi

    # Attempt to reach health endpoint
    local http_code
    http_code=$(curl -s -o /dev/null -w "%{http_code}" --max-time 5 "$CLAUDE_MEM_URL" 2>/dev/null) || http_code="000"

    if [[ "$http_code" =~ ^2[0-9][0-9]$ ]]; then
        print_status "PASS" "Claude-mem health" "responding (HTTP $http_code)"
    elif [[ "$http_code" == "000" ]]; then
        print_status "WARN" "Claude-mem health" "not reachable (connection failed)"
        mark_warning
    else
        print_status "WARN" "Claude-mem health" "unhealthy (HTTP $http_code)"
        mark_warning
    fi
}

# Check required users exist
check_users() {
    print_section "System Users"

    # Check agent user
    if check_agent_user; then
        local agent_home
        agent_home=$(getent passwd "$AGENT_USER" | cut -d: -f6) || agent_home="unknown"
        print_status "PASS" "User: $AGENT_USER" "exists (home: $agent_home)"
    else
        print_status "FAIL" "User: $AGENT_USER" "does not exist"
        mark_critical
    fi

    # Check cct user
    if check_cct_user; then
        local cct_home
        cct_home=$(getent passwd "$CCT_USER" | cut -d: -f6) || cct_home="unknown"
        print_status "PASS" "User: $CCT_USER" "exists (home: $cct_home)"
    else
        print_status "FAIL" "User: $CCT_USER" "does not exist"
        mark_critical
    fi
}

# Check agent heartbeat status
check_heartbeat() {
    print_section "Agent Heartbeat"

    if [[ -f "$HEARTBEAT_FILE" ]]; then
        local age status session
        age=$(get_heartbeat_age)
        status=$(get_heartbeat_status)
        session=$(get_session_id)

        if (( age < HEARTBEAT_TIMEOUT )); then
            print_status "PASS" "Heartbeat" "age=${age}s status=$status session=$session"
        else
            print_status "WARN" "Heartbeat" "stale (age=${age}s > ${HEARTBEAT_TIMEOUT}s timeout)"
            mark_warning
        fi
    else
        print_status "WARN" "Heartbeat" "file not found: $HEARTBEAT_FILE"
        # Not critical - agent may not have started yet
    fi
}

# Check agent process
check_agent_process() {
    print_section "Agent Process"

    if is_agent_running; then
        local pid
        pid=$(get_agent_pid)
        print_status "PASS" "Agent process" "running (PID: $pid)"
    else
        print_status "WARN" "Agent process" "not running"
        # Not critical - may be between sessions
    fi
}

# ============================================================================
# Main Execution
# ============================================================================

main() {
    # Load configuration
    load_cct_config

    # Print header
    if [[ "$QUIET" != true ]]; then
        echo "============================================"
        echo "'Claude, Code Thyself' Health Check"
        echo "Hostname: $(get_hostname)"
        echo "Time:     $(get_timestamp)"
        echo "============================================"
    fi

    # Run all checks
    check_disk_space
    check_memory
    check_directories
    check_tools
    check_users
    check_claude_mem
    check_heartbeat
    check_agent_process

    # Print summary
    if [[ "$QUIET" != true ]]; then
        echo ""
        echo "============================================"
        echo "Summary"
        echo "============================================"
    fi

    if [[ "$HAS_CRITICAL" == true ]]; then
        if [[ "$QUIET" != true ]]; then
            echo "Result: CRITICAL - System has critical issues that need attention"
        fi
        log_cct "ERROR" "Health check completed with CRITICAL issues"
        exit 2
    elif [[ "$HAS_WARNINGS" == true ]]; then
        if [[ "$QUIET" != true ]]; then
            echo "Result: WARNING - System has warnings but is operational"
        fi
        log_cct "WARN" "Health check completed with warnings"
        exit 1
    else
        if [[ "$QUIET" != true ]]; then
            echo "Result: HEALTHY - All checks passed"
        fi
        log_cct "INFO" "Health check completed successfully"
        exit 0
    fi
}

main
