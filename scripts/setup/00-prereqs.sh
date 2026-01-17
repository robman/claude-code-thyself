#!/bin/bash
# 00-prereqs.sh - Install system dependencies for 'Claude, Code Thyself'
#
# This script installs all required system packages and verifies
# that the admin user exists and has sudo privileges.
#
# Usage: ./00-prereqs.sh
#
# Prerequisites: Must be run by a user with sudo privileges

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
source "${SCRIPT_DIR}/lib/common.sh"

print_header "00-prereqs.sh - Install System Dependencies"

# Load configuration
load_config

# Verify sudo access
require_sudo

# Check admin user exists
log_step "Checking admin user: ${CLAUDE_CODE_THYSELF_ADMIN_USER}"
if ! check_user_exists "${CLAUDE_CODE_THYSELF_ADMIN_USER}"; then
    log_error "Admin user '${CLAUDE_CODE_THYSELF_ADMIN_USER}' does not exist."
    log_error "Please create this user or update CLAUDE_CODE_THYSELF_ADMIN_USER in the config."
    exit 1
fi

# Verify admin user has sudo
log_step "Verifying admin user has sudo privileges"
if ! sudo -u "${CLAUDE_CODE_THYSELF_ADMIN_USER}" sudo -v 2>/dev/null; then
    log_error "Admin user '${CLAUDE_CODE_THYSELF_ADMIN_USER}' does not have sudo privileges."
    exit 1
fi
log_info "Admin user '${CLAUDE_CODE_THYSELF_ADMIN_USER}' verified with sudo access."

# Update package lists
log_step "Updating package lists"
sudo apt-get update

# Install core dependencies
log_step "Installing core system packages"

# List of required packages
PACKAGES=(
    git
    curl
    jq
    unzip
    sqlite3
    python3
    python3-pip
    python3-venv
    nodejs
    npm
    tmux
    iptables
    quota
    quotatool
)

# Check which packages are already installed
PACKAGES_TO_INSTALL=()
for pkg in "${PACKAGES[@]}"; do
    if dpkg -l "$pkg" &>/dev/null; then
        log_info "Package already installed: $pkg"
    else
        PACKAGES_TO_INSTALL+=("$pkg")
    fi
done

# Install missing packages
if [[ ${#PACKAGES_TO_INSTALL[@]} -gt 0 ]]; then
    log_info "Installing packages: ${PACKAGES_TO_INSTALL[*]}"
    sudo apt-get install -y "${PACKAGES_TO_INSTALL[@]}"
else
    log_info "All required packages are already installed."
fi

# Verify installations
log_step "Verifying installed packages"

verify_command() {
    local cmd="$1"
    local name="${2:-$1}"
    if command_exists "$cmd"; then
        log_info "$name: OK"
    else
        log_error "$name: FAILED - command not found: $cmd"
        return 1
    fi
}

verify_command git "Git"
verify_command curl "cURL"
verify_command jq "jq"
verify_command sqlite3 "SQLite3"
verify_command python3 "Python3"
verify_command pip3 "pip3"
verify_command node "Node.js"
verify_command npm "npm"
verify_command iptables "iptables"
verify_command quota "quota tools"

print_separator
log_info "00-prereqs.sh completed successfully."
print_separator
