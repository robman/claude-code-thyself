#!/bin/bash
# 06-agent-sdk.sh - Set up TypeScript Agent SDK and claude-mem plugin
#
# This script sets up the agent's development environment with:
#   - Anthropic SDK (@anthropic-ai/sdk) from npm
#   - Local git tracking for agent modifications
#   - claude-mem memory plugin
#   - claude-mem worker service script
#
# Usage: ./06-agent-sdk.sh
#
# Prerequisites:
#   - Must be run by a user with sudo privileges
#   - Node.js 18+ and npm must be installed (from 00-prereqs.sh)
#   - Users 'cct' and 'agent' must exist (from 01-users.sh)
#   - Agent directories must exist (from 02-directories.sh)

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
source "${SCRIPT_DIR}/lib/common.sh"

print_header "06-agent-sdk.sh - Set Up Agent SDK and Memory Plugin"

# Load configuration
load_config

# Verify sudo access
require_sudo

# Verify required users exist
log_step "Verifying required users exist"
if ! check_user_exists "agent"; then
    log_error "User 'agent' does not exist. Run 01-users.sh first."
    exit 1
fi
log_info "Required user 'agent' verified."

# Verify agent home directory exists
log_step "Verifying agent directories exist"
if [[ ! -d "${CLAUDE_CODE_THYSELF_AGENT_HOME}" ]]; then
    log_error "Agent home directory does not exist: ${CLAUDE_CODE_THYSELF_AGENT_HOME}"
    log_error "Run 02-directories.sh first."
    exit 1
fi
if [[ ! -d "${CLAUDE_CODE_THYSELF_AGENT_HOME}/dev" ]]; then
    log_error "Agent dev directory does not exist: ${CLAUDE_CODE_THYSELF_AGENT_HOME}/dev"
    log_error "Run 02-directories.sh first."
    exit 1
fi
log_info "Agent directories verified."

# Verify Node.js and npm prerequisites
log_step "Verifying Node.js prerequisites"

if ! command_exists node; then
    log_error "Node.js is not installed. Run 00-prereqs.sh first."
    exit 1
fi

if ! command_exists npm; then
    log_error "npm is not installed. Run 00-prereqs.sh first."
    exit 1
fi

# Check Node.js version (need 18+)
NODE_VERSION=$(node --version | sed 's/v//' | cut -d. -f1)
if [[ "$NODE_VERSION" -lt 18 ]]; then
    log_error "Node.js version 18+ required. Found: $(node --version)"
    log_error "Please upgrade Node.js before continuing."
    exit 1
fi
log_info "Node.js version: $(node --version) - OK"
log_info "npm version: $(npm --version)"

# Set up agent workspace for TypeScript
log_step "Setting up agent workspace at ${CLAUDE_CODE_THYSELF_AGENT_HOME}/dev"

AGENT_DEV_DIR="${CLAUDE_CODE_THYSELF_AGENT_HOME}/dev"
ORIGIN_GIT="${CLAUDE_CODE_THYSELF_HOME}/repos/origin.git"
TEMPLATE_DIR="${SCRIPT_DIR}/../../agent-template"

# Initialize git in agent workspace if not already
if [[ ! -d "${AGENT_DEV_DIR}/.git" ]]; then
    log_info "Initializing git in agent workspace..."

    # Check if origin.git has any commits
    if sudo git --git-dir="${ORIGIN_GIT}" rev-parse HEAD &>/dev/null; then
        # origin.git has commits, clone from it
        log_info "Cloning from origin.git..."
        sudo rm -rf "${AGENT_DEV_DIR}"
        sudo -u agent git clone "${ORIGIN_GIT}" "${AGENT_DEV_DIR}"
    else
        # origin.git is empty, initialize fresh
        log_info "origin.git is empty, initializing fresh workspace..."
        sudo -u agent git -C "${AGENT_DEV_DIR}" init
        sudo -u agent git -C "${AGENT_DEV_DIR}" config user.name "Claude Agent"
        sudo -u agent git -C "${AGENT_DEV_DIR}" config user.email "agent@claude-code-thyself.local"
        sudo -u agent git -C "${AGENT_DEV_DIR}" remote add origin "${ORIGIN_GIT}"
    fi
