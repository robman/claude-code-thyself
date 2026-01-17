#!/bin/bash
# deploy.sh - Deploy platform code to /opt/claude-code-thyself
#
# Usage: ./deploy.sh [--dry-run] [--force]
#
# Copies:
#   - tools/* -> $CLAUDE_CODE_THYSELF_HOME/tools/
#   - cct/* -> $CLAUDE_CODE_THYSELF_HOME/cct/
#   - config/prompts/* -> $CLAUDE_CODE_THYSELF_HOME/config/prompts/
#
# Sets correct ownership (cct:cct for most, cct:agent for shared)
#
# Options:
#   --dry-run    Show what would be done without doing it
#   --force      Overwrite without prompting
#   --help       Show this help message

set -euo pipefail

# Determine script directory and source common functions
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=../setup/lib/common.sh
source "${SCRIPT_DIR}/../setup/lib/common.sh"

# Script constants
readonly CCT_USER="cct"
readonly CCT_GROUP="cct"
readonly AGENT_GROUP="agent"

# Global variables
DRY_RUN=false
FORCE=false
ADMIN_CLONE_DIR=""
DEPLOY_TARGET=""

# Counters for reporting
FILES_COPIED=0
DIRS_CREATED=0

#######################################
# Show usage information
#######################################
show_usage() {
    cat <<EOF
Usage: $(basename "$0") [OPTIONS]

Deploy platform code from admin's working clone to the installed location.

Options:
    --dry-run    Show what would be done without doing it
    --force      Overwrite existing files without prompting
    --help       Show this help message

Deploys:
    tools/*           -> \$CLAUDE_CODE_THYSELF_HOME/tools/      (cct:cct, 755)
    cct/*             -> \$CLAUDE_CODE_THYSELF_HOME/cct/        (cct:cct, 750)
    config/prompts/*  -> \$CLAUDE_CODE_THYSELF_HOME/config/prompts/ (cct:cct, 644)
    docs/*            -> \$CLAUDE_CODE_THYSELF_HOME/docs/       (cct:agent, 644)

EOF
}

#######################################
# Execute or print command based on DRY_RUN
# Arguments:
#   $@ - command to execute
#######################################
run_cmd() {
    if [[ "$DRY_RUN" == "true" ]]; then
        echo "  [DRY-RUN] $*"
    else
        "$@"
    fi
}

#######################################
# Execute sudo command or print based on DRY_RUN
# Arguments:
#   $@ - command to execute with sudo
#######################################
sudo_cmd() {
    if [[ "$DRY_RUN" == "true" ]]; then
        echo "  [DRY-RUN] sudo $*"
    else
        sudo "$@"
    fi
}

#######################################
# Check if destination has existing files
# Arguments:
#   $1 - destination directory
# Returns:
#   0 if files exist, 1 otherwise
#######################################
has_existing_files() {
    local dest="$1"
    [[ -d "$dest" ]] && [[ -n "$(ls -A "$dest" 2>/dev/null)" ]]
}

#######################################
# Prompt for confirmation unless --force
# Arguments:
#   $1 - prompt message
# Returns:
#   0 if confirmed, 1 otherwise
#######################################
confirm_action() {
    local message="$1"

    if [[ "$FORCE" == "true" ]]; then
        return 0
    fi

    if [[ "$DRY_RUN" == "true" ]]; then
        return 0
    fi

    read -r -p "$message [y/N] " response
    case "$response" in
        [yY][eE][sS]|[yY])
            return 0
            ;;
        *)
            return 1
            ;;
    esac
}

#######################################
# Deploy a directory with specified ownership and mode
# Arguments:
#   $1 - source directory (relative to admin clone)
#   $2 - destination directory (absolute path)
#   $3 - ownership (user:group)
#   $4 - file mode
#   $5 - directory mode (optional, defaults to file mode)
#######################################
deploy_directory() {
    local src_rel="$1"
    local dest="$2"
    local ownership="$3"
    local file_mode="$4"
    local dir_mode="${5:-$file_mode}"

    local src="${ADMIN_CLONE_DIR}/${src_rel}"

    log_step "Deploying ${src_rel}/ -> ${dest}/"

    # Check if source exists
    if [[ ! -d "$src" ]]; then
        log_warn "Source directory not found: $src (skipping)"
        return 0
    fi

    # Check for existing files
    if has_existing_files "$dest"; then
        log_warn "Destination has existing files: $dest"
        if ! confirm_action "Overwrite existing files?"; then
            log_info "Skipping ${src_rel}"
            return 0
        fi
    fi

    # Create destination directory if needed
    if [[ ! -d "$dest" ]]; then
        log_info "Creating directory: $dest"
        sudo_cmd mkdir -p "$dest"
        ((DIRS_CREATED++)) || true
    fi

    # Copy files
    log_info "Copying files from $src to $dest"

    # Use rsync for better control, or fall back to cp -r
    if command_exists rsync; then
        sudo_cmd rsync -av --delete "$src/" "$dest/"
    else
        # Remove existing contents first if using cp
        if [[ "$DRY_RUN" == "false" ]] && [[ -d "$dest" ]]; then
            sudo rm -rf "${dest:?}"/*
        fi
        sudo_cmd cp -r "$src"/* "$dest/"
    fi

    # Count files copied (approximate for reporting)
    if [[ "$DRY_RUN" == "false" ]]; then
        local count
        count=$(find "$src" -type f | wc -l)
        FILES_COPIED=$((FILES_COPIED + count))
    fi

    # Set ownership recursively
    log_info "Setting ownership to $ownership"
    sudo_cmd chown -R "$ownership" "$dest"

    # Set directory permissions
    log_info "Setting directory mode to $dir_mode"
    sudo_cmd find "$dest" -type d -exec chmod "$dir_mode" {} \;

    # Set file permissions
    log_info "Setting file mode to $file_mode"
    sudo_cmd find "$dest" -type f -exec chmod "$file_mode" {} \;

    log_info "Deployed ${src_rel}/ successfully"
}

#######################################
# Verify required directories exist
#######################################
verify_directories() {
    log_step "Verifying directories..."

    # Check admin clone directory
    if [[ ! -d "$ADMIN_CLONE_DIR" ]]; then
        log_error "Admin clone directory not found: $ADMIN_CLONE_DIR"
        return 1
    fi
    log_info "Admin clone: $ADMIN_CLONE_DIR"

    # Check deploy target parent exists
    local parent_dir
    parent_dir="$(dirname "$DEPLOY_TARGET")"
    if [[ ! -d "$parent_dir" ]]; then
        log_error "Deploy target parent directory not found: $parent_dir"
        log_error "Please run setup scripts first."
        return 1
    fi
    log_info "Deploy target: $DEPLOY_TARGET"

    # Create deploy target if it doesn't exist
    if [[ ! -d "$DEPLOY_TARGET" ]]; then
        log_info "Creating deploy target: $DEPLOY_TARGET"
        sudo_cmd mkdir -p "$DEPLOY_TARGET"
    fi
}

#######################################
# Report deployment summary
#######################################
report_summary() {
    echo
    print_separator
    if [[ "$DRY_RUN" == "true" ]]; then
        log_info "DRY RUN - No changes were made"
    else
        log_info "Deployment Summary"
        log_info "  Files copied: $FILES_COPIED"
        log_info "  Directories created: $DIRS_CREATED"
    fi
    print_separator

    # Show what was deployed
    echo
    log_info "Deployed components:"
    if [[ -d "${DEPLOY_TARGET}/tools" ]]; then
        echo "  - tools/       ($(find "${DEPLOY_TARGET}/tools" -type f 2>/dev/null | wc -l) files)"
    fi
    if [[ -d "${DEPLOY_TARGET}/cct" ]]; then
        echo "  - cct/         ($(find "${DEPLOY_TARGET}/cct" -type f 2>/dev/null | wc -l) files)"
    fi
    if [[ -d "${DEPLOY_TARGET}/config/prompts" ]]; then
        echo "  - config/prompts/ ($(find "${DEPLOY_TARGET}/config/prompts" -type f 2>/dev/null | wc -l) files)"
    fi
    if [[ -d "${DEPLOY_TARGET}/docs" ]]; then
        echo "  - docs/        ($(find "${DEPLOY_TARGET}/docs" -type f 2>/dev/null | wc -l) files)"
    fi
    if [[ -L "/usr/local/bin/cct" ]]; then
        echo "  - cct CLI symlink (/usr/local/bin/cct)"
    fi
}

#######################################
# Main entry point
#######################################
main() {
    # Parse arguments
    while [[ $# -gt 0 ]]; do
        case "$1" in
            --dry-run)
                DRY_RUN=true
                ;;
            --force)
                FORCE=true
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

    print_header "Claude, Code Thyself Platform Deploy"

    if [[ "$DRY_RUN" == "true" ]]; then
        log_warn "DRY RUN MODE - No changes will be made"
        echo
    fi

    # Load configuration
    load_config

    # Set paths
    DEPLOY_TARGET="${CLAUDE_CODE_THYSELF_HOME}"
    ADMIN_CLONE_DIR="/home/${CLAUDE_CODE_THYSELF_ADMIN_USER}/claude-code-thyself"

    log_info "Admin user: ${CLAUDE_CODE_THYSELF_ADMIN_USER}"
    log_info "Deploy target: ${DEPLOY_TARGET}"
    log_info "Source clone: ${ADMIN_CLONE_DIR}"
    echo

    # Verify we can use sudo
    if [[ "$DRY_RUN" == "false" ]]; then
        require_sudo
    fi

    # Verify directories exist
    verify_directories
    echo

    # Deploy tools/ (executables: cct:cct, mode 755)
    deploy_directory \
        "tools" \
        "${DEPLOY_TARGET}/tools" \
        "${CCT_USER}:${CCT_GROUP}" \
        "755" \
        "755"
    echo

    # Deploy cct/ (sensitive scripts: cct:cct)
    # Directory mode 751 = traversable by all (can enter but not list)
    # File mode 750 = only cct user/group can execute
    deploy_directory \
        "cct" \
        "${DEPLOY_TARGET}/cct" \
        "${CCT_USER}:${CCT_GROUP}" \
        "750" \
        "751"

    # Make the main cct CLI world-executable (it auto-sudos internally)
    CCT_CLI_FILE="${DEPLOY_TARGET}/cct/cct"
    if sudo test -f "$CCT_CLI_FILE"; then
        log_info "Making cct CLI world-executable"
        sudo_cmd chmod 755 "$CCT_CLI_FILE"
    fi
    echo

    # Deploy config/prompts/ if it exists (config files: cct:cct, mode 644)
    if [[ -d "${ADMIN_CLONE_DIR}/config/prompts" ]]; then
        # Ensure config directory exists
        if [[ ! -d "${DEPLOY_TARGET}/config" ]]; then
            log_info "Creating config directory"
            sudo_cmd mkdir -p "${DEPLOY_TARGET}/config"
            sudo_cmd chown "${CCT_USER}:${CCT_GROUP}" "${DEPLOY_TARGET}/config"
            sudo_cmd chmod 755 "${DEPLOY_TARGET}/config"
        fi

        deploy_directory \
            "config/prompts" \
            "${DEPLOY_TARGET}/config/prompts" \
            "${CCT_USER}:${CCT_GROUP}" \
            "644" \
            "755"
        echo
    else
        log_info "No config/prompts directory found (skipping)"
        echo
    fi

    # Deploy docs/ if it exists (documentation: cct:agent so agent can read, mode 644)
    if [[ -d "${ADMIN_CLONE_DIR}/docs" ]]; then
        # Ensure docs directory exists
        if [[ ! -d "${DEPLOY_TARGET}/docs" ]]; then
            log_info "Creating docs directory"
            sudo_cmd mkdir -p "${DEPLOY_TARGET}/docs"
        fi

        deploy_directory \
            "docs" \
            "${DEPLOY_TARGET}/docs" \
            "${CCT_USER}:${AGENT_GROUP}" \
            "644" \
            "755"
        echo
    else
        log_info "No docs directory found (skipping)"
        echo
    fi

    # Ensure runtime directories exist
    log_step "Ensuring runtime directories exist"

    # State directory (shared between cct and agent for heartbeat, etc.)
    STATE_DIR="${DEPLOY_TARGET}/state"
    if [[ ! -d "$STATE_DIR" ]]; then
        log_info "Creating state directory: $STATE_DIR"
        sudo_cmd mkdir -p "$STATE_DIR"
    fi
    # Set ownership recursively (fixes any existing files with wrong owner)
    sudo_cmd chown -R "${CCT_USER}:${AGENT_GROUP}" "$STATE_DIR"
    sudo_cmd chmod 770 "$STATE_DIR"
    log_info "State directory ready: $STATE_DIR (cct:agent, 770)"
    echo

    # Create cct CLI symlink
    log_step "Creating cct CLI symlink"

    CCT_CLI="${DEPLOY_TARGET}/cct/cct"
    SYMLINK_PATH="/usr/local/bin/cct"

    # Use sudo to check file existence (cct dir has restricted permissions)
    if sudo test -f "$CCT_CLI" || [[ "$DRY_RUN" == "true" ]]; then
        # Remove existing symlink if present
        if [[ -L "$SYMLINK_PATH" ]] || [[ -e "$SYMLINK_PATH" ]]; then
            log_info "Removing existing symlink: $SYMLINK_PATH"
            sudo_cmd rm -f "$SYMLINK_PATH"
        fi

        log_info "Creating symlink: $SYMLINK_PATH -> $CCT_CLI"
        sudo_cmd ln -s "$CCT_CLI" "$SYMLINK_PATH"

        # Ensure the cct script is executable
        sudo_cmd chmod +x "$CCT_CLI"

        log_info "cct CLI available as: cct"
    else
        log_warn "cct CLI not found at: $CCT_CLI (skipping symlink)"
    fi
    echo

    # Deploy agent-template to /opt/claude-code-thyself/templates for rollback recovery
    log_step "Deploying template files for rollback recovery"
    TEMPLATES_DIR="${DEPLOY_TARGET}/templates"
    if [[ -d "${ADMIN_CLONE_DIR}/agent-template" ]]; then
        if [[ ! -d "$TEMPLATES_DIR" ]]; then
            log_info "Creating templates directory: $TEMPLATES_DIR"
            sudo_cmd mkdir -p "$TEMPLATES_DIR"
        fi

        # Copy critical template files
        for file in agent-runner.ts package.json tsconfig.json; do
            if [[ -f "${ADMIN_CLONE_DIR}/agent-template/$file" ]]; then
                log_info "Copying template: $file"
                sudo_cmd cp "${ADMIN_CLONE_DIR}/agent-template/$file" "$TEMPLATES_DIR/"
            fi
        done

        # Set ownership (cct can read, agent group can read for restoration)
        sudo_cmd chown -R "${CCT_USER}:${AGENT_GROUP}" "$TEMPLATES_DIR"
        sudo_cmd chmod 750 "$TEMPLATES_DIR"
        sudo_cmd chmod 640 "$TEMPLATES_DIR"/*

        log_info "Templates deployed to $TEMPLATES_DIR"
    else
        log_warn "agent-template directory not found (skipping templates)"
    fi
    echo

    # Deploy agent-template to agent workspace
    log_step "Deploying agent workspace files"
    AGENT_DEV_DIR="/home/${CLAUDE_CODE_THYSELF_AGENT_USER:-agent}/dev"
    if [[ -d "${ADMIN_CLONE_DIR}/agent-template" ]]; then
        # Ensure agent dev directory exists
        if [[ ! -d "$AGENT_DEV_DIR" ]]; then
            log_info "Creating agent dev directory: $AGENT_DEV_DIR"
            sudo_cmd mkdir -p "$AGENT_DEV_DIR"
            sudo_cmd chown "${CLAUDE_CODE_THYSELF_AGENT_USER:-agent}:${CLAUDE_CODE_THYSELF_AGENT_USER:-agent}" "$AGENT_DEV_DIR"
        fi

        # Copy agent-template files (preserving any existing files agent has modified)
        log_info "Copying agent-template files to $AGENT_DEV_DIR"
        for file in agent-runner.ts package.json tsconfig.json; do
            if [[ -f "${ADMIN_CLONE_DIR}/agent-template/$file" ]]; then
                sudo_cmd cp "${ADMIN_CLONE_DIR}/agent-template/$file" "$AGENT_DEV_DIR/"
                sudo_cmd chown "${CLAUDE_CODE_THYSELF_AGENT_USER:-agent}:${CLAUDE_CODE_THYSELF_AGENT_USER:-agent}" "$AGENT_DEV_DIR/$file"
            fi
        done

        # Copy subdirectories if they exist
        for subdir in src tests benchmarks; do
            if [[ -d "${ADMIN_CLONE_DIR}/agent-template/$subdir" ]]; then
                sudo_cmd cp -r "${ADMIN_CLONE_DIR}/agent-template/$subdir" "$AGENT_DEV_DIR/"
                sudo_cmd chown -R "${CLAUDE_CODE_THYSELF_AGENT_USER:-agent}:${CLAUDE_CODE_THYSELF_AGENT_USER:-agent}" "$AGENT_DEV_DIR/$subdir"
            fi
        done

        # Initialize git repo if not exists
        if [[ ! -d "$AGENT_DEV_DIR/.git" ]]; then
            log_info "Initializing git repository in $AGENT_DEV_DIR"
            sudo -u "${CLAUDE_CODE_THYSELF_AGENT_USER:-agent}" git -C "$AGENT_DEV_DIR" init

            # Initial commit if there are files
            sudo -u "${CLAUDE_CODE_THYSELF_AGENT_USER:-agent}" git -C "$AGENT_DEV_DIR" add -A
            sudo -u "${CLAUDE_CODE_THYSELF_AGENT_USER:-agent}" git -C "$AGENT_DEV_DIR" commit -m "Initial agent workspace setup" 2>/dev/null || true
            log_info "Git repository initialized with initial commit"
        fi

        # Configure git safe.directory for bare repo (system-wide, applies to all users)
        # This is needed because bare repo is owned by cct:agent but accessed by agent user
        local origin_repo="${CLAUDE_CODE_THYSELF_HOME}/repos/origin.git"

        # Only add if not already configured (avoid duplicates)
        if ! git config --system --get-all safe.directory 2>/dev/null | grep -qxF "$origin_repo"; then
            log_info "Adding safe.directory: $origin_repo"
            sudo git config --system --add safe.directory "$origin_repo" || {
                log_warn "System config failed, using agent user config"
                sudo -u "${CLAUDE_CODE_THYSELF_AGENT_USER:-agent}" HOME="/home/${CLAUDE_CODE_THYSELF_AGENT_USER:-agent}" \
                    git config --global --add safe.directory "$origin_repo" || true
            }
        fi

        # Ensure origin remote is configured (add or update)
        local workspace_origin="file://${CLAUDE_CODE_THYSELF_HOME}/repos/origin.git"
        if sudo -u "${CLAUDE_CODE_THYSELF_AGENT_USER:-agent}" git -C "$AGENT_DEV_DIR" remote get-url origin &>/dev/null; then
            # Remote exists - update URL if different
            local current_url
            current_url=$(sudo -u "${CLAUDE_CODE_THYSELF_AGENT_USER:-agent}" git -C "$AGENT_DEV_DIR" remote get-url origin)
            if [[ "$current_url" != "$workspace_origin" ]]; then
                log_info "Updating origin remote URL"
                sudo -u "${CLAUDE_CODE_THYSELF_AGENT_USER:-agent}" git -C "$AGENT_DEV_DIR" remote set-url origin "$workspace_origin"
            fi
        else
            # Remote doesn't exist - add it
            log_info "Adding origin remote: $workspace_origin"
            sudo -u "${CLAUDE_CODE_THYSELF_AGENT_USER:-agent}" git -C "$AGENT_DEV_DIR" remote add origin "$workspace_origin"
        fi

        log_info "Agent workspace updated"
    else
        log_warn "agent-template directory not found (skipping)"
    fi
    echo

    # Report summary
    report_summary

    log_info "Done."
}

main "$@"
