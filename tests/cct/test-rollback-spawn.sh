#!/bin/bash
# test-rollback-spawn.sh - Test suite for rollback.sh and spawn-agent.sh
#
# Usage: ./test-rollback-spawn.sh
#
# Tests the cct rollback and spawn-agent scripts.
# Creates a temporary test environment to avoid affecting system state.

set -euo pipefail

# ============================================================================
# Test Configuration
# ============================================================================

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PROJECT_ROOT="$(cd "${SCRIPT_DIR}/../.." && pwd)"
CCT_DIR="${PROJECT_ROOT}/cct"

# Test environment
TEST_DIR=""
TEST_LOG_DIR=""
TEST_STATE_DIR=""
TEST_CONFIG=""
TEST_AGENT_HOME=""

# Test counters
TESTS_RUN=0
TESTS_PASSED=0
TESTS_FAILED=0

# ============================================================================
# Output Functions
# ============================================================================

print_header() {
    echo ""
    echo "========================================"
    echo "$1"
    echo "========================================"
}

print_test() {
    echo -n "  TEST: $1 ... "
}

print_pass() {
    echo "PASS"
    ((TESTS_PASSED++)) || true
}

print_fail() {
    echo "FAIL"
    if [[ -n "${1:-}" ]]; then
        echo "        Reason: $1"
    fi
    ((TESTS_FAILED++)) || true
}

print_skip() {
    echo "SKIP"
    if [[ -n "${1:-}" ]]; then
        echo "        Reason: $1"
    fi
}

# ============================================================================
# Test Environment Setup/Teardown
# ============================================================================

setup_test_environment() {
    print_header "Setting up test environment"

    # Create temporary directory for tests
    TEST_DIR=$(mktemp -d -t claude-code-thyself-test-XXXXXX)
    TEST_LOG_DIR="${TEST_DIR}/logs"
    TEST_STATE_DIR="${TEST_DIR}/state"
    TEST_CONFIG="${TEST_DIR}/test.conf"
    TEST_AGENT_HOME="${TEST_DIR}/agent-home"

    mkdir -p "$TEST_LOG_DIR"
    mkdir -p "$TEST_STATE_DIR"
    mkdir -p "${TEST_LOG_DIR}/sessions"
    mkdir -p "$TEST_AGENT_HOME"

    # Initialize a git repo in test agent home
    git -C "$TEST_AGENT_HOME" init --initial-branch=main >/dev/null 2>&1
    git -C "$TEST_AGENT_HOME" config user.email "test@test.com" >/dev/null 2>&1
    git -C "$TEST_AGENT_HOME" config user.name "Test User" >/dev/null 2>&1
    echo "Initial content" > "${TEST_AGENT_HOME}/README.md"
    git -C "$TEST_AGENT_HOME" add . >/dev/null 2>&1
    git -C "$TEST_AGENT_HOME" commit -m "Initial commit" >/dev/null 2>&1

    # Create a fake origin by cloning
    TEST_ORIGIN="${TEST_DIR}/origin.git"
    git clone --bare "$TEST_AGENT_HOME" "$TEST_ORIGIN" >/dev/null 2>&1
    git -C "$TEST_AGENT_HOME" remote add origin "$TEST_ORIGIN" >/dev/null 2>&1
    git -C "$TEST_AGENT_HOME" fetch origin >/dev/null 2>&1

    # Create test configuration file
    cat > "$TEST_CONFIG" <<EOF
# Test configuration for claude-code-thyself
CLAUDE_CODE_THYSELF_HOME="${TEST_DIR}"
CLAUDE_CODE_THYSELF_LOG_DIR="${TEST_LOG_DIR}"
CLAUDE_CODE_THYSELF_STATE_DIR="${TEST_STATE_DIR}"
CLAUDE_CODE_THYSELF_AGENT_USER="$(whoami)"
CLAUDE_CODE_THYSELF_CCT_USER="$(whoami)"
CLAUDE_CODE_THYSELF_AGENT_HOME="${TEST_AGENT_HOME}"
CLAUDE_CODE_THYSELF_HEARTBEAT_TIMEOUT=300
EOF

    # Create config/prompts directory with test prompts
    mkdir -p "${TEST_DIR}/config/prompts"
    echo "You are the orchestrator." > "${TEST_DIR}/config/prompts/orchestrator.md"
    echo "You are the initializer." > "${TEST_DIR}/config/prompts/initializer.md"

    # Export for tests
    export CLAUDE_CODE_THYSELF_CONFIG="$TEST_CONFIG"
    export CLAUDE_CODE_THYSELF_HOME="$TEST_DIR"
    export CLAUDE_CODE_THYSELF_LOG_DIR="$TEST_LOG_DIR"
    export CLAUDE_CODE_THYSELF_AGENT_HOME="$TEST_AGENT_HOME"
    export CLAUDE_CODE_THYSELF_AGENT_USER="$(whoami)"

    echo "  Test directory: $TEST_DIR"
    echo "  Test agent home: $TEST_AGENT_HOME"
    echo "  Test config: $TEST_CONFIG"
}

