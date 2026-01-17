#!/bin/bash
# setup-all.sh - Master setup script for 'Claude, Code Thyself'
#
# Runs all setup scripts in order after validating configuration.
#
# Usage: ./setup-all.sh [--skip-repo]
#
# Options:
#   --skip-repo    Skip the repository cloning step (03-clone-repo.sh)
#
# Prerequisites:
#   - Must be run by a user with sudo privileges
#   - Configuration file must exist with required values

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
source "${SCRIPT_DIR}/lib/common.sh"

print_header "'Claude, Code Thyself' Setup"

# Parse arguments
SKIP_REPO=0
while [[ $# -gt 0 ]]; do
    case $1 in
        --skip-repo)
            SKIP_REPO=1
            shift
            ;;
        --help|-h)
            echo "Usage: $0 [--skip-repo]"
            echo ""
            echo "Options:"
            echo "  --skip-repo    Skip the repository cloning step"
            echo "  --help, -h     Show this help message"
            exit 0
            ;;
        *)
            log_error "Unknown option: $1"
            log_error "Use --help for usage information."
            exit 1
            ;;
    esac
done

# Track overall status
SETUP_STATUS="success"
FAILED_STEP=""

# Function to run a setup script
run_setup_script() {
    local script_name="$1"
    local script_path="${SCRIPT_DIR}/${script_name}"

    echo ""
    log_step "Running: ${script_name}"
    echo ""

    if [[ ! -f "$script_path" ]]; then
        log_error "Script not found: ${script_path}"
        return 1
    fi

    if [[ ! -x "$script_path" ]]; then
        log_warn "Script not executable, running with bash"
        bash "$script_path"
    else
        "$script_path"
    fi
}

# Step 1: Load and validate configuration
log_step "Validating configuration"
echo ""

if ! load_config; then
    log_error "Failed to load configuration."
    exit 1
fi

if ! validate_required_config; then
    log_error "Configuration validation failed."
    log_error ""
    log_error "Please ensure the following are set in your configuration file:"
    log_error "  - CLAUDE_CODE_THYSELF_REPO_SOURCE"
    log_error "  - ANTHROPIC_API_KEY"
    exit 1
fi

log_info "Configuration validated successfully."
echo ""
log_info "Configuration summary:"
log_info "  Admin user:      ${CLAUDE_CODE_THYSELF_ADMIN_USER}"
log_info "  Installation:    ${CLAUDE_CODE_THYSELF_HOME}"
log_info "  Agent home:      ${CLAUDE_CODE_THYSELF_AGENT_HOME}"
log_info "  Log directory:   ${CLAUDE_CODE_THYSELF_LOG_DIR}"
log_info "  Repository:      ${CLAUDE_CODE_THYSELF_REPO_SOURCE}"
log_info "  Claude-mem port: ${CLAUDE_MEM_PORT}"
echo ""

# Step 2: Verify sudo access
log_step "Verifying sudo access"
if ! require_sudo; then
    log_error "Sudo access required."
    exit 1
fi
echo ""

# Step 3: Run setup scripts in order
SCRIPTS_TO_RUN=(
    "00-prereqs.sh"
    "01-users.sh"
    "02-directories.sh"
)

# Add repo cloning unless skipped
if [[ $SKIP_REPO -eq 0 ]]; then
    SCRIPTS_TO_RUN+=("03-clone-repo.sh")
else
    log_info "Skipping 03-clone-repo.sh (--skip-repo specified)"
fi

# Add Agent SDK and claude-mem setup
SCRIPTS_TO_RUN+=("06-agent-sdk.sh")

# Run each script
for script in "${SCRIPTS_TO_RUN[@]}"; do
    if ! run_setup_script "$script"; then
        SETUP_STATUS="failed"
        FAILED_STEP="$script"
        break
    fi
done

# Final status report
echo ""
print_separator
if [[ "$SETUP_STATUS" == "success" ]]; then
    log_info "'Claude, Code Thyself' setup completed successfully!"
    echo ""
    log_info "Summary:"
    log_info "  - System prerequisites installed"
    log_info "  - Users created (cct, agent)"
    log_info "  - Directory structure created"
    if [[ $SKIP_REPO -eq 0 ]]; then
        log_info "  - Source repository cloned"
    fi
    log_info "  - Agent SDK and claude-mem installed"
    echo ""
    log_info "Next steps:"
    log_info "  1. Log out and back in (for group membership changes)"
    log_info "  2. Run: ./scripts/admin/agent-sync.sh master"
    log_info "  3. Run: ./scripts/admin/deploy.sh"
    log_info "  4. Run: cct start"
    log_info "  5. In cct> prompt: agent-start --mode initializer"
else
    log_error "Setup failed at step: ${FAILED_STEP}"
    echo ""
    log_error "Please review the error messages above and fix the issue."
    log_error "You can re-run this script after fixing the problem."
    log_error ""
    log_error "Note: Completed steps are idempotent and safe to re-run."
    exit 1
fi
print_separator
