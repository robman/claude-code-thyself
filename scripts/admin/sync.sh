#!/bin/bash
# sync.sh - Sync origin.git from upstream remote
#
# This script syncs the bare repository at $CLAUDE_CODE_THYSELF_HOME/repos/origin.git
# from an upstream remote (e.g., GitHub). All git operations run as the cct
# user to preserve correct ownership and permissions.
#
# Usage: ./sync.sh [--setup <url>] [--branch <branch>] [--status] [--help]
#
# Options:
#   --setup <url>    Set up upstream remote (first time only)
#   --branch <name>  Sync specific branch (default: all)
#   --status         Show current remotes and branch status
#   --help           Show this help message
#
# Examples:
#   ./sync.sh --setup git@github.com:user/repo.git
#   ./sync.sh
#   ./sync.sh --branch main
#   ./sync.sh --status
#
# Configuration:
#   CLAUDE_CODE_THYSELF_REPO_SOURCE - Can be set in /etc/claude-code-thyself.conf or environment

set -euo pipefail

# Determine script directory and source common functions
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=../setup/lib/common.sh
source "${SCRIPT_DIR}/../setup/lib/common.sh"

# Script constants
readonly CCT_USER="cct"
readonly UPSTREAM_REMOTE="upstream"

# Global variables set after config load
ORIGIN_DIR=""

#######################################
# Show usage information
#######################################
show_usage() {
    cat <<EOF
Usage: $(basename "$0") [OPTIONS]

Sync origin.git bare repository from an upstream remote.

Options:
    --setup <url>    Configure upstream remote in origin.git (first time setup)
    --branch <name>  Sync only the specified branch
    --status         Show current remotes and branch status
    --help           Show this help message

Examples:
    # Initial setup - add upstream remote
    $(basename "$0") --setup git@github.com:user/repo.git

    # Sync all branches from upstream
    $(basename "$0")

    # Sync only main branch
    $(basename "$0") --branch main

    # Check current status
    $(basename "$0") --status

Configuration:
    Set CLAUDE_CODE_THYSELF_REPO_SOURCE in /etc/claude-code-thyself.conf or as an
    environment variable to avoid passing --setup repeatedly.

EOF
}

#######################################
# Run a git command on origin.git
# Uses sudo -u cct if current user can't access origin.git directly,
# otherwise runs as current user (needed for SSH agent access)
# Arguments:
#   $@ - git command and arguments
# Returns:
#   Exit code from git command
#######################################
git_on_origin() {
    # Check if current user can write to origin.git (e.g., if in agent group)
    if [[ -w "$ORIGIN_DIR" ]]; then
        git -C "$ORIGIN_DIR" "$@"
    else
        sudo -u "$CCT_USER" git -C "$ORIGIN_DIR" "$@"
    fi
}

# Alias for backward compatibility
git_as_cct() {
    git_on_origin "$@"
}

#######################################
# Check if upstream remote exists
# Returns:
#   0 if upstream exists, 1 otherwise
#######################################
upstream_exists() {
    git_as_cct remote get-url "$UPSTREAM_REMOTE" &>/dev/null
}