else
    log_info "Git already initialized in agent workspace."
fi

# Copy template package.json if not present
if [[ ! -f "${AGENT_DEV_DIR}/package.json" ]]; then
    if [[ -f "${TEMPLATE_DIR}/package.json" ]]; then
        log_info "Copying template package.json..."
        sudo cp "${TEMPLATE_DIR}/package.json" "${AGENT_DEV_DIR}/"
        sudo chown agent:agent "${AGENT_DEV_DIR}/package.json"
    else
        log_info "Initializing package.json..."
        sudo -u agent bash -c "cd ${AGENT_DEV_DIR} && npm init -y"
    fi
else
    log_info "package.json already exists - skipping init."
fi

# Set up Anthropic SDK from npm
log_step "Setting up Anthropic SDK from npm"

SDK_DIR="${AGENT_DEV_DIR}/sdk"

if [[ -d "${SDK_DIR}/.git" ]]; then
    # SDK already set up with git tracking
    log_info "SDK already exists at ${SDK_DIR}"

    # Check for local modifications
    if sudo -u agent git -C "$SDK_DIR" diff --quiet 2>/dev/null && \
       sudo -u agent git -C "$SDK_DIR" diff --cached --quiet 2>/dev/null; then
        log_info "SDK has no local changes"
    else
        log_warn "SDK has local modifications - preserving them"
    fi
else
    # Fresh setup: install from npm and copy
    log_info "Installing @anthropic-ai/sdk from npm..."

    # Create temp directory for npm install
    TEMP_DIR=$(mktemp -d)
    # Run npm in temp dir without changing current directory
    ( cd "$TEMP_DIR" && npm init -y > /dev/null 2>&1 && npm install @anthropic-ai/sdk )

    # Copy to agent's sdk directory
    log_info "Copying SDK to ${SDK_DIR}"
    sudo -u agent mkdir -p "${SDK_DIR}"
    sudo cp -r "${TEMP_DIR}/node_modules/@anthropic-ai/sdk/"* "${SDK_DIR}/"
    sudo chown -R agent:agent "${SDK_DIR}"

    # Clean up temp directory
    rm -rf "$TEMP_DIR"

    # Initialize git for tracking agent modifications
    log_info "Initializing git in SDK directory"
    sudo -u agent git -C "${SDK_DIR}" init
    sudo -u agent git -C "${SDK_DIR}" config user.name "Claude Agent"
    sudo -u agent git -C "${SDK_DIR}" config user.email "agent@claude-code-thyself.local"
    sudo -u agent git -C "${SDK_DIR}" add -A
    sudo -u agent git -C "${SDK_DIR}" commit -m "Initial SDK from npm @anthropic-ai/sdk"

    log_info "SDK set up with git tracking"
fi

# Record SDK version
if [[ -f "${SDK_DIR}/package.json" ]]; then
    SDK_VERSION=$(jq -r '.version' "${SDK_DIR}/package.json" 2>/dev/null || echo "unknown")
    log_info "SDK version: ${SDK_VERSION}"
fi

# Update package.json to use local SDK
log_step "Ensuring package.json uses local SDK"
if [[ -f "${AGENT_DEV_DIR}/package.json" ]]; then
    # Check if it already has file:./sdk reference (use sudo to read agent's file)
    if sudo cat "${AGENT_DEV_DIR}/package.json" | grep -q '"@anthropic-ai/sdk":.*"file:./sdk"'; then
        log_info "package.json already points to local SDK"
    else
        log_info "Updating package.json to use local SDK"
        # Use jq to update the dependency (read with sudo, write to temp)
        TMP_PKG=$(mktemp)
        sudo cat "${AGENT_DEV_DIR}/package.json" | jq '.dependencies["@anthropic-ai/sdk"] = "file:./sdk"' > "$TMP_PKG"
        sudo mv "$TMP_PKG" "${AGENT_DEV_DIR}/package.json"
        sudo chown agent:agent "${AGENT_DEV_DIR}/package.json"
    fi
fi

