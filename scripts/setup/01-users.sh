#!/bin/bash
# 01-users.sh - Create system users for 'Claude, Code Thyself'
#
# Creates the following users:
#   - cct: System user, owns trusted infrastructure
#   - agent: System user, runs Claude SDK instance (restricted)
#
# Usage: ./01-users.sh
#
# Prerequisites: Must be run by a user with sudo privileges

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
source "${SCRIPT_DIR}/lib/common.sh"

print_header "01-users.sh - Create System Users"

# Load configuration
load_config

# Verify sudo access
require_sudo

# Create cct user
log_step "Creating cct user"
if check_user_exists "cct"; then
    log_info "User 'cct' already exists - skipping creation."
else
    log_info "Creating user 'cct'..."
    sudo useradd \
        --system \
        --home-dir "${CLAUDE_CODE_THYSELF_HOME}" \
        --shell /bin/bash \
        --create-home \
        cct
    log_info "User 'cct' created successfully."
fi

# Display cct user info
log_info "cct user details:"
id cct

# Create agent user
log_step "Creating agent user"
if check_user_exists "agent"; then
    log_info "User 'agent' already exists - skipping creation."
else
    log_info "Creating user 'agent'..."
    sudo useradd \
        --system \
        --home-dir "${CLAUDE_CODE_THYSELF_AGENT_HOME}" \
        --shell /bin/bash \
        --create-home \
        agent
    log_info "User 'agent' created successfully."
fi

# Display agent user info
log_info "Agent user details:"
id agent

# Add cct to agent group
log_step "Adding cct to agent group"
if groups cct | grep -q '\bagent\b'; then
    log_info "cct is already in agent group - skipping."
else
    sudo usermod -aG agent cct
    log_info "Added cct to agent group."
fi

# Add admin user to agent group (for repo sync access)
log_step "Adding admin user to agent group"
if groups "${CLAUDE_CODE_THYSELF_ADMIN_USER}" | grep -q '\bagent\b'; then
    log_info "Admin user '${CLAUDE_CODE_THYSELF_ADMIN_USER}' is already in agent group - skipping."
else
    sudo usermod -aG agent "${CLAUDE_CODE_THYSELF_ADMIN_USER}"
    log_info "Added '${CLAUDE_CODE_THYSELF_ADMIN_USER}' to agent group."
    log_warn "NOTE: You may need to log out and back in for group changes to take effect."
fi

# Verify group memberships
log_info "cct group memberships:"
groups cct
log_info "Admin user group memberships:"
groups "${CLAUDE_CODE_THYSELF_ADMIN_USER}"

# Configure sudoers for cct to run commands as agent
log_step "Configuring sudoers for cct"
SUDOERS_FILE="/etc/sudoers.d/claude-code-thyself"
if [[ -f "$SUDOERS_FILE" ]]; then
    log_info "Sudoers file already exists: $SUDOERS_FILE"
    log_info "If cct cannot kill agent processes, delete this file and re-run setup:"
    log_info "  sudo rm $SUDOERS_FILE && ./scripts/setup/01-users.sh"
else
    log_info "Creating sudoers file: $SUDOERS_FILE"
    sudo tee "$SUDOERS_FILE" > /dev/null <<'EOF'
# 'Claude, Code Thyself' sudoers configuration
# Allows cct user to run commands as agent user without password
# and to kill agent user's processes

# Run commands as agent user
cct ALL=(agent) NOPASSWD: ALL

# Kill agent processes (requires root to kill another user's processes)
cct ALL=(root) NOPASSWD: /usr/bin/kill, /usr/bin/pkill
EOF
    sudo chmod 440 "$SUDOERS_FILE"
    log_info "Sudoers configured: cct can sudo to agent without password"
fi

# Verify sudoers syntax
if sudo visudo -cf "$SUDOERS_FILE" >/dev/null 2>&1; then
    log_info "Sudoers syntax verified OK"
else
    log_error "Sudoers syntax error! Please check: $SUDOERS_FILE"
fi

print_separator
log_info "01-users.sh completed successfully."
log_info ""
log_info "Users created:"
log_info "  - cct (home: ${CLAUDE_CODE_THYSELF_HOME})"
log_info "  - agent (home: ${CLAUDE_CODE_THYSELF_AGENT_HOME})"
print_separator
