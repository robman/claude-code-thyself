#!/bin/bash
# agent-sync.sh - Pull updates into agent's working directory and/or SDK
#
# This script pulls updates from origin.git into the agent's working directory
# and/or the SDK repository. It should be run as the agent user (or with sudo -u agent).
#
# Usage: ./agent-sync.sh [options] [branch]
#
# Options:
#   --sdk          Sync SDK repo from local origin instead of workspace
#   --all          Sync both workspace and SDK
#   --sdk-upstream Fetch SDK from Anthropic GitHub, merge, and push to local origin
#   --help, -h     Show this help message
#
# Arguments:
#   branch    Optional branch to checkout and pull (default: current branch)
#
# Examples:
#   ./agent-sync.sh              # Pull current workspace branch
#   ./agent-sync.sh main         # Checkout and pull workspace main branch
#   ./agent-sync.sh --sdk        # Sync SDK from local origin
#   ./agent-sync.sh --all        # Sync both workspace and SDK
#   ./agent-sync.sh --sdk-upstream  # Update SDK from Anthropic GitHub

set -euo pipefail

# Determine script directory and source common functions
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=../setup/lib/common.sh
source "${SCRIPT_DIR}/../setup/lib/common.sh"

# Script constants
readonly AGENT_USER="agent"

# Global variables
AGENT_DEV_DIR=""
SDK_DIR=""

#######################################
# Show usage information
#######################################
show_usage() {
    cat <<EOF
Usage: $(basename "$0") [options] [branch]

Pull updates from origin.git into the agent's working directory and/or SDK.

Options:
    --sdk           Sync SDK repo from local origin instead of workspace
    --all           Sync both workspace and SDK
    --sdk-upstream  Fetch SDK from Anthropic GitHub, merge, and push to local origin
    --help, -h      Show this help message

Arguments:
    branch    Optional branch to checkout and pull (default: current branch)

Examples:
    $(basename "$0")              # Pull current workspace branch
    $(basename "$0") main         # Checkout and pull workspace main branch
    $(basename "$0") --sdk        # Sync SDK from local origin
    $(basename "$0") --sdk main   # Sync SDK main branch from local origin
    $(basename "$0") --all        # Sync both workspace and SDK
    $(basename "$0") --sdk-upstream  # Update SDK from Anthropic GitHub

Note:
    This script should be run as the agent user or with appropriate
    sudo privileges. It will automatically use sudo -u agent if needed.

SDK Remotes:
    The SDK has two remotes:
    - origin   -> /opt/claude-code-thyself/repos/sdk-origin.git (local snapshots)
    - upstream -> github.com/anthropics/claude-agent-sdk-typescript

EOF
}

#######################################
# Run a git command as the agent user in the dev directory
# Arguments:
#   $@ - git command and arguments
# Returns:
#   Exit code from git command
#######################################
git_as_agent() {
    local current_user
    current_user=$(id -un)

    if [[ "$current_user" == "$AGENT_USER" ]]; then
        git -C "$AGENT_DEV_DIR" "$@"
    else
        sudo -u "$AGENT_USER" git -C "$AGENT_DEV_DIR" "$@"
    fi
}

#######################################
# Check if we can run as agent user
#######################################
verify_agent_access() {
    local current_user
    current_user=$(id -un)

    if [[ "$current_user" == "$AGENT_USER" ]]; then
        return 0
    fi

    if sudo -u "$AGENT_USER" true 2>/dev/null; then
        return 0
    fi

    log_error "Cannot execute commands as $AGENT_USER user."
    log_error "Please run as $AGENT_USER or ensure you have sudo privileges."
    return 1
}

#######################################
# Pull updates for current branch
#######################################
pull_current() {
    log_step "Pulling updates for current branch..."

    local current_branch
    current_branch=$(git_as_agent rev-parse --abbrev-ref HEAD)
    log_info "Current branch: $current_branch"

    # Fetch latest from origin
    log_info "Fetching from origin..."
    git_as_agent fetch origin

    # Pull updates
    log_info "Pulling updates..."
    if git_as_agent pull --ff-only origin "$current_branch"; then
        log_info "Successfully pulled updates for branch: $current_branch"
    else
        log_warn "Fast-forward pull failed. Attempting regular pull..."
        if git_as_agent pull origin "$current_branch"; then
            log_info "Successfully pulled updates for branch: $current_branch"
        else
            log_error "Failed to pull updates. Manual intervention may be required."
            return 1
        fi
    fi
}