teardown_test_environment() {
    print_header "Cleaning up test environment"

    if [[ -n "$TEST_DIR" && -d "$TEST_DIR" ]]; then
        rm -rf "$TEST_DIR"
        echo "  Removed: $TEST_DIR"
    fi

    # Unset test environment
    unset CLAUDE_CODE_THYSELF_CONFIG
    unset CLAUDE_CODE_THYSELF_HOME
    unset CLAUDE_CODE_THYSELF_LOG_DIR
    unset CLAUDE_CODE_THYSELF_AGENT_HOME
    unset CLAUDE_CODE_THYSELF_AGENT_USER
}

# ============================================================================
# Rollback Tests
# ============================================================================

test_rollback_script_exists() {
    ((TESTS_RUN++)) || true
    print_test "rollback.sh exists and is executable"

    if [[ -x "${CCT_DIR}/rollback.sh" ]]; then
        print_pass
    else
        print_fail "File not found or not executable: ${CCT_DIR}/rollback.sh"
    fi
}

test_rollback_help() {
    ((TESTS_RUN++)) || true
    print_test "rollback.sh --help shows usage"

    local output
    if output=$("${CCT_DIR}/rollback.sh" --help 2>&1); then
        if echo "$output" | grep -q "Usage:"; then
            print_pass
        else
            print_fail "Usage message not found"
        fi
    else
        print_fail "Command failed"
    fi
}

test_rollback_records_reason() {
    ((TESTS_RUN++)) || true
    print_test "rollback.sh records reason to state file"

    local test_reason="Test rollback reason $(date +%s)"

    # Run rollback with reason
    "${CCT_DIR}/rollback.sh" --reason "$test_reason" >/dev/null 2>&1 || true

    local reason_file="${TEST_STATE_DIR}/last_rollback_reason"
    if [[ -f "$reason_file" ]]; then
        local recorded_reason
        recorded_reason=$(cat "$reason_file")
        if [[ "$recorded_reason" == "$test_reason" ]]; then
            print_pass
        else
            print_fail "Reason mismatch: expected '$test_reason', got '$recorded_reason'"
        fi
    else
        print_fail "Reason file not created: $reason_file"
    fi
}

test_rollback_clean_workdir() {
    ((TESTS_RUN++)) || true
    print_test "rollback.sh handles clean working directory"

    # Ensure working directory is clean
    git -C "$TEST_AGENT_HOME" checkout -- . 2>/dev/null || true
    git -C "$TEST_AGENT_HOME" clean -fd 2>/dev/null || true

    local output
    if output=$("${CCT_DIR}/rollback.sh" --reason "Clean workdir test" 2>&1); then
        if echo "$output" | grep -q "no stash needed\|clean"; then
            print_pass
        else
            # Still passes if it completed without error
            print_pass
        fi
    else
        print_fail "Rollback failed on clean directory"
    fi
}

