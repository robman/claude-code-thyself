#!/bin/bash
# Common functions for 'Claude, Code Thyself' setup scripts
# Source this file in setup scripts: source "$(dirname "$0")/lib/common.sh"

set -euo pipefail

# Colors for output
readonly COLOR_RED='\033[0;31m'
readonly COLOR_GREEN='\033[0;32m'
readonly COLOR_YELLOW='\033[0;33m'
readonly COLOR_BLUE='\033[0;34m'
readonly COLOR_RESET='\033[0m'

# Logging functions
log_info() {
    echo -e "${COLOR_GREEN}[INFO]${COLOR_RESET} $*"
}

log_warn() {
    echo -e "${COLOR_YELLOW}[WARN]${COLOR_RESET} $*" >&2
}

log_error() {
    echo -e "${COLOR_RED}[ERROR]${COLOR_RESET} $*" >&2
}

log_step() {
    echo -e "${COLOR_BLUE}[STEP]${COLOR_RESET} $*"
}

# Load configuration file
# Searches in order: $CLAUDE_CODE_THYSELF_CONFIG, /etc/claude-code-thyself.conf, ../config/claude-code-thyself.conf
load_config() {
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

    if [[ -z "$config_file" ]]; then
        log_error "Configuration file not found."
        log_error "Searched locations:"
        log_error "  - \$CLAUDE_CODE_THYSELF_CONFIG (env var)"
        log_error "  - /etc/claude-code-thyself.conf"
        log_error "  - ${script_dir}/../config/claude-code-thyself.conf"
        log_error "  - ${script_dir}/../../config/claude-code-thyself.conf"
        return 1
    fi

    log_info "Loading configuration from: $config_file"
    # shellcheck source=/dev/null
    source "$config_file"

    # Export loaded variables for child processes
    export CLAUDE_CODE_THYSELF_ADMIN_USER
    export CLAUDE_CODE_THYSELF_HOME
    export CLAUDE_CODE_THYSELF_LOG_DIR
    export CLAUDE_CODE_THYSELF_REPO_SOURCE
    export CLAUDE_CODE_THYSELF_AGENT_HOME
    export CLAUDE_MEM_PORT
    export ANTHROPIC_API_KEY
}

# Check if current user can use sudo
require_sudo() {
    if ! sudo -v 2>/dev/null; then
        log_error "This script requires sudo privileges."
        log_error "Please run as a user with sudo access."
        return 1
    fi
    log_info "Sudo access verified."
}

# Check if a user exists
check_user_exists() {
    local username="$1"
    if id "$username" &>/dev/null; then
        return 0
    else
        return 1
    fi
}

# Create directory with specified owner:group and mode
# Usage: ensure_directory <path> <owner:group> <mode>
ensure_directory() {
    local dir_path="$1"
    local ownership="$2"
    local mode="$3"

    if [[ ! -d "$dir_path" ]]; then
        log_info "Creating directory: $dir_path"
        sudo mkdir -p "$dir_path"
    else
        log_info "Directory exists: $dir_path"
    fi

    log_info "  Setting ownership to $ownership"
    sudo chown "$ownership" "$dir_path"

    log_info "  Setting mode to $mode"
    sudo chmod "$mode" "$dir_path"
}

# Validate required configuration values are set
validate_required_config() {
    local missing=0

    if [[ -z "${CLAUDE_CODE_THYSELF_REPO_SOURCE:-}" ]]; then
        log_error "CLAUDE_CODE_THYSELF_REPO_SOURCE is required but not set"
        missing=1
    fi

    if [[ -z "${ANTHROPIC_API_KEY:-}" ]]; then
        log_error "ANTHROPIC_API_KEY is required but not set"
        missing=1
    fi

    if [[ $missing -eq 1 ]]; then
        return 1
    fi

    log_info "Required configuration values validated."
    return 0
}

# Check if a command exists
command_exists() {
    command -v "$1" &>/dev/null
}

# Print a separator line
print_separator() {
    echo "============================================"
}

# Print script header
print_header() {
    local script_name="$1"
    print_separator
    echo "$script_name"
    print_separator
}