#######################################
# Checkout and pull specific branch
# Arguments:
#   $1 - branch name
#######################################
pull_branch() {
    local branch="$1"

    log_step "Syncing branch: $branch"

    # Fetch latest from origin
    log_info "Fetching from origin..."
    git_as_agent fetch origin

    # Check if branch exists locally
    if git_as_agent show-ref --verify --quiet "refs/heads/${branch}"; then
        log_info "Checking out existing local branch: $branch"
        git_as_agent checkout "$branch"
    else
        # Check if branch exists on remote
        if git_as_agent show-ref --verify --quiet "refs/remotes/origin/${branch}"; then
            log_info "Creating local branch from origin/${branch}"
            git_as_agent checkout -b "$branch" "origin/${branch}"
        else
            log_error "Branch not found locally or on origin: $branch"
            return 1
        fi
    fi

    # Pull updates
    log_info "Pulling updates..."
    if git_as_agent pull --ff-only origin "$branch"; then
        log_info "Successfully synced branch: $branch"
    else
        log_warn "Fast-forward pull failed. Attempting regular pull..."
        if git_as_agent pull origin "$branch"; then
            log_info "Successfully synced branch: $branch"
        else
            log_error "Failed to pull updates. Manual intervention may be required."
            return 1
        fi
    fi
}

#######################################
# Show current status
#######################################
show_status() {
    log_info "Repository: $AGENT_DEV_DIR"

    local current_branch
    current_branch=$(git_as_agent rev-parse --abbrev-ref HEAD 2>/dev/null) || current_branch="(detached)"
    log_info "Current branch: $current_branch"

    local status
    status=$(git_as_agent status --porcelain 2>/dev/null | head -5) || true
    if [[ -n "$status" ]]; then
        log_warn "Working directory has uncommitted changes:"
        echo "$status"
    else
        log_info "Working directory is clean."
    fi
}

#######################################
# Run a git command as the agent user in the SDK directory
# Arguments:
#   $@ - git command and arguments
# Returns:
#   Exit code from git command
#######################################
git_sdk_as_agent() {
    local current_user
    current_user=$(id -un)

    if [[ "$current_user" == "$AGENT_USER" ]]; then
        git -C "$SDK_DIR" "$@"
    else
        sudo -u "$AGENT_USER" git -C "$SDK_DIR" "$@"
    fi
}

#######################################
# Pull SDK updates for current branch from local origin
#######################################
pull_sdk_current() {
    log_step "Pulling SDK updates for current branch..."

    local current_branch
    current_branch=$(git_sdk_as_agent rev-parse --abbrev-ref HEAD)
    log_info "Current SDK branch: $current_branch"

    # Fetch latest from origin
    log_info "Fetching from origin..."
    git_sdk_as_agent fetch origin

    # Pull updates
    log_info "Pulling updates..."
    if git_sdk_as_agent pull --ff-only origin "$current_branch"; then
        log_info "Successfully pulled SDK updates for branch: $current_branch"
    else
        log_warn "Fast-forward pull failed. Attempting regular pull..."
        if git_sdk_as_agent pull origin "$current_branch"; then
            log_info "Successfully pulled SDK updates for branch: $current_branch"
        else
            log_error "Failed to pull SDK updates. Manual intervention may be required."
            return 1
        fi
    fi
}

#######################################
# Checkout and pull specific SDK branch from local origin
# Arguments:
#   $1 - branch name
#######################################
pull_sdk_branch() {
    local branch="$1"

    log_step "Syncing SDK branch: $branch"

    # Fetch latest from origin
    log_info "Fetching from origin..."
    git_sdk_as_agent fetch origin

    # Check if branch exists locally
    if git_sdk_as_agent show-ref --verify --quiet "refs/heads/${branch}"; then
        log_info "Checking out existing local branch: $branch"
        git_sdk_as_agent checkout "$branch"
    else
        # Check if branch exists on remote
        if git_sdk_as_agent show-ref --verify --quiet "refs/remotes/origin/${branch}"; then
            log_info "Creating local branch from origin/${branch}"
            git_sdk_as_agent checkout -b "$branch" "origin/${branch}"
        else
            log_error "Branch not found locally or on origin: $branch"
            return 1
        fi
    fi

    # Pull updates
    log_info "Pulling updates..."
    if git_sdk_as_agent pull --ff-only origin "$branch"; then
        log_info "Successfully synced SDK branch: $branch"
    else
        log_warn "Fast-forward pull failed. Attempting regular pull..."
        if git_sdk_as_agent pull origin "$branch"; then
            log_info "Successfully synced SDK branch: $branch"
        else
            log_error "Failed to pull SDK updates. Manual intervention may be required."
            return 1
        fi
    fi
}

