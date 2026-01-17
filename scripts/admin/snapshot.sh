#!/bin/bash
# snapshot.sh - Snapshot management for agent workspace repo
#
# Usage: ./snapshot.sh <command> [options]
#
# Commands:
#   create <name>   Create reflex-snapshot-<name> branch and push to bare repo
#   restore <name>  Fetch and checkout reflex-snapshot-<name> in agent workspace
#   list            Show available snapshots
#   reset           Reset workspace to default branch (main or master)
#
# Snapshot names must be alphanumeric with hyphens and underscores only.
# All snapshot branches use prefix "reflex-snapshot-" to avoid conflicts with upstream.
#
# Options:
#   --force     Skip confirmation prompts
#   --help      Show this help message

set -euo pipefail

# Determine script directory and source common functions
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=../setup/lib/common.sh
source "${SCRIPT_DIR}/../setup/lib/common.sh"

# Script constants
readonly SNAPSHOT_PREFIX="reflex-snapshot-"
readonly AGENT_USER="agent"

# Global variables set after config is loaded
WORKSPACE_DIR=""
WORKSPACE_ORIGIN=""
FORCE=false

#######################################
# Show usage information
#######################################
show_usage() {
    cat <<EOF
Usage: $(basename "$0") <command> [options]

Snapshot management for agent workspace repo.

Commands:
    create <name>   Create reflex-snapshot-<name> branch
    restore <name>  Fetch and checkout reflex-snapshot-<name>
    list            Show available snapshots
    reset           Hard reset workspace to default branch (main or master)

Options:
    --force         Skip confirmation prompts
    --help          Show this help message

Snapshot names must contain only alphanumeric characters, hyphens, and underscores.
All snapshot branches use prefix "reflex-snapshot-" to avoid conflicts with upstream.

Note: Template files (package.json, tsconfig.json, agent-runner.ts) and SDK are
tracked in git as part of the baseline, so reset gives a clean git status.

Examples:
    $(basename "$0") create before-refactor
    $(basename "$0") restore before-refactor
    $(basename "$0") list
    $(basename "$0") reset --force

EOF
}

#######################################
# Validate snapshot name
# Arguments:
#   $1 - snapshot name to validate
# Returns:
#   0 if valid, 1 otherwise
#######################################
validate_snapshot_name() {
    local name="$1"

    if [[ -z "$name" ]]; then
        log_error "Snapshot name cannot be empty"
        return 1
    fi

    # Only allow alphanumeric, hyphens, and underscores
    if [[ ! "$name" =~ ^[a-zA-Z0-9_-]+$ ]]; then
        log_error "Snapshot name must contain only alphanumeric characters, hyphens, and underscores"
        log_error "Invalid name: $name"
        return 1
    fi

    return 0
}

#######################################
# Check if script is running as admin (not as agent)
# Returns:
#   0 if running as admin, 1 if running as agent
#######################################
check_not_agent() {
    local current_user
    current_user="$(whoami)"

    if [[ "$current_user" == "$AGENT_USER" ]]; then
        log_error "This script must be run as the admin user, not as '$AGENT_USER'"
        log_error "Please run as: ${CLAUDE_CODE_THYSELF_ADMIN_USER:-ubuntu}"
        return 1
    fi

    return 0
}

#######################################
# Check for uncommitted changes in a git directory
# Arguments:
#   $1 - git directory path
#   $2 - directory name for messages
# Returns:
#   0 if clean or user confirms, 1 if dirty and user cancels
#######################################
check_uncommitted_changes() {
    local dir="$1"
    local name="$2"

    # Check if there are uncommitted changes
    if ! sudo -u "$AGENT_USER" git -C "$dir" diff --quiet 2>/dev/null || \
       ! sudo -u "$AGENT_USER" git -C "$dir" diff --cached --quiet 2>/dev/null; then

        log_warn "Uncommitted changes detected in $name ($dir)"

        if [[ "$FORCE" == "true" ]]; then
            log_warn "Proceeding due to --force flag (uncommitted changes will be lost)"
            return 0
        fi

        read -r -p "Proceed anyway? Uncommitted changes will be lost. [y/N] " response
        case "$response" in
            [yY][eE][sS]|[yY])
                return 0
                ;;
            *)
                log_info "Aborted by user"
                return 1
                ;;
        esac
    fi

    return 0
}

#######################################
# Check if a branch exists in a bare repo
# Arguments:
#   $1 - bare repo path
#   $2 - branch name
# Returns:
#   0 if exists, 1 otherwise
#######################################
branch_exists_in_bare() {
    local repo="$1"
    local branch="$2"

    git -C "$repo" show-ref --verify --quiet "refs/heads/$branch" 2>/dev/null
}

#######################################
# Get current commit SHA for a directory
# Arguments:
#   $1 - git directory path
#######################################
get_commit_sha() {
    local dir="$1"
    sudo -u "$AGENT_USER" git -C "$dir" rev-parse --short HEAD 2>/dev/null
}