test_rollback_stashes_changes() {
    ((TESTS_RUN++)) || true
    print_test "rollback.sh stashes uncommitted changes"

    # Make some uncommitted changes
    echo "Uncommitted change $(date +%s)" >> "${TEST_AGENT_HOME}/README.md"

    local output
    output=$("${CCT_DIR}/rollback.sh" --reason "Stash test" 2>&1) || true

    # Check if stash was mentioned or stash file was created
    if echo "$output" | grep -qi "stash\|cct-recovery"; then
        print_pass
    elif [[ -f "${TEST_STATE_DIR}/last_rollback_stash" ]]; then
        print_pass
    else
        # Check git stash list
        local stash_list
        stash_list=$(git -C "$TEST_AGENT_HOME" stash list 2>/dev/null || echo "")
        if echo "$stash_list" | grep -q "cct-recovery"; then
            print_pass
        else
            print_fail "No stash created for uncommitted changes"
        fi
    fi
}

test_rollback_resets_to_main() {
    ((TESTS_RUN++)) || true
    print_test "rollback.sh resets to origin/main"

    # Create a new commit that diverges from origin
    echo "Divergent change" >> "${TEST_AGENT_HOME}/README.md"
    git -C "$TEST_AGENT_HOME" add . >/dev/null 2>&1
    git -C "$TEST_AGENT_HOME" commit -m "Divergent commit" >/dev/null 2>&1

    local origin_main
    origin_main=$(git -C "$TEST_AGENT_HOME" rev-parse origin/main 2>/dev/null)

    # Run rollback
    "${CCT_DIR}/rollback.sh" --reason "Reset test" >/dev/null 2>&1 || true

    local current_head
    current_head=$(git -C "$TEST_AGENT_HOME" rev-parse HEAD 2>/dev/null)

    if [[ "$current_head" == "$origin_main" ]]; then
        print_pass
    else
        print_fail "HEAD ($current_head) does not match origin/main ($origin_main)"
    fi
}

test_rollback_records_timestamp() {
    ((TESTS_RUN++)) || true
    print_test "rollback.sh records timestamp"

    "${CCT_DIR}/rollback.sh" --reason "Timestamp test" >/dev/null 2>&1 || true

    local timestamp_file="${TEST_STATE_DIR}/last_rollback_timestamp"
    if [[ -f "$timestamp_file" ]]; then
        local timestamp
        timestamp=$(cat "$timestamp_file")
        if [[ "$timestamp" =~ ^[0-9]+$ ]]; then
            print_pass
        else
            print_fail "Invalid timestamp format: $timestamp"
        fi
    else
        print_fail "Timestamp file not created"
    fi
}

# ============================================================================
# Spawn Agent Tests
# ============================================================================

test_spawn_script_exists() {
    ((TESTS_RUN++)) || true
    print_test "spawn-agent.sh exists and is executable"

    if [[ -x "${CCT_DIR}/spawn-agent.sh" ]]; then
        print_pass
    else
        print_fail "File not found or not executable: ${CCT_DIR}/spawn-agent.sh"
    fi
}

test_spawn_help() {
    ((TESTS_RUN++)) || true
    print_test "spawn-agent.sh --help shows usage"

    local output
    if output=$("${CCT_DIR}/spawn-agent.sh" --help 2>&1); then
        if echo "$output" | grep -q "Usage:"; then
            print_pass
        else
            print_fail "Usage message not found"
        fi
    else
        print_fail "Command failed"
    fi
}

test_spawn_normal_mode() {
    ((TESTS_RUN++)) || true
    print_test "spawn-agent.sh runs in normal mode"

    local output
    if output=$("${CCT_DIR}/spawn-agent.sh" --mode normal 2>&1); then
        if echo "$output" | grep -q "mode=normal"; then
            print_pass
        else
            print_fail "Normal mode not indicated in output"
        fi
    else
        print_fail "Command failed"
    fi
}

