#!/bin/bash
# 02-directories.sh - Create directory structure for 'Claude, Code Thyself'
#
# Creates all required directories with proper ownership and permissions
#
# Usage: ./02-directories.sh
#
# Prerequisites:
#   - Must be run by a user with sudo privileges
#   - Users 'cct' and 'agent' must exist (run 01-users.sh first)

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
source "${SCRIPT_DIR}/lib/common.sh"

print_header "02-directories.sh - Create Directory Structure"

# Load configuration
load_config

# Verify sudo access
require_sudo

# Verify required users exist
log_step "Verifying required users exist"
if ! check_user_exists "cct"; then
    log_error "User 'cct' does not exist. Run 01-users.sh first."
    exit 1
fi
if ! check_user_exists "agent"; then
    log_error "User 'agent' does not exist. Run 01-users.sh first."
    exit 1
fi
log_info "Required users verified."

# Create main directory structure
#
# Path                                       Owner:Group  Mode
# /opt/claude-code-thyself/                  cct:cct      755
# /opt/claude-code-thyself/cct/              cct:cct      750
# /opt/claude-code-thyself/tools/            cct:cct      755
# /opt/claude-code-thyself/repos/origin.git/ cct:agent    770
# /opt/claude-code-thyself/state/            cct:agent    770
# /opt/claude-code-thyself/memory-layer/     cct:agent    750
# /opt/claude-code-thyself/memory-layer/data/ cct:agent   770
# /opt/claude-code-thyself/config/           cct:cct      755
# /home/agent/                               agent:agent  750
# /home/agent/dev/                           agent:agent  755
# /var/log/claude-code-thyself/              cct:cct      755

log_step "Creating CLAUDE_CODE_THYSELF_HOME directory structure"

# Main installation directory
ensure_directory "${CLAUDE_CODE_THYSELF_HOME}" "cct:cct" "755"

# CCT daemon scripts directory
ensure_directory "${CLAUDE_CODE_THYSELF_HOME}/cct" "cct:cct" "750"

# Tools directory (agent can execute only)
ensure_directory "${CLAUDE_CODE_THYSELF_HOME}/tools" "cct:cct" "755"

# Repositories directory
ensure_directory "${CLAUDE_CODE_THYSELF_HOME}/repos" "cct:agent" "770"

# Initialize SDK origin bare repo if not exists
SDK_ORIGIN_GIT="${CLAUDE_CODE_THYSELF_HOME}/repos/sdk-origin.git"
if [[ ! -d "$SDK_ORIGIN_GIT" ]]; then
    log_info "Initializing SDK bare repository: $SDK_ORIGIN_GIT"
    sudo mkdir -p "$SDK_ORIGIN_GIT"
    sudo git init --bare "$SDK_ORIGIN_GIT"
    sudo chown -R cct:agent "$SDK_ORIGIN_GIT"
    sudo chmod -R 770 "$SDK_ORIGIN_GIT"
fi

# State directory (shared between cct and agent)
ensure_directory "${CLAUDE_CODE_THYSELF_HOME}/state" "cct:agent" "770"

# Memory layer directories
ensure_directory "${CLAUDE_CODE_THYSELF_HOME}/memory-layer" "cct:agent" "750"
ensure_directory "${CLAUDE_CODE_THYSELF_HOME}/memory-layer/data" "cct:agent" "770"
ensure_directory "${CLAUDE_CODE_THYSELF_HOME}/memory-layer/data/backups" "cct:agent" "770"
ensure_directory "${CLAUDE_CODE_THYSELF_HOME}/memory-layer/config" "cct:agent" "750"

# Config directories
ensure_directory "${CLAUDE_CODE_THYSELF_HOME}/config" "cct:cct" "755"
ensure_directory "${CLAUDE_CODE_THYSELF_HOME}/config/prompts" "cct:cct" "755"

# Logs directory within installation
ensure_directory "${CLAUDE_CODE_THYSELF_HOME}/logs" "cct:cct" "755"

log_step "Creating agent home directory structure"

# Agent home directory
ensure_directory "${CLAUDE_CODE_THYSELF_AGENT_HOME}" "agent:agent" "750"

# Agent development directory
ensure_directory "${CLAUDE_CODE_THYSELF_AGENT_HOME}/dev" "agent:agent" "755"

log_step "Creating system log directory"

# System log directory - agent needs to write audit.log and session logs
ensure_directory "${CLAUDE_CODE_THYSELF_LOG_DIR}" "cct:agent" "775"
ensure_directory "${CLAUDE_CODE_THYSELF_LOG_DIR}/sessions" "cct:agent" "775"

# Create audit.log with correct permissions (writable by agent)
AUDIT_LOG="${CLAUDE_CODE_THYSELF_LOG_DIR}/audit.log"
if [[ ! -f "$AUDIT_LOG" ]]; then
    sudo touch "$AUDIT_LOG"
fi
sudo chown "cct:agent" "$AUDIT_LOG"
sudo chmod 664 "$AUDIT_LOG"

# Display created structure
log_step "Directory structure created"
log_info ""
log_info "Installation directories (${CLAUDE_CODE_THYSELF_HOME}):"
sudo ls -la "${CLAUDE_CODE_THYSELF_HOME}/"

log_info ""
log_info "Agent home (${CLAUDE_CODE_THYSELF_AGENT_HOME}):"
sudo ls -la "${CLAUDE_CODE_THYSELF_AGENT_HOME}/"

log_info ""
log_info "Log directory (${CLAUDE_CODE_THYSELF_LOG_DIR}):"
sudo ls -la "${CLAUDE_CODE_THYSELF_LOG_DIR}/"

print_separator
log_info "02-directories.sh completed successfully."
print_separator