# Install all dependencies in agent workspace (package.json has file:./sdk reference)
log_step "Installing agent workspace dependencies"
sudo -u agent bash -c "cd ${AGENT_DEV_DIR} && npm install"
log_info "Dependencies installed (SDK linked via file:./sdk)"

# Verify SDK installation (check for .git and package.json)
if [[ -d "${SDK_DIR}/.git" ]] && [[ -f "${SDK_DIR}/package.json" ]]; then
    log_info "Agent SDK verified at: ${SDK_DIR}"
    log_info "  - Git tracking enabled for local modifications"
    log_info "  - Version: ${SDK_VERSION:-unknown}"
else
    log_warn "SDK installation may be incomplete. Check ${SDK_DIR}"
fi

# Copy agent-runner template files
log_step "Copying agent-runner template files"

# TEMPLATE_DIR already defined above
if [[ -d "$TEMPLATE_DIR" ]]; then
    # Copy agent-runner.ts
    if [[ -f "${TEMPLATE_DIR}/agent-runner.ts" ]]; then
        sudo cp "${TEMPLATE_DIR}/agent-runner.ts" "${AGENT_DEV_DIR}/"
        sudo chown agent:agent "${AGENT_DEV_DIR}/agent-runner.ts"
        log_info "Copied agent-runner.ts to ${AGENT_DEV_DIR}/"
    else
        log_warn "agent-runner.ts not found in template directory"
    fi

    # Copy tsconfig.json if not present
    if [[ ! -f "${AGENT_DEV_DIR}/tsconfig.json" ]]; then
        if [[ -f "${TEMPLATE_DIR}/tsconfig.json" ]]; then
            sudo cp "${TEMPLATE_DIR}/tsconfig.json" "${AGENT_DEV_DIR}/"
            sudo chown agent:agent "${AGENT_DEV_DIR}/tsconfig.json"
            log_info "Copied tsconfig.json to ${AGENT_DEV_DIR}/"
        fi
    else
        log_info "tsconfig.json already exists - skipping."
    fi
else
    log_warn "Agent template directory not found at: $TEMPLATE_DIR"
    log_warn "agent-runner.ts will need to be copied manually."
fi

# Commit baseline to origin.git (so reset gives clean git status)
log_step "Committing baseline to origin.git"

# Check if there are uncommitted changes
if ! sudo -u agent git -C "${AGENT_DEV_DIR}" diff --quiet 2>/dev/null || \
   ! sudo -u agent git -C "${AGENT_DEV_DIR}" diff --cached --quiet 2>/dev/null || \
   [[ -n "$(sudo -u agent git -C "${AGENT_DEV_DIR}" ls-files --others --exclude-standard 2>/dev/null)" ]]; then

    log_info "Adding baseline files to git..."
    sudo -u agent git -C "${AGENT_DEV_DIR}" add -A

    # Ensure git identity is configured
    sudo -u agent git -C "${AGENT_DEV_DIR}" config user.name "Claude Agent" 2>/dev/null || true
    sudo -u agent git -C "${AGENT_DEV_DIR}" config user.email "agent@claude-code-thyself.local" 2>/dev/null || true

    # Commit the baseline
    log_info "Committing baseline..."
    sudo -u agent git -C "${AGENT_DEV_DIR}" commit -m "Initial baseline: template files and SDK" || log_info "Nothing to commit."

    # Push to origin.git
    log_info "Pushing baseline to origin.git..."
    # Detect the current branch name
    CURRENT_BRANCH=$(sudo -u agent git -C "${AGENT_DEV_DIR}" rev-parse --abbrev-ref HEAD 2>/dev/null || echo "master")
    sudo -u agent git -C "${AGENT_DEV_DIR}" push -u origin "${CURRENT_BRANCH}" 2>/dev/null || \
        sudo -u agent git -C "${AGENT_DEV_DIR}" push --set-upstream origin "${CURRENT_BRANCH}"

    log_info "Baseline committed and pushed to origin.git"
else
    log_info "No uncommitted changes - baseline already committed."
fi

# Set up claude-mem plugin
log_step "Setting up claude-mem plugin"

