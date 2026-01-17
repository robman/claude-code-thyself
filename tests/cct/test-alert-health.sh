#!/bin/bash
# test-alert-health.sh - Test suite for alert.sh and health-check.sh
#
# Usage: ./test-alert-health.sh
#
# Tests the cct alert and health check scripts.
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

    mkdir -p "$TEST_LOG_DIR"
    mkdir -p "$TEST_STATE_DIR"

    # Create test configuration file
    cat > "$TEST_CONFIG" <<EOF
# Test configuration for claude-code-thyself
CLAUDE_CODE_THYSELF_HOME="${TEST_DIR}"
CLAUDE_CODE_THYSELF_LOG_DIR="${TEST_LOG_DIR}"
CLAUDE_CODE_THYSELF_STATE_DIR="${TEST_STATE_DIR}"
CLAUDE_CODE_THYSELF_AGENT_USER="$(whoami)"
CLAUDE_CODE_THYSELF_CCT_USER="$(whoami)"
CLAUDE_CODE_THYSELF_HEARTBEAT_TIMEOUT=300
EOF

    # Export for tests
    export CLAUDE_CODE_THYSELF_CONFIG="$TEST_CONFIG"
    export CLAUDE_CODE_THYSELF_HOME="$TEST_DIR"
    export CLAUDE_CODE_THYSELF_LOG_DIR="$TEST_LOG_DIR"

    echo "  Test directory: $TEST_DIR"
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
}

# ============================================================================
# Alert Tests
# ============================================================================

test_alert_script_exists() {
    ((TESTS_RUN++)) || true
    print_test "alert.sh exists and is executable"

    if [[ -x "${CCT_DIR}/alert.sh" ]]; then
        print_pass
    else
        print_fail "File not found or not executable: ${CCT_DIR}/alert.sh"
    fi
}

test_alert_usage() {
    ((TESTS_RUN++)) || true
    print_test "alert.sh shows usage with no arguments"

    local output
    if output=$("${CCT_DIR}/alert.sh" 2>&1); then
        # Should fail with no args
        print_fail "Expected non-zero exit code"
    else
        if echo "$output" | grep -q "Usage:"; then
            print_pass
        else
            print_fail "Usage message not found"
        fi
    fi
}

test_alert_info_level() {
    ((TESTS_RUN++)) || true
    print_test "alert.sh handles info level"

    local output
    if output=$("${CCT_DIR}/alert.sh" info "Test info message" 2>&1); then
        if echo "$output" | grep -q "INFO"; then
            print_pass
        else
            print_fail "INFO not found in output"
        fi
    else
        print_fail "Command failed with exit code $?"
    fi
}

test_alert_warn_level() {
    ((TESTS_RUN++)) || true
    print_test "alert.sh handles warn level"

    local output
    if output=$("${CCT_DIR}/alert.sh" warn "Test warning message" 2>&1); then
        if echo "$output" | grep -q "WARN"; then
            print_pass
        else
            print_fail "WARN not found in output"
        fi
    else
        print_fail "Command failed with exit code $?"
    fi
}

test_alert_critical_level() {
    ((TESTS_RUN++)) || true
    print_test "alert.sh handles critical level"

    local output
    if output=$("${CCT_DIR}/alert.sh" critical "Test critical message" 2>&1); then
        if echo "$output" | grep -q "CRITICAL"; then
            print_pass
        else
            print_fail "CRITICAL not found in output"
        fi
    else
        print_fail "Command failed with exit code $?"
    fi
}

test_alert_invalid_level() {
    ((TESTS_RUN++)) || true
    print_test "alert.sh rejects invalid level"

    if "${CCT_DIR}/alert.sh" invalid "Test message" >/dev/null 2>&1; then
        print_fail "Expected non-zero exit code for invalid level"
    else
        print_pass
    fi
}

test_alert_writes_to_log() {
    ((TESTS_RUN++)) || true
    print_test "alert.sh writes to alerts.log"

    local test_message="Test log message $(date +%s)"
    "${CCT_DIR}/alert.sh" info "$test_message" >/dev/null 2>&1 || true

    local alerts_log="${TEST_LOG_DIR}/alerts.log"
    if [[ -f "$alerts_log" ]] && grep -q "$test_message" "$alerts_log"; then
        print_pass
    else
        print_fail "Message not found in $alerts_log"
    fi
}

test_alert_includes_hostname() {
    ((TESTS_RUN++)) || true
    print_test "alert.sh includes hostname in output"

    local output
    output=$("${CCT_DIR}/alert.sh" info "Hostname test" 2>&1) || true
    local hostname
    hostname=$(hostname -f 2>/dev/null || hostname 2>/dev/null || echo "unknown")

    if echo "$output" | grep -q "host="; then
        print_pass
    else
        print_fail "Hostname not found in output"
    fi
}

test_alert_includes_timestamp() {
    ((TESTS_RUN++)) || true
    print_test "alert.sh includes timestamp in output"

    local output
    output=$("${CCT_DIR}/alert.sh" info "Timestamp test" 2>&1) || true

    # Check for ISO timestamp format (e.g., 2024-01-15T10:30:00+00:00)
    if echo "$output" | grep -qE '\[20[0-9]{2}-[0-9]{2}-[0-9]{2}T'; then
        print_pass
    else
        print_fail "Timestamp not found in expected format"
    fi
}

# ============================================================================
# Health Check Tests
# ============================================================================

test_health_script_exists() {
    ((TESTS_RUN++)) || true
    print_test "health-check.sh exists and is executable"

    if [[ -x "${CCT_DIR}/health-check.sh" ]]; then
        print_pass
    else
        print_fail "File not found or not executable: ${CCT_DIR}/health-check.sh"
    fi
}