#######################################
# Set up the upstream remote (and create origin.git if needed)
# Arguments:
#   $1 - upstream URL
#######################################
setup_upstream() {
    local url="$1"

    if [[ -z "$url" ]]; then
        log_error "Upstream URL is required for setup."
        log_error "Usage: $(basename "$0") --setup <url>"
        return 1
    fi

    log_step "Setting up upstream remote..."

    # Check if origin.git exists - if not, create it
    if [[ ! -d "$ORIGIN_DIR" ]]; then
        log_info "Origin repository not found, creating it..."

        # Ensure repos directory exists
        local repos_dir
        repos_dir="$(dirname "$ORIGIN_DIR")"
        if [[ ! -d "$repos_dir" ]]; then
            log_error "Repos directory not found: $repos_dir"
            log_error "Please run scripts/setup/02-directories.sh first."
            return 1
        fi

        log_step "Cloning bare repository from: $url"

        # Clone to temp location (as current user to use SSH agent)
        # then move to final location with correct ownership
        local temp_clone
        temp_clone=$(mktemp -d)
        trap "rm -rf '$temp_clone'" RETURN

        if git clone --bare "$url" "${temp_clone}/origin.git"; then
            log_info "Successfully cloned to temp location"
        else
            log_error "Failed to clone repository from: $url"
            rm -rf "$temp_clone"
            return 1
        fi

        # Move to final location with sudo
        log_info "Moving to final location: $ORIGIN_DIR"
        sudo mv "${temp_clone}/origin.git" "$ORIGIN_DIR"
        rm -rf "$temp_clone"
        trap - RETURN

        # Set correct ownership and permissions
        log_info "Setting ownership and permissions on origin.git"
        sudo chown -R "${CCT_USER}:agent" "$ORIGIN_DIR"
        sudo chmod 770 "$ORIGIN_DIR"

        # The clone already set up 'origin' remote, rename it to 'upstream'
        # Use sudo explicitly since user may not be in agent group yet
        log_info "Configuring upstream remote..."
        if sudo -u "$CCT_USER" git -C "$ORIGIN_DIR" remote rename origin "$UPSTREAM_REMOTE" 2>/dev/null; then
            log_info "Renamed remote 'origin' to '$UPSTREAM_REMOTE'"
        else
            # Remote might already be named correctly or doesn't exist
            log_warn "Could not rename remote (may already be configured)"
        fi

        # Configure fetch refspec for bare repo
        # This maps all upstream branches directly to local refs
        log_info "Configuring fetch refspec for bare repository..."
        sudo -u "$CCT_USER" git -C "$ORIGIN_DIR" config "remote.${UPSTREAM_REMOTE}.fetch" "+refs/heads/*:refs/heads/*"

        log_info "Origin repository created and upstream configured."
        show_status
        return 0
    fi

    # origin.git exists - just configure the remote
    # Check if upstream already exists
    if upstream_exists; then
        local existing_url
        existing_url=$(git_as_cct remote get-url "$UPSTREAM_REMOTE")
        log_warn "Upstream remote already exists with URL: $existing_url"
        log_info "Updating upstream URL to: $url"
        git_as_cct remote set-url "$UPSTREAM_REMOTE" "$url"
    else
        log_info "Adding upstream remote: $url"
        git_as_cct remote add "$UPSTREAM_REMOTE" "$url"
    fi

    # Ensure fetch refspec is configured for bare repo
    log_info "Ensuring fetch refspec is configured..."
    git_as_cct config "remote.${UPSTREAM_REMOTE}.fetch" "+refs/heads/*:refs/heads/*"

    log_info "Upstream remote configured successfully."
    show_status
}

#######################################
# Show current status of remotes and branches
#######################################
show_status() {
    log_step "Repository status for: $ORIGIN_DIR"
    echo

    log_info "Configured remotes:"
    git_as_cct remote -v || log_warn "No remotes configured"
    echo

    log_info "Available branches:"
    git_as_cct branch -a || log_warn "No branches found"
    echo

    # Show HEAD reference
    log_info "Current HEAD:"
    git_as_cct symbolic-ref HEAD 2>/dev/null || \
        git_as_cct rev-parse HEAD 2>/dev/null || \
        log_warn "HEAD not set"
}

#######################################
# Sync a specific branch from upstream
# Arguments:
#   $1 - branch name
#######################################
sync_branch() {
    local branch="$1"

    log_step "Syncing branch: $branch"

    # Fetch the branch from upstream and update local ref
    # For bare repos: fetch upstream branch:branch updates the local branch ref
    if git_as_cct fetch "$UPSTREAM_REMOTE" "${branch}:${branch}" --force; then
        log_info "Successfully synced branch: $branch"
    else
        log_error "Failed to sync branch: $branch"
        return 1
    fi
}