#######################################
# Fetch and merge SDK from upstream (Anthropic GitHub)
# Then push to local origin
#######################################
pull_sdk_upstream() {
    log_step "Updating SDK from upstream (Anthropic GitHub)..."

    local current_branch
    current_branch=$(git_sdk_as_agent rev-parse --abbrev-ref HEAD)
    log_info "Current SDK branch: $current_branch"

    # Check if upstream remote exists
    if ! git_sdk_as_agent remote get-url upstream &>/dev/null; then
        log_error "Upstream remote not configured in SDK repository."
        log_error "Expected: github.com/anthropics/claude-agent-sdk-typescript"
        return 1
    fi

    # Fetch from upstream
    log_info "Fetching from upstream..."
    git_sdk_as_agent fetch upstream

    # Merge upstream into current branch
    log_info "Merging upstream/$current_branch into $current_branch..."
    if git_sdk_as_agent merge --ff-only "upstream/$current_branch"; then
        log_info "Successfully merged upstream changes (fast-forward)"
    else
        log_warn "Fast-forward merge not possible. Attempting regular merge..."
        if git_sdk_as_agent merge "upstream/$current_branch" -m "Merge upstream/$current_branch"; then
            log_info "Successfully merged upstream changes"
        else
            log_error "Merge conflict detected. Manual intervention required."
            log_error "Resolve conflicts in: $SDK_DIR"
            return 1
        fi
    fi

    # Push to local origin
    log_info "Pushing to local origin..."
    if git_sdk_as_agent push origin "$current_branch"; then
        log_info "Successfully pushed SDK updates to local origin"
    else
        log_error "Failed to push to local origin."
        return 1
    fi

    log_info "SDK updated from upstream and pushed to local origin."
}

#######################################
# Show SDK repository status
#######################################
show_sdk_status() {
    log_info "SDK Repository: $SDK_DIR"

    local current_branch
    current_branch=$(git_sdk_as_agent rev-parse --abbrev-ref HEAD 2>/dev/null) || current_branch="(detached)"
    log_info "Current SDK branch: $current_branch"

    # Show remote info
    local origin_url upstream_url
    origin_url=$(git_sdk_as_agent remote get-url origin 2>/dev/null) || origin_url="(not set)"
    upstream_url=$(git_sdk_as_agent remote get-url upstream 2>/dev/null) || upstream_url="(not set)"
    log_info "SDK origin: $origin_url"
    log_info "SDK upstream: $upstream_url"

    local status
    status=$(git_sdk_as_agent status --porcelain 2>/dev/null | head -5) || true
    if [[ -n "$status" ]]; then
        log_warn "SDK directory has uncommitted changes:"
        echo "$status"
    else
        log_info "SDK directory is clean."
    fi
}

