#!/bin/bash
# tool-common.sh - Shared functions for 'Claude, Code Thyself' tools
#
# Source this file in tools:
#   source "${BASH_SOURCE[0]%/*}/lib/tool-common.sh"
#   load_tool_config

# Prevent double-sourcing
[[ -n "${_TOOL_COMMON_LOADED:-}" ]] && return 0
_TOOL_COMMON_LOADED=1

# load_tool_config - Initialize environment variables with defaults
# Sets: CLAUDE_CODE_THYSELF_HOME, CLAUDE_CODE_THYSELF_LOG_DIR, CLAUDE_CODE_THYSELF_STATE_DIR
load_tool_config() {
    # Home directory for 'Claude, Code Thyself' installation
    export CLAUDE_CODE_THYSELF_HOME="${CLAUDE_CODE_THYSELF_HOME:-/opt/claude-code-thyself}"

    # Log directory for audit logs
    export CLAUDE_CODE_THYSELF_LOG_DIR="${CLAUDE_CODE_THYSELF_LOG_DIR:-/var/log/claude-code-thyself}"

    # State directory for runtime state files
    export CLAUDE_CODE_THYSELF_STATE_DIR="${CLAUDE_CODE_THYSELF_HOME}/state"

    # Ensure state directory exists
    if [[ ! -d "$CLAUDE_CODE_THYSELF_STATE_DIR" ]]; then
        mkdir -p "$CLAUDE_CODE_THYSELF_STATE_DIR" 2>/dev/null || true
    fi
}

# audit - Append entry to audit log
# Usage: audit <tool_name> <action> [details...]
# Example: audit "heartbeat" "update" "status=ok task=testing"
audit() {
    local tool_name="${1:-unknown}"
    shift
    local message="$*"
    local audit_file="${CLAUDE_CODE_THYSELF_LOG_DIR}/audit.log"
    local session_id="${AGENT_SESSION_ID:-unknown}"

    # Ensure log directory exists
    if [[ ! -d "$CLAUDE_CODE_THYSELF_LOG_DIR" ]]; then
        mkdir -p "$CLAUDE_CODE_THYSELF_LOG_DIR" 2>/dev/null || return 0
    fi

    # Append to audit log (fail silently if cannot write)
    echo "$(date -Iseconds) [$session_id] $tool_name: $message" >> "$audit_file" 2>/dev/null || true
}

# require_file - Check if file exists, create with optional content if not
# Usage: require_file <filepath> [initial_content]
# Example: require_file "/path/to/file.txt" "# Header\n"
require_file() {
    local filepath="$1"
    local initial_content="${2:-}"
    local dirpath
    dirpath="$(dirname "$filepath")"

    # Ensure parent directory exists
    if [[ ! -d "$dirpath" ]]; then
        mkdir -p "$dirpath" 2>/dev/null || {
            echo "ERROR: Cannot create directory: $dirpath" >&2
            return 1
        }
    fi

    # Create file if it doesn't exist
    if [[ ! -f "$filepath" ]]; then
        if [[ -n "$initial_content" ]]; then
            printf '%b' "$initial_content" > "$filepath" 2>/dev/null || {
                echo "ERROR: Cannot create file: $filepath" >&2
                return 1
            }
        else
            touch "$filepath" 2>/dev/null || {
                echo "ERROR: Cannot create file: $filepath" >&2
                return 1
            }
        fi
    fi

    return 0
}

# die - Print error message and exit
# Usage: die <message> [exit_code]
die() {
    echo "ERROR: $1" >&2
    exit "${2:-1}"
}

# require_command - Check if a command is available
# Usage: require_command <command_name>
require_command() {
    local cmd="$1"
    if ! command -v "$cmd" &>/dev/null; then
        die "Required command not found: $cmd"
    fi
}

# json_escape - Escape a string for JSON
# Usage: json_escape "string with \"quotes\" and newlines"
json_escape() {
    local str="$1"
    # Use jq for proper JSON escaping if available
    if command -v jq &>/dev/null; then
        printf '%s' "$str" | jq -Rs '.'
    else
        # Fallback: basic escaping
        str="${str//\\/\\\\}"
        str="${str//\"/\\\"}"
        str="${str//$'\n'/\\n}"
        str="${str//$'\t'/\\t}"
        printf '"%s"' "$str"
    fi
}