test_health_help_option() {
    ((TESTS_RUN++)) || true
    print_test "health-check.sh --help shows usage"

    local output
    if output=$("${CCT_DIR}/health-check.sh" --help 2>&1); then
        if echo "$output" | grep -q "Usage:"; then
            print_pass
        else
            print_fail "Usage message not found"
        fi
    else
        print_fail "Command failed"
    fi
}

test_health_quiet_option() {
    ((TESTS_RUN++)) || true
    print_test "health-check.sh --quiet reduces output"

    local verbose_output quiet_output
    verbose_output=$("${CCT_DIR}/health-check.sh" 2>&1) || true
    quiet_output=$("${CCT_DIR}/health-check.sh" --quiet 2>&1) || true

    local verbose_lines quiet_lines
    verbose_lines=$(echo "$verbose_output" | wc -l)
    quiet_lines=$(echo "$quiet_output" | wc -l)

    if (( quiet_lines < verbose_lines )); then
        print_pass
    else
        print_fail "Quiet output ($quiet_lines lines) not less than verbose ($verbose_lines lines)"
    fi
}

test_health_checks_disk() {
    ((TESTS_RUN++)) || true
    print_test "health-check.sh checks disk space"

    local output
    output=$("${CCT_DIR}/health-check.sh" 2>&1) || true

    if echo "$output" | grep -q "Disk"; then
        print_pass
    else
        print_fail "Disk check not found in output"
    fi
}

test_health_checks_memory() {
    ((TESTS_RUN++)) || true
    print_test "health-check.sh checks memory"

    local output
    output=$("${CCT_DIR}/health-check.sh" 2>&1) || true

    if echo "$output" | grep -q "Memory"; then
        print_pass
    else
        print_fail "Memory check not found in output"
    fi
}

test_health_checks_tools() {
    ((TESTS_RUN++)) || true
    print_test "health-check.sh checks required tools"

    local output
    output=$("${CCT_DIR}/health-check.sh" 2>&1) || true

    if echo "$output" | grep -q "Tool:.*git"; then
        print_pass
    else
        print_fail "Tool check for git not found in output"
    fi
}

test_health_checks_users() {
    ((TESTS_RUN++)) || true
    print_test "health-check.sh checks users"

    local output
    output=$("${CCT_DIR}/health-check.sh" 2>&1) || true

    if echo "$output" | grep -q "User:"; then
        print_pass
    else
        print_fail "User check not found in output"
    fi
}

test_health_returns_summary() {
    ((TESTS_RUN++)) || true
    print_test "health-check.sh returns summary"

    local output
    output=$("${CCT_DIR}/health-check.sh" 2>&1) || true

    if echo "$output" | grep -q "Result:"; then
        print_pass
    else
        print_fail "Result summary not found in output"
    fi
}

test_health_exit_codes() {
    ((TESTS_RUN++)) || true
    print_test "health-check.sh returns appropriate exit codes"

    # Run health check and capture exit code
    local exit_code
    "${CCT_DIR}/health-check.sh" --quiet >/dev/null 2>&1 && exit_code=0 || exit_code=$?

    # Exit codes: 0 = healthy, 1 = warnings, 2 = critical
    if [[ "$exit_code" =~ ^[012]$ ]]; then
        print_pass
    else
        print_fail "Unexpected exit code: $exit_code (expected 0, 1, or 2)"
    fi
}

# ============================================================================
# Common Library Tests
# ============================================================================

test_common_lib_exists() {
    ((TESTS_RUN++)) || true
    print_test "cct-common.sh exists"

    if [[ -f "${CCT_DIR}/lib/cct-common.sh" ]]; then
        print_pass
    else
        print_fail "File not found: ${CCT_DIR}/lib/cct-common.sh"
    fi
}

test_common_lib_sources() {
    ((TESTS_RUN++)) || true
    print_test "cct-common.sh can be sourced"

    if bash -c "source '${CCT_DIR}/lib/cct-common.sh'" 2>/dev/null; then
        print_pass
    else
        print_fail "Failed to source library"
    fi
}

test_common_lib_functions() {
    ((TESTS_RUN++)) || true
    print_test "cct-common.sh defines expected functions"

    local expected_functions=(
        "load_cct_config"
        "log_cct"
        "get_agent_pid"
        "is_agent_running"
        "get_heartbeat_age"
    )

    local missing=()
    for func in "${expected_functions[@]}"; do
        if ! bash -c "source '${CCT_DIR}/lib/cct-common.sh'; declare -f $func >/dev/null" 2>/dev/null; then
            missing+=("$func")
        fi
    done

    if [[ ${#missing[@]} -eq 0 ]]; then
        print_pass
    else
        print_fail "Missing functions: ${missing[*]}"
    fi
}

# ============================================================================
# Main Test Runner
# ============================================================================

run_tests() {
    print_header "Alert Script Tests"
    test_alert_script_exists
    test_alert_usage
    test_alert_info_level
    test_alert_warn_level
    test_alert_critical_level
    test_alert_invalid_level
    test_alert_writes_to_log
    test_alert_includes_hostname
    test_alert_includes_timestamp

    print_header "Health Check Tests"
    test_health_script_exists
    test_health_help_option
    test_health_quiet_option
    test_health_checks_disk
    test_health_checks_memory
    test_health_checks_tools
    test_health_checks_users
    test_health_returns_summary
    test_health_exit_codes

    print_header "Common Library Tests"
    test_common_lib_exists
    test_common_lib_sources
    test_common_lib_functions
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
    echo "Alert and Health Check Tests"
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