#######################################
# Sync all branches from upstream
#######################################
sync_all_branches() {
    log_step "Fetching all branches from upstream..."

    # First, fetch all refs from upstream
    if ! git_as_cct fetch "$UPSTREAM_REMOTE" --prune; then
        log_error "Failed to fetch from upstream"
        return 1
    fi

    log_info "Fetched all refs from upstream."

    # Get list of remote branches and update local refs
    log_step "Updating local branch refs..."

    local branches
    branches=$(git_as_cct for-each-ref --format='%(refname:short)' "refs/remotes/${UPSTREAM_REMOTE}/" 2>/dev/null | \
               sed "s|^${UPSTREAM_REMOTE}/||") || true

    if [[ -z "$branches" ]]; then
        log_warn "No branches found on upstream remote."
        log_info "You may need to push branches to upstream first."
        return 0
    fi

    local synced=0
    local failed=0

    while IFS= read -r branch; do
        # Skip HEAD reference
        [[ "$branch" == "HEAD" ]] && continue
        [[ -z "$branch" ]] && continue

        log_info "Updating branch: $branch"
        if git_as_cct update-ref "refs/heads/${branch}" "refs/remotes/${UPSTREAM_REMOTE}/${branch}"; then
            ((synced++))
        else
            log_warn "Failed to update branch: $branch"
            ((failed++))
        fi
    done <<< "$branches"

    echo
    log_info "Sync complete: $synced branches updated, $failed failed."
}

#######################################
# Main entry point
#######################################
main() {
    local action="sync"
    local setup_url=""
    local branch=""

    # Parse arguments
    while [[ $# -gt 0 ]]; do
        case "$1" in
            --setup)
                action="setup"
                if [[ -n "${2:-}" && ! "$2" =~ ^-- ]]; then
                    setup_url="$2"
                    shift
                fi
                ;;
            --branch)
                action="sync_branch"
                if [[ -z "${2:-}" || "$2" =~ ^-- ]]; then
                    log_error "--branch requires a branch name"
                    return 1
                fi
                branch="$2"
                shift
                ;;
            --status)
                action="status"
                ;;
            --help|-h)
                show_usage
                return 0
                ;;
            *)
                log_error "Unknown option: $1"
                show_usage
                return 1
                ;;
        esac
        shift
    done

    print_header "Claude, Code Thyself Upstream Sync"

    # Load configuration
    load_config

    # Set origin directory path
    ORIGIN_DIR="${CLAUDE_CODE_THYSELF_HOME}/repos/origin.git"

    # Verify origin.git exists (except for setup, which can create it)
    if [[ "$action" != "setup" && ! -d "$ORIGIN_DIR" ]]; then
        log_error "Origin repository not found: $ORIGIN_DIR"
        log_error "Run: $(basename "$0") --setup <url> to create it."
        return 1
    fi

    # Verify we can sudo as cct
    if ! sudo -u "$CCT_USER" true 2>/dev/null; then
        log_error "Cannot execute commands as $CCT_USER user."
        log_error "Please ensure you have sudo privileges."
        return 1
    fi

    case "$action" in
        setup)
            # Use provided URL or fall back to config
            local url="${setup_url:-${CLAUDE_CODE_THYSELF_REPO_SOURCE:-}}"
            if [[ -z "$url" ]]; then
                log_error "No upstream URL provided."
                log_error "Use --setup <url> or set CLAUDE_CODE_THYSELF_REPO_SOURCE in config."
                return 1
            fi
            setup_upstream "$url"
            ;;
        status)
            show_status
            ;;
        sync_branch)
            # Ensure upstream is configured
            if ! upstream_exists; then
                log_error "Upstream remote not configured."
                log_error "Run: $(basename "$0") --setup <url>"
                return 1
            fi
            sync_branch "$branch"
            ;;
        sync)
            # Ensure upstream is configured
            if ! upstream_exists; then
                log_error "Upstream remote not configured."
                log_error "Run: $(basename "$0") --setup <url>"
                return 1
            fi
            sync_all_branches
            ;;
    esac

    log_info "Done."
}

main "$@"
