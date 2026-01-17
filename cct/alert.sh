#!/bin/bash
# alert.sh - Send notifications for critical events
#
# Usage: ./alert.sh <level> <message>
#
# Levels: info, warn, critical
#
# Notification methods (configurable):
#   - Log to file (always)
#   - Email (if CLAUDE_CODE_THYSELF_ALERT_EMAIL is set)
#   - Webhook (if CLAUDE_CODE_THYSELF_ALERT_WEBHOOK is set)
#
# Environment variables:
#   CLAUDE_CODE_THYSELF_ALERT_EMAIL    - Email address for notifications
#   CLAUDE_CODE_THYSELF_ALERT_WEBHOOK  - Webhook URL for JSON POST notifications
#   CLAUDE_CODE_THYSELF_LOG_DIR        - Directory for log files (default: /var/log/agent)

set -euo pipefail

# Determine script directory and source common functions
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=lib/cct-common.sh
source "${SCRIPT_DIR}/lib/cct-common.sh"

# ============================================================================
# Usage and Argument Parsing
# ============================================================================

usage() {
    cat <<EOF
Usage: $(basename "$0") <level> <message>

Send notifications for critical events.

Arguments:
    level       Alert level: info, warn, or critical
    message     Alert message to send

Notification methods:
    - Log to file (always): \$CLAUDE_CODE_THYSELF_LOG_DIR/alerts.log
    - Email (if CLAUDE_CODE_THYSELF_ALERT_EMAIL is set)
    - Webhook (if CLAUDE_CODE_THYSELF_ALERT_WEBHOOK is set)

Examples:
    $(basename "$0") info "Agent started successfully"
    $(basename "$0") warn "Heartbeat delayed by 60 seconds"
    $(basename "$0") critical "Agent failed to start after 3 attempts"
EOF
    exit 1
}

# Parse arguments
if [[ $# -lt 2 ]]; then
    usage
fi

LEVEL="$1"
shift
MESSAGE="$*"

# Validate level
case "$LEVEL" in
    info|warn|critical)
        ;;
    *)
        echo "Error: Invalid level '$LEVEL'. Must be: info, warn, or critical" >&2
        exit 1
        ;;
esac

# ============================================================================
# Alert Configuration
# ============================================================================

# Load configuration
load_cct_config

# Get system information for alerts
TIMESTAMP="$(get_timestamp)"
HOSTNAME="$(get_hostname)"
UNIX_TIMESTAMP="$(get_unix_timestamp)"

# Alert destinations
ALERT_EMAIL="${CLAUDE_CODE_THYSELF_ALERT_EMAIL:-}"
ALERT_WEBHOOK="${CLAUDE_CODE_THYSELF_ALERT_WEBHOOK:-}"

# Ensure alerts log directory exists
ALERTS_LOG="${LOG_DIR}/alerts.log"
if [[ ! -d "$LOG_DIR" ]]; then
    mkdir -p "$LOG_DIR" 2>/dev/null || true
fi

# ============================================================================
# Alert Functions
# ============================================================================

# Format level for display with consistent width
format_level() {
    local level="$1"
    case "$level" in
        info)     echo "INFO    " ;;
        warn)     echo "WARN    " ;;
        critical) echo "CRITICAL" ;;
        *)        echo "UNKNOWN " ;;
    esac
}

# Log alert to file (always done)
log_alert() {
    local formatted_level
    formatted_level="$(format_level "$LEVEL")"
    local log_line="[$TIMESTAMP] [$formatted_level] [host=$HOSTNAME] $MESSAGE"

    # Append to alerts log
    echo "$log_line" >> "$ALERTS_LOG" 2>/dev/null || {
        echo "Warning: Failed to write to alerts log: $ALERTS_LOG" >&2
    }

    # Also log to cct log
    log_cct "ALERT" "[$LEVEL] $MESSAGE"

    # Echo to stdout for caller visibility
    echo "$log_line"
}

# Send email alert if configured
send_email_alert() {
    if [[ -z "$ALERT_EMAIL" ]]; then
        return 0
    fi

    # Check if mail command is available
    if ! command_exists mail; then
        log_cct "WARN" "Email alert configured but 'mail' command not available"
        return 1
    fi

    local subject="[claude-code-thyself] [$LEVEL] Alert from $HOSTNAME"
    local body
    body=$(cat <<EOF
'Claude, Code Thyself' Alert

Timestamp: $TIMESTAMP
Hostname:  $HOSTNAME
Level:     $LEVEL
Message:   $MESSAGE

--
This is an automated alert from 'Claude, Code Thyself'.
EOF
)

    # Attempt to send email
    if echo "$body" | mail -s "$subject" "$ALERT_EMAIL" 2>/dev/null; then
        log_cct "INFO" "Email alert sent to $ALERT_EMAIL"
        return 0
    else
        log_cct "WARN" "Failed to send email alert to $ALERT_EMAIL"
        return 1
    fi
}

# Send webhook alert if configured
send_webhook_alert() {
    if [[ -z "$ALERT_WEBHOOK" ]]; then
        return 0
    fi

    # Check if curl is available
    if ! command_exists curl; then
        log_cct "WARN" "Webhook alert configured but 'curl' command not available"
        return 1
    fi

    # Build JSON payload
    local json_payload
    json_payload=$(cat <<EOF
{
    "timestamp": "$TIMESTAMP",
    "unix_timestamp": $UNIX_TIMESTAMP,
    "hostname": "$HOSTNAME",
    "level": "$LEVEL",
    "message": "$MESSAGE",
    "source": "claude-code-thyself"
}
EOF
)

    # Send POST request to webhook
    local http_code
    http_code=$(curl -s -o /dev/null -w "%{http_code}" \
        -X POST \
        -H "Content-Type: application/json" \
        -d "$json_payload" \
        --max-time 10 \
        "$ALERT_WEBHOOK" 2>/dev/null) || http_code="000"

    if [[ "$http_code" =~ ^2[0-9][0-9]$ ]]; then
        log_cct "INFO" "Webhook alert sent successfully (HTTP $http_code)"
        return 0
    else
        log_cct "WARN" "Webhook alert failed (HTTP $http_code)"
        return 1
    fi
}

# ============================================================================
# Main Execution
# ============================================================================

main() {
    local exit_code=0

    # Always log to file
    log_alert

    # Send email if configured
    if [[ -n "$ALERT_EMAIL" ]]; then
        send_email_alert || exit_code=1
    fi

    # Send webhook if configured
    if [[ -n "$ALERT_WEBHOOK" ]]; then
        send_webhook_alert || exit_code=1
    fi

    return $exit_code
}

main