#######################################
# Main entry point
#######################################
main() {
    local branch=""
    local sync_sdk=false
    local sync_workspace=false
    local sync_sdk_upstream=false

    # Parse arguments
    while [[ $# -gt 0 ]]; do
        case "$1" in
            --help|-h)
                show_usage
                return 0
                ;;
            --sdk)
                sync_sdk=true
                ;;
            --all)
                sync_sdk=true
                sync_workspace=true
                ;;
            --sdk-upstream)
                sync_sdk_upstream=true
                ;;
            -*)
                log_error "Unknown option: $1"
                show_usage
                return 1
                ;;
            *)
                if [[ -z "$branch" ]]; then
                    branch="$1"
                else
                    log_error "Too many arguments."
                    show_usage
                    return 1
                fi
                ;;
        esac
        shift
    done

    # Default to workspace sync if no mode specified
    if [[ "$sync_sdk" == "false" && "$sync_sdk_upstream" == "false" ]]; then
        sync_workspace=true
    fi

    print_header "Claude, Code Thyself Agent Sync"

    # Load configuration
    load_config

    # Set directories
    AGENT_DEV_DIR="${CLAUDE_CODE_THYSELF_AGENT_HOME}/dev"
    SDK_DIR="${AGENT_DEV_DIR}/sdk"

    # Verify we can run as agent
    if ! verify_agent_access; then
        return 1
    fi

    # Verify/initialize workspace directory if needed
    if [[ "$sync_workspace" == "true" ]]; then
        if [[ ! -d "$AGENT_DEV_DIR" ]]; then
            log_error "Agent dev directory not found: $AGENT_DEV_DIR"
            log_error "Please run the initial setup scripts first."
            return 1
        fi

        # If directory exists but isn't a git repo, initialize by cloning from origin.git
        if [[ ! -d "$AGENT_DEV_DIR/.git" ]]; then
            log_info "Workspace not initialized. Cloning from origin.git..."
            local origin_git="${CLAUDE_CODE_THYSELF_HOME}/repos/origin.git"
            if [[ ! -d "$origin_git" ]]; then
                log_error "Origin repository not found: $origin_git"
                log_error "Please run 03-clone-repo.sh first."
                return 1
            fi

            # Clone as agent user to a temp location, then replace empty dir
            log_step "Initializing agent workspace from origin.git"
            local current_user
            current_user=$(id -un)

            # Add origin.git to safe.directory for agent user (repo is owned by cct:agent)
            # This is required because Git's dubious ownership check requires either:
            # - repo owned by the user running git, OR
            # - repo in safe.directory config
            log_info "Adding origin.git to agent's safe.directory config..."
            if [[ "$current_user" == "$AGENT_USER" ]]; then
                git config --global --add safe.directory "$origin_git"
                git clone "$origin_git" "${AGENT_DEV_DIR}.tmp"
                rm -rf "$AGENT_DEV_DIR"
                mv "${AGENT_DEV_DIR}.tmp" "$AGENT_DEV_DIR"
            else
                # Run git commands from agent's home dir (agent can't access admin's cwd)
                sudo -u "$AGENT_USER" HOME="${CLAUDE_CODE_THYSELF_AGENT_HOME}" \
                    git -C "${CLAUDE_CODE_THYSELF_AGENT_HOME}" config --global --add safe.directory "$origin_git"
                sudo -u "$AGENT_USER" HOME="${CLAUDE_CODE_THYSELF_AGENT_HOME}" \
                    git -C "${CLAUDE_CODE_THYSELF_AGENT_HOME}" clone "$origin_git" "${AGENT_DEV_DIR}.tmp"
                sudo rm -rf "$AGENT_DEV_DIR"
                sudo -u "$AGENT_USER" mv "${AGENT_DEV_DIR}.tmp" "$AGENT_DEV_DIR"
            fi
            log_info "Workspace initialized successfully."
        fi
    fi

    # Verify SDK directory exists if needed
    if [[ "$sync_sdk" == "true" || "$sync_sdk_upstream" == "true" ]]; then
        if [[ ! -d "$SDK_DIR" ]]; then
            log_error "SDK directory not found: $SDK_DIR"
            log_error "Please run the initial setup scripts first."
            return 1
        fi
    fi

    # Handle SDK upstream sync (standalone operation)
    if [[ "$sync_sdk_upstream" == "true" ]]; then
        show_sdk_status
        echo
        pull_sdk_upstream
        echo
        log_info "Done."
        return 0
    fi

    # Sync workspace if requested
    if [[ "$sync_workspace" == "true" ]]; then
        show_status
        echo

        if [[ -n "$branch" ]]; then
            pull_branch "$branch"
        else
            pull_current
        fi
        echo
    fi

    # Sync SDK if requested
    if [[ "$sync_sdk" == "true" ]]; then
        show_sdk_status
        echo

        if [[ -n "$branch" ]]; then
            pull_sdk_branch "$branch"
        else
            pull_sdk_current
        fi
        echo
    fi

    log_info "Done."
}

main "$@"