CLAUDE_PLUGINS_DIR="${CLAUDE_CODE_THYSELF_AGENT_HOME}/.claude/plugins"
CLAUDE_MEM_PLUGIN_DIR="${CLAUDE_PLUGINS_DIR}/claude-mem"
CLAUDE_MEM_DATA_DIR="${CLAUDE_CODE_THYSELF_AGENT_HOME}/.claude-mem"
CLAUDE_MEM_REPO_URL="https://github.com/thedotmack/claude-mem.git"

# Create plugins directory
ensure_directory "${CLAUDE_PLUGINS_DIR}" "agent:agent" "755"

# Clone claude-mem if not present
if [[ -d "${CLAUDE_MEM_PLUGIN_DIR}" ]]; then
    log_info "claude-mem plugin already exists at: ${CLAUDE_MEM_PLUGIN_DIR}"
    log_info "Updating existing installation..."
    sudo -u agent bash -c "cd ${CLAUDE_MEM_PLUGIN_DIR} && git pull" || log_warn "Failed to update claude-mem - continuing with existing version."
else
    log_info "Cloning claude-mem from: ${CLAUDE_MEM_REPO_URL}"
    sudo -u agent git clone "${CLAUDE_MEM_REPO_URL}" "${CLAUDE_MEM_PLUGIN_DIR}"
fi

# Install Bun runtime (required by claude-mem)
log_step "Installing Bun runtime for agent user"
if sudo -u agent bash -c "command -v bun" &>/dev/null || [[ -f "${CLAUDE_CODE_THYSELF_AGENT_HOME}/.bun/bin/bun" ]]; then
    log_info "Bun is already installed."
else
    log_info "Installing Bun..."
    sudo -u agent bash -c "curl -fsSL https://bun.sh/install | bash"
    log_info "Bun installed to ~/.bun/bin/bun"
fi

# Install claude-mem dependencies
log_step "Installing claude-mem dependencies"
if [[ -f "${CLAUDE_MEM_PLUGIN_DIR}/package.json" ]]; then
    sudo -u agent bash -c "cd ${CLAUDE_MEM_PLUGIN_DIR} && npm install"
    log_info "claude-mem dependencies installed."
else
    log_warn "No package.json found in claude-mem. Dependencies may not be installed."
fi

# Create claude-mem data directory
log_step "Creating claude-mem data directory"
ensure_directory "${CLAUDE_MEM_DATA_DIR}" "agent:agent" "750"

# Create claude-mem configuration
log_step "Creating claude-mem configuration"

CLAUDE_MEM_SETTINGS_FILE="${CLAUDE_MEM_DATA_DIR}/settings.json"

# Use the port from config (default 37777)
CLAUDE_MEM_WORKER_PORT="${CLAUDE_MEM_PORT:-37777}"

if [[ -f "${CLAUDE_MEM_SETTINGS_FILE}" ]]; then
    log_info "claude-mem settings already exist at: ${CLAUDE_MEM_SETTINGS_FILE}"
    log_info "Existing configuration will be preserved."
else
    log_info "Creating claude-mem settings at: ${CLAUDE_MEM_SETTINGS_FILE}"

    sudo -u agent bash -c "cat > ${CLAUDE_MEM_SETTINGS_FILE}" <<EOF
{
    "CLAUDE_MEM_WORKER_PORT": ${CLAUDE_MEM_WORKER_PORT},
    "CLAUDE_MEM_DATA_DIR": "${CLAUDE_MEM_DATA_DIR}"
}
EOF

    log_info "claude-mem configuration created with:"
    log_info "  - Worker port: ${CLAUDE_MEM_WORKER_PORT}"
    log_info "  - Data directory: ${CLAUDE_MEM_DATA_DIR}"
fi

# Create claude-mem worker wrapper scripts
# claude-mem uses its own npm scripts with bun runtime
log_step "Creating claude-mem worker wrapper scripts"

WORKER_SCRIPT="${CLAUDE_MEM_DATA_DIR}/start-worker.sh"

sudo -u agent bash -c "cat > ${WORKER_SCRIPT}" <<'SCRIPT_EOF'
#!/bin/bash
# start-worker.sh - Start the claude-mem worker service
#
# This wraps claude-mem's built-in worker:start npm script.
# The worker runs on localhost:37777 by default.