#######################################
# Create snapshot
# Arguments:
#   $1 - snapshot name (without prefix)
#######################################
cmd_create() {
    local name="$1"
    local branch="${SNAPSHOT_PREFIX}${name}"

    log_step "Creating snapshot: $name"
    log_info "Branch name: $branch"
    echo

    # Check if branch already exists
    if branch_exists_in_bare "$WORKSPACE_ORIGIN" "$branch"; then
        log_error "Snapshot '$name' already exists"
        return 1
    fi

    # Create and push workspace branch
    log_step "Creating snapshot..."
    local workspace_sha
    workspace_sha=$(get_commit_sha "$WORKSPACE_DIR")
    log_info "Current commit: $workspace_sha"

    sudo -u "$AGENT_USER" git -C "$WORKSPACE_DIR" branch "$branch"
    sudo -u "$AGENT_USER" git -C "$WORKSPACE_DIR" push origin "$branch"
    log_info "Snapshot created and pushed"
    echo

    log_info "Snapshot '$name' created successfully"
    log_info "  Commit: $workspace_sha"
}

#######################################
# Restore snapshot
# Arguments:
#   $1 - snapshot name (without prefix)
#######################################
cmd_restore() {
    local name="$1"
    local branch="${SNAPSHOT_PREFIX}${name}"

    log_step "Restoring snapshot: $name"
    log_info "Branch name: $branch"
    echo

    # Verify branch exists
    if ! branch_exists_in_bare "$WORKSPACE_ORIGIN" "$branch"; then
        log_error "Snapshot '$name' not found"
        return 1
    fi

    # Check for uncommitted changes
    check_uncommitted_changes "$WORKSPACE_DIR" "workspace" || return 1

    # Restore workspace
    log_step "Restoring workspace..."
    sudo -u "$AGENT_USER" git -C "$WORKSPACE_DIR" fetch origin
    sudo -u "$AGENT_USER" git -C "$WORKSPACE_DIR" checkout "$branch"
    local workspace_sha
    workspace_sha=$(get_commit_sha "$WORKSPACE_DIR")
    log_info "Workspace restored to: $workspace_sha"
    echo

    log_info "Snapshot '$name' restored successfully"
    log_info "  Commit: $workspace_sha"
}

#######################################
# List snapshots
#######################################
cmd_list() {
    log_step "Listing snapshots"
    echo

    # Get snapshot branches from workspace repo
    local workspace_branches
    workspace_branches=$(git -C "$WORKSPACE_ORIGIN" branch --list "${SNAPSHOT_PREFIX}*" 2>/dev/null | sed 's/^[* ]*//' || true)

    if [[ -z "$workspace_branches" ]]; then
        log_info "No snapshots found"
        return 0
    fi

    log_info "Available snapshots:"
    while IFS= read -r branch; do
        [[ -z "$branch" ]] && continue
        local name="${branch#$SNAPSHOT_PREFIX}"
        local sha
        sha=$(git -C "$WORKSPACE_ORIGIN" rev-parse --short "$branch" 2>/dev/null || echo "unknown")
        echo "  $name ($sha)"
    done <<< "$workspace_branches"
}

#######################################
# Detect the default branch from a remote (main or master)
# Arguments:
#   $1 - git directory path
# Returns:
#   Prints branch name (main or master) to stdout
#######################################
detect_default_branch() {
    local dir="$1"

    # After fetch, check which branch exists on origin
    if sudo -u "$AGENT_USER" git -C "$dir" rev-parse --verify origin/main &>/dev/null; then
        echo "main"
    elif sudo -u "$AGENT_USER" git -C "$dir" rev-parse --verify origin/master &>/dev/null; then
        echo "master"
    else
        # Fallback: try to get from remote HEAD
        local head_ref
        head_ref=$(sudo -u "$AGENT_USER" git -C "$dir" symbolic-ref refs/remotes/origin/HEAD 2>/dev/null | sed 's@^refs/remotes/origin/@@')
        if [[ -n "$head_ref" ]]; then
            echo "$head_ref"
        else
            echo "main"  # Default fallback
        fi
    fi
}

