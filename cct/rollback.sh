#!/bin/bash
# rollback.sh - Rollback agent repo to known-good state
#
# Usage: ./rollback.sh [--reason "reason for rollback"]
#
# This script:
# 1. Stashes uncommitted work as "cct-recovery-TIMESTAMP"
# 2. Tags the current HEAD as "failed-YYYYMMDD-HHMMSS-<short-hash>"
# 3. Tags any intermediate commits between target and current
# 4. Resets agent repo to last_healthy_commit (or origin/main if not available)
# 5. Records reason to $STATE_DIR/last_rollback_reason
#
# State files written:
#   - last_rollback_reason    - Reason for the rollback
#   - last_rollback_timestamp - Unix timestamp of rollback
#   - last_rollback_target    - Commit hash rolled back to
#   - last_rollback_tag       - Tag name of the failed commit (if created)
#   - last_rollback_stash     - Stash name (if uncommitted work was stashed)
#
# Note: Memory is managed by claude-mem plugin, which maintains its own state.

set -euo pipefail

# Source common library
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
source "${SCRIPT_DIR}/lib/cct-common.sh"

# Load configuration
load_cct_config

# ============================================================================
# Configuration
# ============================================================================

AGENT_HOME="${CLAUDE_CODE_THYSELF_AGENT_HOME:-/home/agent/dev}"

# ============================================================================
# Arguments
# ============================================================================

REASON=""

usage() {
    cat <<EOF
Usage: $(basename "$0") [OPTIONS]

Rollback agent repository to known-good state.

Options:
    --reason TEXT    Reason for rollback (recorded for postmortem)
    --help           Show this help message

Examples:
    $(basename "$0") --reason "Heartbeat timeout after 600s"
    $(basename "$0") --reason "Repeated session failures"

EOF
}

