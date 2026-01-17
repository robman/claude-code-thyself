#!/bin/bash
# commit-stability.sh - Track session stability per commit
# Source this file from monitor.sh
#
# This library tracks how stable each commit is by counting restarts
# and identifying when a commit should be considered healthy vs unstable.
#
# A commit is considered unstable if:
# - The session crashes (non-clean exit)
# - The session times out
# - The session runs for less than 60 seconds
#
# After 3 failures on the same commit, record_session_end returns 1
# to signal that a rollback is needed.

set -euo pipefail

# State file location (will be set after sourcing cct-common.sh)
STABILITY_FILE="${STATE_DIR}/commit-stability.json"

# Initialize stability tracking - create state file if missing
init_stability_tracking() {
    if [[ ! -f "$STABILITY_FILE" ]]; then
        echo '{"restart_counts": {}, "last_healthy": null}' > "$STABILITY_FILE"
    fi
}

# Record a session ending
# Usage: record_session_end <commit> <exit_type> <duration_sec>
# exit_type: "clean" | "crash" | "timeout"
# Returns: 0 if OK, 1 if rollback needed (>= 3 failures)
record_session_end() {
    local commit="$1"
    local exit_type="$2"
    local duration_sec="$3"

    # Short session (< 60s) or abnormal exit = potential bad commit
    if [[ "$exit_type" != "clean" ]] || [[ "$duration_sec" -lt 60 ]]; then
        # Increment restart count
        local count
        count=$(jq -r ".restart_counts[\"$commit\"] // 0" "$STABILITY_FILE")
        count=$((count + 1))

        # Update file
        local tmp_file="${STABILITY_FILE}.tmp"
        jq ".restart_counts[\"$commit\"] = $count" "$STABILITY_FILE" > "$tmp_file"
        mv "$tmp_file" "$STABILITY_FILE"

        log_cct "INFO" "Commit $commit: restart count = $count"

        if [[ $count -ge 3 ]]; then
            log_cct "WARN" "Commit $commit unstable after $count failures"
            return 1  # Signal rollback needed
        fi
    else
        # Healthy session - bless this commit
        local tmp_file="${STABILITY_FILE}.tmp"
        jq ".last_healthy = \"$commit\" | .restart_counts[\"$commit\"] = 0" "$STABILITY_FILE" > "$tmp_file"
        mv "$tmp_file" "$STABILITY_FILE"

        # Also write simple file for easy access by rollback.sh
        echo "$commit" > "${STATE_DIR}/last_healthy_commit"
        log_cct "INFO" "Commit $commit marked healthy"
    fi

    return 0
}

# Get the last healthy commit
get_last_healthy_commit() {
    if [[ -f "${STATE_DIR}/last_healthy_commit" ]]; then
        cat "${STATE_DIR}/last_healthy_commit"
    else
        jq -r '.last_healthy // empty' "$STABILITY_FILE" 2>/dev/null || echo ""
    fi
}

# Get restart count for a commit
get_restart_count() {
    local commit="$1"
    jq -r ".restart_counts[\"$commit\"] // 0" "$STABILITY_FILE" 2>/dev/null || echo "0"
}