#######################################
# Reset workspace to default branch
#######################################
cmd_reset() {
    log_step "Resetting workspace to default branch"
    echo

    # Check for uncommitted changes
    check_uncommitted_changes "$WORKSPACE_DIR" "workspace" || return 1

    # Confirm reset unless --force
    if [[ "$FORCE" != "true" ]]; then
        log_warn "This will hard reset the workspace to its default branch"
        read -r -p "Are you sure? [y/N] " response
        case "$response" in
            [yY][eE][sS]|[yY])
                ;;
            *)
                log_info "Aborted by user"
                return 1
                ;;
        esac
    fi

    # Reset workspace
    log_step "Resetting workspace..."
    sudo -u "$AGENT_USER" git -C "$WORKSPACE_DIR" fetch origin
    local ws_branch
    ws_branch=$(detect_default_branch "$WORKSPACE_DIR")
    log_info "Detected default branch: $ws_branch"
    sudo -u "$AGENT_USER" git -C "$WORKSPACE_DIR" checkout "$ws_branch"
    sudo -u "$AGENT_USER" git -C "$WORKSPACE_DIR" reset --hard "origin/$ws_branch"
    local workspace_sha
    workspace_sha=$(get_commit_sha "$WORKSPACE_DIR")
    log_info "Workspace reset to: $workspace_sha"
    echo

    # Clean all untracked files and directories (full reset)
    log_step "Cleaning untracked files and directories..."
    sudo -u "$AGENT_USER" git -C "$WORKSPACE_DIR" clean -fd
    log_info "Untracked files removed"
    echo

    log_info "Workspace reset successfully"
    log_info "  Commit: $workspace_sha"
    echo

    # Note: Template files and SDK are now tracked in git, so they're restored by reset --hard
    # We only need to reinstall npm dependencies

    # Run npm install to ensure dependencies are correct
    log_step "Reinstalling dependencies"
    if sudo -u "$AGENT_USER" bash -c "cd '$WORKSPACE_DIR' && npm install" 2>&1; then
        log_info "Dependencies reinstalled successfully"
    else
        log_warn "npm install failed - dependencies may need manual attention"
    fi
    echo

    # Handle claude-mem memory data clearing
    if [[ "$FORCE" == "true" ]]; then
        log_info "Memory data preserved (use interactive mode to clear)."
    else
        read -r -p "Do you also want to clear claude-mem memory data? [y/N] " response
        case "$response" in
            [yY][eE][sS]|[yY])
                local memory_tool="${CLAUDE_CODE_THYSELF_HOME}/tools/memory"
                if [[ -x "$memory_tool" ]]; then
                    if "$memory_tool" clear --confirm; then
                        log_info "Claude-mem memory data cleared."
                    else
                        log_warn "Memory tool failed, attempting direct removal..."
                        sudo rm -f /opt/claude-code-thyself/memory-layer/data/memory.db
                        sudo rm -rf /opt/claude-code-thyself/memory-layer/data/backups/*
                        log_info "Claude-mem memory data cleared."
                    fi
                else
                    sudo rm -f /opt/claude-code-thyself/memory-layer/data/memory.db
                    sudo rm -rf /opt/claude-code-thyself/memory-layer/data/backups/*
                    log_info "Claude-mem memory data cleared."
                fi
                ;;
            *)
                log_info "Memory data preserved."
                ;;
        esac
    fi
}

#######################################
# Main entry point
#######################################
main() {
    local command=""
    local args=()

    # Parse arguments
    while [[ $# -gt 0 ]]; do
        case "$1" in
            --force)
                FORCE=true
                ;;
            --help|-h)
                show_usage
                return 0
                ;;
            -*)
                log_error "Unknown option: $1"
                show_usage
                return 1
                ;;
            *)
                if [[ -z "$command" ]]; then
                    command="$1"
                else
                    args+=("$1")
                fi
                ;;
        esac
        shift
    done

    # Show usage if no command
    if [[ -z "$command" ]]; then
        show_usage
        return 1
    fi

    print_header "Claude, Code Thyself Snapshot Manager"

    # Load configuration
    load_config

    # Set paths (SDK is now part of workspace, not separate)
    WORKSPACE_DIR="${CLAUDE_CODE_THYSELF_AGENT_HOME}/dev"
    WORKSPACE_ORIGIN="${CLAUDE_CODE_THYSELF_HOME}/repos/origin.git"

    log_info "Workspace:        $WORKSPACE_DIR"
    log_info "Workspace origin: $WORKSPACE_ORIGIN"
    echo

    # Verify we're not running as agent
    check_not_agent

    # Verify sudo access
    require_sudo

    # Verify directories exist
    if [[ ! -d "$WORKSPACE_DIR" ]]; then
        log_error "Workspace directory not found: $WORKSPACE_DIR"
        return 1
    fi

    if [[ ! -d "$WORKSPACE_ORIGIN" ]]; then
        log_error "Workspace bare repo not found: $WORKSPACE_ORIGIN"
        return 1
    fi

    # Execute command
    case "$command" in
        create)
            if [[ ${#args[@]} -lt 1 ]]; then
                log_error "create requires a snapshot name"
                log_error "Usage: $(basename "$0") create <name>"
                return 1
            fi
            validate_snapshot_name "${args[0]}" || return 1
            cmd_create "${args[0]}"
            ;;
        restore)
            if [[ ${#args[@]} -lt 1 ]]; then
                log_error "restore requires a snapshot name"
                log_error "Usage: $(basename "$0") restore <name>"
                return 1
            fi
            validate_snapshot_name "${args[0]}" || return 1
            cmd_restore "${args[0]}"
            ;;
        list)
            cmd_list
            ;;
        reset)
            cmd_reset
            ;;
        *)
            log_error "Unknown command: $command"
            show_usage
            return 1
            ;;
    esac

    echo
    log_info "Done."
}

main "$@"
