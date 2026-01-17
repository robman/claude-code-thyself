#!/bin/bash
# 03-clone-repo.sh - Clone the source repository as a bare git repo
#
# Clones CLAUDE_CODE_THYSELF_REPO_SOURCE as a bare repository to serve as the
# local "origin" that the agent pushes to and pulls from.
#
# Usage: ./03-clone-repo.sh [--force]
#
# Options:
#   --force    Remove existing origin.git and re-clone
#
# Prerequisites:
#   - Must be run by a user with sudo privileges
#   - CLAUDE_CODE_THYSELF_REPO_SOURCE must be set in config
#   - Directory structure must exist (run 02-directories.sh first)

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
source "${SCRIPT_DIR}/lib/common.sh"

print_header "03-clone-repo.sh - Clone Source Repository"

# Parse arguments
FORCE_RECLONE=0
while [[ $# -gt 0 ]]; do
    case $1 in
        --force)
            FORCE_RECLONE=1
            shift
            ;;
        *)
            log_error "Unknown option: $1"
            log_error "Usage: $0 [--force]"
            exit 1
            ;;
    esac
done

# Load configuration
load_config

# Verify sudo access
require_sudo

# Verify required config
log_step "Validating configuration"
if [[ -z "${CLAUDE_CODE_THYSELF_REPO_SOURCE:-}" ]]; then
    log_error "CLAUDE_CODE_THYSELF_REPO_SOURCE is not set in configuration."
    log_error "Please set this to the git URL of the agent source code."
    exit 1
fi
log_info "Source repository: ${CLAUDE_CODE_THYSELF_REPO_SOURCE}"

# Define paths
ORIGIN_DIR="${CLAUDE_CODE_THYSELF_HOME}/repos/origin.git"

# Check if origin.git already exists (use sudo since it may be owned by cct:agent)
log_step "Checking for existing repository"
if sudo test -d "$ORIGIN_DIR"; then
    if [[ $FORCE_RECLONE -eq 1 ]]; then
        log_warn "Removing existing origin.git (--force specified)"
        sudo rm -rf "$ORIGIN_DIR"
    else
        log_info "origin.git already exists at: $ORIGIN_DIR"
        log_info ""
        log_info "Options:"
        log_info "  1. Skip: Repository already cloned, no action needed"
        log_info "  2. Re-clone: Run with --force to remove and re-clone"
        log_info ""

        # Interactive prompt if running in terminal
        if [[ -t 0 ]]; then
            read -rp "Skip cloning? [Y/n] " response
            case "$response" in
                [nN][oO]|[nN])
                    log_info "To re-clone, run: $0 --force"
                    exit 0
                    ;;
                *)
                    log_info "Skipping clone - repository already exists."
                    print_separator
                    log_info "03-clone-repo.sh completed (skipped - already exists)."
                    print_separator
                    exit 0
                    ;;
            esac
        else
            # Non-interactive: skip by default
            log_info "Non-interactive mode: skipping (use --force to re-clone)"
            print_separator
            log_info "03-clone-repo.sh completed (skipped - already exists)."
            print_separator
            exit 0
        fi
    fi
fi

# Ensure repos directory exists
if [[ ! -d "${CLAUDE_CODE_THYSELF_HOME}/repos" ]]; then
    log_error "Repos directory does not exist: ${CLAUDE_CODE_THYSELF_HOME}/repos"
    log_error "Run 02-directories.sh first."
    exit 1
fi

# Clone as bare repository
log_step "Cloning repository as bare repo"
log_info "Source: ${CLAUDE_CODE_THYSELF_REPO_SOURCE}"
log_info "Target: ${ORIGIN_DIR}"

# Clone as current user to preserve SSH agent forwarding, then move to final location
# This avoids issues with sudo not having access to SSH_AUTH_SOCK
TEMP_CLONE_DIR=$(mktemp -d)
log_info "Cloning to temporary directory (preserves SSH agent)..."
git clone --bare "${CLAUDE_CODE_THYSELF_REPO_SOURCE}" "${TEMP_CLONE_DIR}/origin.git"

log_info "Moving to final location..."
sudo mv "${TEMP_CLONE_DIR}/origin.git" "${ORIGIN_DIR}"
rmdir "${TEMP_CLONE_DIR}" 2>/dev/null || true

# Set ownership
log_step "Setting ownership and permissions"
sudo chown -R cct:agent "${ORIGIN_DIR}"
sudo chmod 770 "${ORIGIN_DIR}"

# Verify clone (use sudo since ownership changed to cct:agent)
log_step "Verifying cloned repository"
if sudo test -d "${ORIGIN_DIR}/objects" && sudo test -d "${ORIGIN_DIR}/refs"; then
    log_info "Repository structure verified."
else
    log_error "Repository clone appears incomplete."
    exit 1
fi

# Display repository info
log_info ""
log_info "Repository details:"
log_info "  Path: ${ORIGIN_DIR}"
log_info "  Type: bare"
sudo ls -la "${ORIGIN_DIR}/"

# Show branches
log_info ""
log_info "Branches in repository:"
sudo git --git-dir="${ORIGIN_DIR}" branch -a 2>/dev/null || log_warn "No branches found (may be empty repo)"

print_separator
log_info "03-clone-repo.sh completed successfully."
log_info ""
log_info "The bare repository is ready at: ${ORIGIN_DIR}"
log_info "Agent can clone from this local origin."
print_separator