while [[ $# -gt 0 ]]; do
    case $1 in
        --reason)
            REASON="$2"
            shift 2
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

# ============================================================================
# Main Rollback Logic
# ============================================================================

perform_rollback() {
    local reason="${1:-Unknown reason}"
    local timestamp
    timestamp="$(date +%s)"
    local stash_name="cct-recovery-${timestamp}"

    log_cct "INFO" "ROLLBACK: $reason"

    # Step 1: Stash uncommitted work (preserve evidence)
    log_cct "INFO" "Checking for uncommitted work in $AGENT_HOME"

    if [[ ! -d "$AGENT_HOME" ]]; then
        log_cct "ERROR" "Agent home directory does not exist: $AGENT_HOME"
        return 1
    fi

    local has_changes=0
    if ! sudo -u "$AGENT_USER" git -C "$AGENT_HOME" diff --quiet 2>/dev/null; then
        has_changes=1
    fi
    if ! sudo -u "$AGENT_USER" git -C "$AGENT_HOME" diff --cached --quiet 2>/dev/null; then
        has_changes=1
    fi
    # Check for untracked files
    local untracked
    untracked=$(sudo -u "$AGENT_USER" git -C "$AGENT_HOME" ls-files --others --exclude-standard 2>/dev/null | head -1)
    if [[ -n "$untracked" ]]; then
        has_changes=1
    fi

    if [[ $has_changes -eq 1 ]]; then
        log_cct "INFO" "Stashing uncommitted work as: $stash_name"
        # Include untracked files in stash
        if sudo -u "$AGENT_USER" git -C "$AGENT_HOME" stash push -u -m "$stash_name" 2>/dev/null; then
            log_cct "INFO" "Stashed successfully: $stash_name"
            echo "$stash_name" > "${STATE_DIR}/last_rollback_stash"
        else
            log_cct "WARN" "Failed to stash work, continuing with rollback"
        fi
    else
        log_cct "INFO" "Working directory clean, no stash needed"
    fi

    # Step 2: Find rollback target (last_healthy_commit or origin/main fallback)
    local rollback_target
    local target_source

    if [[ -f "${STATE_DIR}/last_healthy_commit" ]]; then
        local healthy_commit
        healthy_commit=$(cat "${STATE_DIR}/last_healthy_commit" 2>/dev/null | tr -d '[:space:]')
        # Validate that the commit exists
        if [[ -n "$healthy_commit" ]] && sudo -u "$AGENT_USER" git -C "$AGENT_HOME" cat-file -e "$healthy_commit" 2>/dev/null; then
            rollback_target="$healthy_commit"
            target_source="from last_healthy_commit"
        fi
    fi

    # Fallback to origin/main if no valid last_healthy_commit
    if [[ -z "${rollback_target:-}" ]]; then
        log_cct "INFO" "No valid last_healthy_commit, fetching from origin"
        sudo -u "$AGENT_USER" git -C "$AGENT_HOME" fetch origin 2>/dev/null || \
            log_cct "WARN" "Failed to fetch from origin"

        rollback_target=$(sudo -u "$AGENT_USER" git -C "$AGENT_HOME" rev-parse origin/main 2>/dev/null) || {
            log_cct "ERROR" "Cannot determine origin/main"
            return 1
        }
        target_source="from origin/main (fallback)"
    fi

    # Get current commit
    local current_commit
    current_commit=$(sudo -u "$AGENT_USER" git -C "$AGENT_HOME" rev-parse HEAD 2>/dev/null) || {
        log_cct "ERROR" "Cannot determine current HEAD"
        return 1
    }

    local current_short="${current_commit:0:7}"
    local target_short="${rollback_target:0:7}"

    log_cct "INFO" "Current commit: $current_short"
    log_cct "INFO" "Rollback target: $target_short ($target_source)"

    # Step 3: Tag failed commits before reset
    local tag_name=""
    if [[ "$current_commit" != "$rollback_target" ]]; then
        # Tag the current HEAD
        local tag_timestamp
        tag_timestamp=$(date +%Y%m%d-%H%M%S)
        tag_name="failed-${tag_timestamp}-${current_short}"

        if sudo -u "$AGENT_USER" git -C "$AGENT_HOME" tag "$tag_name" HEAD 2>/dev/null; then
            log_cct "INFO" "Tagged failed commit as: $tag_name"
        else
            log_cct "WARN" "Failed to tag current commit, continuing with reset"
        fi

        # Tag intermediate commits between target and current (excluding current which we already tagged)
        local intermediate_commits
        intermediate_commits=$(sudo -u "$AGENT_USER" git -C "$AGENT_HOME" rev-list "$rollback_target".."$current_commit" 2>/dev/null | tail -n +2) || true

        if [[ -n "$intermediate_commits" ]]; then
            local idx=1
            while IFS= read -r commit; do
                local commit_short="${commit:0:7}"
                local intermediate_tag="failed-${tag_timestamp}-${commit_short}-intermediate-${idx}"
                if sudo -u "$AGENT_USER" git -C "$AGENT_HOME" tag "$intermediate_tag" "$commit" 2>/dev/null; then
                    log_cct "INFO" "Tagged intermediate commit as: $intermediate_tag"
                else
                    log_cct "WARN" "Failed to tag intermediate commit $commit_short"
                fi
                ((idx++))
            done <<< "$intermediate_commits"
        fi
    else
        log_cct "INFO" "Already at healthy commit, no tag needed"
    fi

    # Step 4: Reset to known good state
    log_cct "INFO" "Checking out main branch"
    sudo -u "$AGENT_USER" git -C "$AGENT_HOME" checkout main 2>/dev/null || {
        log_cct "ERROR" "Failed to checkout main branch"
        return 1
    }

    log_cct "INFO" "Resetting to $target_short"
    sudo -u "$AGENT_USER" git -C "$AGENT_HOME" reset --hard "$rollback_target" 2>/dev/null || {
        log_cct "ERROR" "Failed to reset to $rollback_target"
        return 1
    }

    log_cct "INFO" "Rollback complete"

    # Step 5: Reinstall dependencies (template files and SDK are tracked in git)
    log_cct "INFO" "Reinstalling npm dependencies"
    if sudo -u "$AGENT_USER" bash -c "cd '$AGENT_HOME' && npm install" 2>/dev/null; then
        log_cct "INFO" "Dependencies reinstalled successfully"
    else
        log_cct "WARN" "npm install failed - dependencies may need manual attention"
    fi

    # Record failure to claude-mem (if available)
    # This creates a "SessionFailed" observation that recovery mode can query
    # Observations from failed sessions are preserved (not deleted) - the agent can learn from failures
    local claude_mem_url="${CLAUDE_MEM_URL:-http://localhost:37777}"
    local session_id
    session_id=$(cat "${STATE_DIR}/current_session_id" 2>/dev/null || echo "unknown")

    # Store failure observation via claude-mem API
    local failure_payload
    failure_payload=$(cat <<EOF
{
    "contentSessionId": "${session_id}",
    "tool_name": "SessionFailed",
    "tool_input": {
        "type": "session_failure",
        "reason": "${reason}",
        "failed_commit": "${current_short}",
        "rollback_target": "${target_short}"
    },
    "tool_response": "Session failed and was rolled back. Reason: ${reason}. Failed commit: ${current_short} → Rolled back to: ${target_short}. Previous session observations are preserved for learning.",
    "cwd": "${AGENT_HOME}"
}
EOF
)

    if curl -sf --connect-timeout 2 --max-time 5 \
        -X POST "${claude_mem_url}/api/sessions/observations" \
        -H "Content-Type: application/json" \
        -d "$failure_payload" >/dev/null 2>&1; then
        log_cct "INFO" "Recorded session failure to claude-mem (session: ${session_id})"
    else
        log_cct "WARN" "Could not record failure to claude-mem (service may be unavailable)"
    fi

    # Step 6: Record reason and details for postmortem
    echo "$reason" > "${STATE_DIR}/last_rollback_reason"
    echo "$timestamp" > "${STATE_DIR}/last_rollback_timestamp"
    echo "$rollback_target" > "${STATE_DIR}/last_rollback_target"
    if [[ -n "$tag_name" ]]; then
        echo "$tag_name" > "${STATE_DIR}/last_rollback_tag"
    fi

    return 0
}

# ============================================================================
# Main
# ============================================================================

main() {
    if [[ -z "$REASON" ]]; then
        REASON="Manual rollback at $(date -Iseconds)"
    fi

    perform_rollback "$REASON"
}

main