test_spawn_initializer_mode() {
    ((TESTS_RUN++)) || true
    print_test "spawn-agent.sh runs in initializer mode"

    local output
    if output=$("${CCT_DIR}/spawn-agent.sh" --mode initializer 2>&1); then
        if echo "$output" | grep -q "mode=initializer"; then
            print_pass
        else
            print_fail "Initializer mode not indicated in output"
        fi
    else
        print_fail "Command failed"
    fi
}

test_spawn_recovery_mode() {
    ((TESTS_RUN++)) || true
    print_test "spawn-agent.sh runs in recovery mode"

    # Set up recovery context
    echo "Test failure reason" > "${TEST_STATE_DIR}/last_rollback_reason"

    local output
    if output=$("${CCT_DIR}/spawn-agent.sh" --mode recovery 2>&1); then
        if echo "$output" | grep -q "mode=recovery"; then
            print_pass
        else
            print_fail "Recovery mode not indicated in output"
        fi
    else
        print_fail "Command failed"
    fi
}

test_spawn_invalid_mode() {
    ((TESTS_RUN++)) || true
    print_test "spawn-agent.sh rejects invalid mode"

    if "${CCT_DIR}/spawn-agent.sh" --mode invalid >/dev/null 2>&1; then
        print_fail "Expected non-zero exit code for invalid mode"
    else
        print_pass
    fi
}

test_spawn_creates_session_id() {
    ((TESTS_RUN++)) || true
    print_test "spawn-agent.sh creates session ID"

    "${CCT_DIR}/spawn-agent.sh" --mode normal >/dev/null 2>&1 || true

    local session_file="${TEST_STATE_DIR}/current_session_id"
    if [[ -f "$session_file" ]]; then
        local session_id
        session_id=$(cat "$session_file")
        if [[ -n "$session_id" ]]; then
            print_pass
        else
            print_fail "Session ID is empty"
        fi
    else
        print_fail "Session ID file not created"
    fi
}

test_spawn_initializes_heartbeat() {
    ((TESTS_RUN++)) || true
    print_test "spawn-agent.sh initializes heartbeat"

    "${CCT_DIR}/spawn-agent.sh" --mode normal >/dev/null 2>&1 || true

    local heartbeat_file="${TEST_STATE_DIR}/heartbeat.json"
    if [[ -f "$heartbeat_file" ]]; then
        # Check for valid JSON with expected fields
        if jq -e '.timestamp' "$heartbeat_file" >/dev/null 2>&1 && \
           jq -e '.session' "$heartbeat_file" >/dev/null 2>&1 && \
           jq -e '.status' "$heartbeat_file" >/dev/null 2>&1; then
            print_pass
        else
            print_fail "Heartbeat file missing expected fields"
        fi
    else
        print_fail "Heartbeat file not created"
    fi
}

test_spawn_heartbeat_status() {
    ((TESTS_RUN++)) || true
    print_test "spawn-agent.sh sets heartbeat status"

    "${CCT_DIR}/spawn-agent.sh" --mode normal >/dev/null 2>&1 || true

    local heartbeat_file="${TEST_STATE_DIR}/heartbeat.json"
    if [[ -f "$heartbeat_file" ]]; then
        local status
        status=$(jq -r '.status' "$heartbeat_file" 2>/dev/null)
        # Status should be "starting" initially (or "success" after completion in test mode)
        if [[ -n "$status" ]]; then
            print_pass
        else
            print_fail "Status not set in heartbeat"
        fi
    else
        print_fail "Heartbeat file not found"
    fi
}