set -euo pipefail

# Ensure bun is in PATH (installed to ~/.bun/bin)
export PATH="${HOME}/.bun/bin:${PATH}"

PLUGIN_DIR="${HOME}/.claude/plugins/claude-mem"

if [[ ! -d "$PLUGIN_DIR" ]]; then
    echo "Error: claude-mem plugin not found at: $PLUGIN_DIR" >&2
    exit 1
fi

cd "$PLUGIN_DIR"

echo "Starting claude-mem worker..."
npm run worker:start
SCRIPT_EOF

sudo chmod +x "${WORKER_SCRIPT}"
log_info "Worker script created at: ${WORKER_SCRIPT}"

# Create worker stop script
STOP_SCRIPT="${CLAUDE_MEM_DATA_DIR}/stop-worker.sh"

sudo -u agent bash -c "cat > ${STOP_SCRIPT}" <<'SCRIPT_EOF'
#!/bin/bash
# stop-worker.sh - Stop the claude-mem worker service

set -euo pipefail

# Ensure bun is in PATH (installed to ~/.bun/bin)
export PATH="${HOME}/.bun/bin:${PATH}"

PLUGIN_DIR="${HOME}/.claude/plugins/claude-mem"

if [[ ! -d "$PLUGIN_DIR" ]]; then
    echo "Error: claude-mem plugin not found at: $PLUGIN_DIR" >&2
    exit 1
fi

cd "$PLUGIN_DIR"

echo "Stopping claude-mem worker..."
npm run worker:stop
SCRIPT_EOF

sudo chmod +x "${STOP_SCRIPT}"
log_info "Stop script created at: ${STOP_SCRIPT}"

# Create worker status script
STATUS_SCRIPT="${CLAUDE_MEM_DATA_DIR}/worker-status.sh"

sudo -u agent bash -c "cat > ${STATUS_SCRIPT}" <<'SCRIPT_EOF'
#!/bin/bash
# worker-status.sh - Check claude-mem worker status

set -euo pipefail

# Ensure bun is in PATH (installed to ~/.bun/bin)
export PATH="${HOME}/.bun/bin:${PATH}"

PLUGIN_DIR="${HOME}/.claude/plugins/claude-mem"

if [[ ! -d "$PLUGIN_DIR" ]]; then
    echo "Error: claude-mem plugin not found at: $PLUGIN_DIR" >&2
    exit 1
fi

cd "$PLUGIN_DIR"

echo "claude-mem Worker Status"
echo "========================"
npm run worker:status
SCRIPT_EOF

sudo chmod +x "${STATUS_SCRIPT}"
log_info "Status script created at: ${STATUS_SCRIPT}"

# Final permission check
log_step "Verifying final permissions"
log_info "Agent dev directory:"
sudo ls -la "${AGENT_DEV_DIR}/"

log_info ""
log_info "Claude plugins directory:"
sudo ls -la "${CLAUDE_PLUGINS_DIR}/"

log_info ""
log_info "Claude-mem data directory:"
sudo ls -la "${CLAUDE_MEM_DATA_DIR}/"

# Summary
print_separator
log_info "06-agent-sdk.sh completed successfully."
print_separator
log_info ""
log_info "Installed components:"
log_info "  - Anthropic SDK: ${SDK_DIR}"
log_info "      Version: ${SDK_VERSION:-unknown}"
log_info "      Git tracking enabled for local modifications"
log_info "  - claude-mem plugin: ${CLAUDE_MEM_PLUGIN_DIR}"
log_info "  - claude-mem config: ${CLAUDE_MEM_SETTINGS_FILE}"
log_info ""
log_info "Worker management scripts:"
log_info "  - Start: ${WORKER_SCRIPT}"
log_info "  - Stop: ${STOP_SCRIPT}"
log_info "  - Status: ${STATUS_SCRIPT}"
log_info ""
log_info "To start the claude-mem worker:"
log_info "  sudo -u agent ${WORKER_SCRIPT}"
log_info ""
log_info "The worker will listen on localhost:${CLAUDE_MEM_WORKER_PORT}"
print_separator