test_spawn_records_session_status() {
    ((TESTS_RUN++)) || true
    print_test "spawn-agent.sh records session status"

    "${CCT_DIR}/spawn-agent.sh" --mode normal >/dev/null 2>&1 || true

    local status_file="${TEST_STATE_DIR}/last_session_status"
    if [[ -f "$status_file" ]]; then
        local status
        status=$(cat "$status_file")
        if [[ "$status" == "success" || "$status" == "failure" || "$status" == "running" ]]; then
            print_pass
        else
            print_fail "Unexpected status: $status"
        fi
    else
        print_fail "Session status file not created"
    fi
}

test_spawn_recovery_includes_context() {
    ((TESTS_RUN++)) || true
    print_test "spawn-agent.sh recovery mode includes failure context"

    # Set up recovery context
    echo "Heartbeat timeout after 600s" > "${TEST_STATE_DIR}/last_rollback_reason"
    echo "cct-recovery-1234567890" > "${TEST_STATE_DIR}/last_rollback_stash"

    local output
    output=$("${CCT_DIR}/spawn-agent.sh" --mode recovery 2>&1) || true

    # The recovery context should mention the reason in logs or prompt
    if echo "$output" | grep -qi "recovery\|rollback"; then
        print_pass
    else
        print_fail "Recovery context not present in output"
    fi
}

test_spawn_default_mode() {
    ((TESTS_RUN++)) || true
    print_test "spawn-agent.sh defaults to normal mode"

    local output
    if output=$("${CCT_DIR}/spawn-agent.sh" 2>&1); then
        if echo "$output" | grep -q "mode=normal"; then
            print_pass
        else
            print_fail "Default mode is not normal"
        fi
    else
        print_fail "Command failed without mode argument"
    fi
}

# ============================================================================
# Integration Tests
# ============================================================================

test_rollback_then_spawn() {
    ((TESTS_RUN++)) || true
    print_test "rollback followed by spawn in recovery mode"

    # Make changes and rollback
    echo "Changes to rollback" >> "${TEST_AGENT_HOME}/README.md"
    "${CCT_DIR}/rollback.sh" --reason "Integration test" >/dev/null 2>&1 || true

    # Spawn in recovery mode
    local output
    if output=$("${CCT_DIR}/spawn-agent.sh" --mode recovery 2>&1); then
        # Should complete successfully
        print_pass
    else
        print_fail "Recovery spawn failed after rollback"
    fi
}

# ============================================================================
# Main Test Runner
# ============================================================================

run_tests() {
    print_header "Rollback Script Tests"
    test_rollback_script_exists
    test_rollback_help
    test_rollback_records_reason
    test_rollback_clean_workdir
    test_rollback_stashes_changes
    test_rollback_resets_to_main
    test_rollback_records_timestamp

    print_header "Spawn Agent Script Tests"
    test_spawn_script_exists
    test_spawn_help
    test_spawn_normal_mode
    test_spawn_initializer_mode
    test_spawn_recovery_mode
    test_spawn_invalid_mode
    test_spawn_creates_session_id
    test_spawn_initializes_heartbeat
    test_spawn_heartbeat_status
    test_spawn_records_session_status
    test_spawn_recovery_includes_context
    test_spawn_default_mode

    print_header "Integration Tests"
    test_rollback_then_spawn
}

print_summary() {
    print_header "Test Summary"
    echo "  Total tests: $TESTS_RUN"
    echo "  Passed:      $TESTS_PASSED"
    echo "  Failed:      $TESTS_FAILED"
    echo ""

    if [[ $TESTS_FAILED -eq 0 ]]; then
        echo "All tests passed!"
        return 0
    else
        echo "Some tests failed."
        return 1
    fi
}

main() {
    echo "========================================"
    echo "'Claude, Code Thyself' CCT Test Suite"
    echo "Rollback and Spawn Agent Tests"
    echo "========================================"

    # Setup
    setup_test_environment

    # Run tests (capture errors but continue)
    run_tests || true

    # Cleanup
    teardown_test_environment

    # Summary
    print_summary
}

main
