#!/bin/bash
# test-heartbeat-progress.sh - Tests for heartbeat and progress tools
#
# Sets up a temporary CLAUDE_CODE_THYSELF_HOME and tests all commands.
# Cleans up after itself.
#
# Usage: ./test-heartbeat-progress.sh

set -euo pipefail

# Colors for output
RED='\033[0;31m'
GREEN='\033[0;32m'
YELLOW='\033[1;33m'
NC='\033[0m' # No Color

# Test counters
TESTS_RUN=0
TESTS_PASSED=0
TESTS_FAILED=0

# Get the directory where the test script is located
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PROJECT_ROOT="$(cd "${SCRIPT_DIR}/../.." && pwd)"
TOOLS_DIR="${PROJECT_ROOT}/tools"

# Temporary test environment
TEST_HOME=""

# Cleanup function
cleanup() {
    if [[ -n "$TEST_HOME" && -d "$TEST_HOME" ]]; then
        rm -rf "$TEST_HOME"
    fi
}
trap cleanup EXIT

# Setup test environment
setup() {
    TEST_HOME="$(mktemp -d)"
    export CLAUDE_CODE_THYSELF_HOME="$TEST_HOME"
    export CLAUDE_CODE_THYSELF_LOG_DIR="${TEST_HOME}/log"
    export AGENT_SESSION_ID="test-session-$$"

    mkdir -p "${TEST_HOME}/state"
    mkdir -p "${TEST_HOME}/log"

    echo "Test environment: $TEST_HOME"
}

# Test assertion helpers
assert_equals() {
    local expected="$1"
    local actual="$2"
    local message="${3:-}"

    TESTS_RUN=$((TESTS_RUN + 1))

    if [[ "$expected" == "$actual" ]]; then
        TESTS_PASSED=$((TESTS_PASSED + 1))
        echo -e "${GREEN}PASS${NC}: $message"
        return 0
    else
        TESTS_FAILED=$((TESTS_FAILED + 1))
        echo -e "${RED}FAIL${NC}: $message"
        echo "  Expected: $expected"
        echo "  Actual:   $actual"
        return 1
    fi
}

assert_contains() {
    local haystack="$1"
    local needle="$2"
    local message="${3:-}"

    TESTS_RUN=$((TESTS_RUN + 1))

    if [[ "$haystack" == *"$needle"* ]]; then
        TESTS_PASSED=$((TESTS_PASSED + 1))
        echo -e "${GREEN}PASS${NC}: $message"
        return 0
    else
        TESTS_FAILED=$((TESTS_FAILED + 1))
        echo -e "${RED}FAIL${NC}: $message"
        echo "  Expected to contain: $needle"
        echo "  Actual: $haystack"
        return 1
    fi
}

assert_not_contains() {
    local haystack="$1"
    local needle="$2"
    local message="${3:-}"

    TESTS_RUN=$((TESTS_RUN + 1))

    if [[ "$haystack" != *"$needle"* ]]; then
        TESTS_PASSED=$((TESTS_PASSED + 1))
        echo -e "${GREEN}PASS${NC}: $message"
        return 0
    else
        TESTS_FAILED=$((TESTS_FAILED + 1))
        echo -e "${RED}FAIL${NC}: $message"
        echo "  Expected NOT to contain: $needle"
        echo "  Actual: $haystack"
        return 1
    fi
}

assert_file_exists() {
    local filepath="$1"
    local message="${2:-File exists: $filepath}"

    TESTS_RUN=$((TESTS_RUN + 1))

    if [[ -f "$filepath" ]]; then
        TESTS_PASSED=$((TESTS_PASSED + 1))
        echo -e "${GREEN}PASS${NC}: $message"
        return 0
    else
        TESTS_FAILED=$((TESTS_FAILED + 1))
        echo -e "${RED}FAIL${NC}: $message"
        return 1
    fi
}

assert_json_field() {
    local json="$1"
    local field="$2"
    local expected="$3"
    local message="${4:-}"

    local actual
    actual="$(echo "$json" | jq -r ".$field" 2>/dev/null)"

    assert_equals "$expected" "$actual" "$message"
}

assert_exit_code() {
    local expected="$1"
    local actual="$2"
    local message="${3:-}"

    assert_equals "$expected" "$actual" "$message"
}

assert_numeric() {
    local value="$1"
    local message="${2:-}"

    TESTS_RUN=$((TESTS_RUN + 1))

    if [[ "$value" =~ ^[0-9]+$ ]]; then
        TESTS_PASSED=$((TESTS_PASSED + 1))
        echo -e "${GREEN}PASS${NC}: $message"
        return 0
    else
        TESTS_FAILED=$((TESTS_FAILED + 1))
        echo -e "${RED}FAIL${NC}: $message"
        echo "  Expected numeric value, got: $value"
        return 1
    fi
}

# ============================================================================
# Heartbeat Tests
# ============================================================================

test_heartbeat_help() {
    echo ""
    echo -e "${YELLOW}=== Heartbeat: help command ===${NC}"

    local output
    output="$("${TOOLS_DIR}/heartbeat" help 2>&1)"

    assert_contains "$output" "Usage:" "Help shows usage"
    assert_contains "$output" "update" "Help mentions update command"
    assert_contains "$output" "read" "Help mentions read command"
    assert_contains "$output" "age" "Help mentions age command"
}

test_heartbeat_update_default() {
    echo ""
    echo -e "${YELLOW}=== Heartbeat: update with defaults ===${NC}"

    local output
    output="$("${TOOLS_DIR}/heartbeat" update 2>&1)"

    assert_contains "$output" "Heartbeat updated" "Update confirms success"
    assert_file_exists "${TEST_HOME}/state/heartbeat.json" "Heartbeat file created"

    # Verify JSON structure
    local json
    json="$(cat "${TEST_HOME}/state/heartbeat.json")"

    assert_json_field "$json" "status" "ok" "Default status is 'ok'"
    assert_json_field "$json" "task" "unknown" "Default task is 'unknown'"
    assert_json_field "$json" "session" "$AGENT_SESSION_ID" "Session ID matches"

    # Verify timestamp is numeric
    local timestamp
    timestamp="$(echo "$json" | jq -r '.timestamp')"
    assert_numeric "$timestamp" "Timestamp is numeric"

    # Verify datetime is ISO format
    local datetime
    datetime="$(echo "$json" | jq -r '.datetime')"
    assert_contains "$datetime" "T" "Datetime is ISO format"
}

test_heartbeat_update_custom() {
    echo ""
    echo -e "${YELLOW}=== Heartbeat: update with custom values ===${NC}"

    local output
    output="$("${TOOLS_DIR}/heartbeat" update "working" "Processing user request" 2>&1)"

    assert_contains "$output" "Heartbeat updated" "Update confirms success"

    local json
    json="$(cat "${TEST_HOME}/state/heartbeat.json")"

    assert_json_field "$json" "status" "working" "Custom status set"
    assert_json_field "$json" "task" "Processing user request" "Custom task set"
}

test_heartbeat_read() {
    echo ""
    echo -e "${YELLOW}=== Heartbeat: read command ===${NC}"

    # First update
    "${TOOLS_DIR}/heartbeat" update "ok" "test task" >/dev/null

    local output
    output="$("${TOOLS_DIR}/heartbeat" read 2>&1)"

    assert_contains "$output" "timestamp" "Read shows timestamp"
    assert_contains "$output" "status" "Read shows status"
    assert_contains "$output" "test task" "Read shows task"
}

test_heartbeat_read_missing_file() {
    echo ""
    echo -e "${YELLOW}=== Heartbeat: read with missing file ===${NC}"

    # Remove heartbeat file
    rm -f "${TEST_HOME}/state/heartbeat.json"

    local output
    output="$("${TOOLS_DIR}/heartbeat" read 2>&1)"

    assert_contains "$output" "error" "Read shows error for missing file"
    assert_contains "$output" "no heartbeat file" "Error message is descriptive"
}

test_heartbeat_age() {
    echo ""
    echo -e "${YELLOW}=== Heartbeat: age command ===${NC}"

    # Update heartbeat
    "${TOOLS_DIR}/heartbeat" update >/dev/null

    # Small delay to ensure age > 0
    sleep 1

    local output
    output="$("${TOOLS_DIR}/heartbeat" age 2>&1)"

    assert_numeric "$output" "Age returns numeric value"

    # Age should be small (just updated)
    if [[ "$output" -lt 10 ]]; then
        TESTS_RUN=$((TESTS_RUN + 1))
        TESTS_PASSED=$((TESTS_PASSED + 1))
        echo -e "${GREEN}PASS${NC}: Age is reasonable (< 10 seconds)"
    else
        TESTS_RUN=$((TESTS_RUN + 1))
        TESTS_FAILED=$((TESTS_FAILED + 1))
        echo -e "${RED}FAIL${NC}: Age is too large: $output"
    fi
}

test_heartbeat_age_missing_file() {
    echo ""
    echo -e "${YELLOW}=== Heartbeat: age with missing file ===${NC}"

    rm -f "${TEST_HOME}/state/heartbeat.json"

    local output
    output="$("${TOOLS_DIR}/heartbeat" age 2>&1)"

    assert_equals "999999" "$output" "Age returns 999999 for missing file"
}

test_heartbeat_unknown_command() {
    echo ""
    echo -e "${YELLOW}=== Heartbeat: unknown command ===${NC}"

    local exit_code=0
    "${TOOLS_DIR}/heartbeat" invalid_command 2>/dev/null || exit_code=$?

    assert_equals "1" "$exit_code" "Unknown command returns error"
}

# ============================================================================
# Progress Tests
# ============================================================================

test_progress_help() {
    echo ""
    echo -e "${YELLOW}=== Progress: help command ===${NC}"

    local output
    output="$("${TOOLS_DIR}/progress" help 2>&1)"

    assert_contains "$output" "Usage:" "Help shows usage"
    assert_contains "$output" "read" "Help mentions read command"
    assert_contains "$output" "append" "Help mentions append command"
    assert_contains "$output" "search" "Help mentions search command"
}

test_progress_append() {
    echo ""
    echo -e "${YELLOW}=== Progress: append command ===${NC}"

    local output
    output="$("${TOOLS_DIR}/progress" append "Test message 1" 2>&1)"

    assert_contains "$output" "Progress logged" "Append confirms success"
    assert_file_exists "${TEST_HOME}/state/progress.txt" "Progress file created"

    # Check file content
    local content
    content="$(cat "${TEST_HOME}/state/progress.txt")"

    assert_contains "$content" "Test message 1" "Message in file"
    assert_contains "$content" "$AGENT_SESSION_ID" "Session ID in file"
    assert_contains "$content" "Progress Log" "Header in file"
}

test_progress_append_multiple() {
    echo ""
    echo -e "${YELLOW}=== Progress: append multiple messages ===${NC}"

    "${TOOLS_DIR}/progress" append "First message" >/dev/null
    "${TOOLS_DIR}/progress" append "Second message" >/dev/null
    "${TOOLS_DIR}/progress" append "Third message" >/dev/null

    local content
    content="$(cat "${TEST_HOME}/state/progress.txt")"

    assert_contains "$content" "First message" "First message preserved"
    assert_contains "$content" "Second message" "Second message preserved"
    assert_contains "$content" "Third message" "Third message preserved"
}

test_progress_append_empty() {
    echo ""
    echo -e "${YELLOW}=== Progress: append without message ===${NC}"

    local exit_code=0
    "${TOOLS_DIR}/progress" append 2>/dev/null || exit_code=$?

    assert_equals "1" "$exit_code" "Empty append returns error"
}

test_progress_read_default() {
    echo ""
    echo -e "${YELLOW}=== Progress: read with default lines ===${NC}"

    # Clear and add messages
    rm -f "${TEST_HOME}/state/progress.txt"
    for i in {1..25}; do
        "${TOOLS_DIR}/progress" append "Message $i" >/dev/null
    done

    local output
    output="$("${TOOLS_DIR}/progress" read 2>&1)"
    local line_count
    line_count="$(echo "$output" | wc -l)"

    # Should show last 20 lines (default)
    if [[ "$line_count" -ge 15 && "$line_count" -le 25 ]]; then
        TESTS_RUN=$((TESTS_RUN + 1))
        TESTS_PASSED=$((TESTS_PASSED + 1))
        echo -e "${GREEN}PASS${NC}: Read shows approximately 20 lines"
    else
        TESTS_RUN=$((TESTS_RUN + 1))
        TESTS_FAILED=$((TESTS_FAILED + 1))
        echo -e "${RED}FAIL${NC}: Read line count unexpected: $line_count"
    fi
}

test_progress_read_custom() {
    echo ""
    echo -e "${YELLOW}=== Progress: read with custom line count ===${NC}"

    # Ensure we have enough messages
    rm -f "${TEST_HOME}/state/progress.txt"
    for i in {1..15}; do
        "${TOOLS_DIR}/progress" append "Line $i" >/dev/null
    done

    local output
    output="$("${TOOLS_DIR}/progress" read 5 2>&1)"
    local line_count
    line_count="$(echo "$output" | wc -l)"

    assert_equals "5" "$line_count" "Read 5 shows 5 lines"
}

test_progress_read_empty_file() {
    echo ""
    echo -e "${YELLOW}=== Progress: read from non-existent file ===${NC}"

    rm -f "${TEST_HOME}/state/progress.txt"

    local output
    output="$("${TOOLS_DIR}/progress" read 2>&1)"

    # Should create file and show header
    assert_file_exists "${TEST_HOME}/state/progress.txt" "Progress file created on read"
    assert_contains "$output" "Progress Log" "Shows header"
}

test_progress_search() {
    echo ""
    echo -e "${YELLOW}=== Progress: search command ===${NC}"

    rm -f "${TEST_HOME}/state/progress.txt"
    "${TOOLS_DIR}/progress" append "Starting deployment" >/dev/null
    "${TOOLS_DIR}/progress" append "Deployment complete" >/dev/null
    "${TOOLS_DIR}/progress" append "Running tests" >/dev/null

    local output
    output="$("${TOOLS_DIR}/progress" search "deployment" 2>&1)"

    assert_contains "$output" "Starting deployment" "Search finds first match"
    assert_contains "$output" "Deployment complete" "Search finds second match"
    assert_not_contains "$output" "Running tests" "Search excludes non-match"
}

test_progress_search_case_insensitive() {
    echo ""
    echo -e "${YELLOW}=== Progress: search case insensitive ===${NC}"

    rm -f "${TEST_HOME}/state/progress.txt"
    "${TOOLS_DIR}/progress" append "ERROR occurred" >/dev/null
    "${TOOLS_DIR}/progress" append "error handling" >/dev/null
    "${TOOLS_DIR}/progress" append "Error code 42" >/dev/null

    local output
    output="$("${TOOLS_DIR}/progress" search "error" 2>&1)"

    assert_contains "$output" "ERROR occurred" "Finds uppercase"
    assert_contains "$output" "error handling" "Finds lowercase"
    assert_contains "$output" "Error code" "Finds mixed case"
}

test_progress_search_no_match() {
    echo ""
    echo -e "${YELLOW}=== Progress: search with no matches ===${NC}"

    rm -f "${TEST_HOME}/state/progress.txt"
    "${TOOLS_DIR}/progress" append "Test message" >/dev/null

    local output
    output="$("${TOOLS_DIR}/progress" search "nonexistent" 2>&1)"

    assert_contains "$output" "No matches found" "Shows no matches message"
}

test_progress_search_empty_pattern() {
    echo ""
    echo -e "${YELLOW}=== Progress: search without pattern ===${NC}"

    local exit_code=0
    "${TOOLS_DIR}/progress" search 2>/dev/null || exit_code=$?

    assert_equals "1" "$exit_code" "Empty search returns error"
}

test_progress_clear_non_cct() {
    echo ""
    echo -e "${YELLOW}=== Progress: clear as non-cct user ===${NC}"

    "${TOOLS_DIR}/progress" append "Some content" >/dev/null

    local exit_code=0
    local output
    output="$("${TOOLS_DIR}/progress" clear 2>&1)" || exit_code=$?

    assert_equals "1" "$exit_code" "Clear by non-cct returns error"
    assert_contains "$output" "Only cct can clear" "Error message explains restriction"
}

test_progress_max_entries_trim() {
    echo ""
    echo -e "${YELLOW}=== Progress: max entries trimming ===${NC}"

    rm -f "${TEST_HOME}/state/progress.txt"

    # Add more than MAX_ENTRIES (100) + buffer (10) = 110 entries
    for i in {1..115}; do
        "${TOOLS_DIR}/progress" append "Entry number $i" >/dev/null
    done

    local total_lines
    total_lines="$(wc -l < "${TEST_HOME}/state/progress.txt")"

    # Should be trimmed to around MAX_ENTRIES + header
    if [[ "$total_lines" -le 110 ]]; then
        TESTS_RUN=$((TESTS_RUN + 1))
        TESTS_PASSED=$((TESTS_PASSED + 1))
        echo -e "${GREEN}PASS${NC}: Entries trimmed (total lines: $total_lines)"
    else
        TESTS_RUN=$((TESTS_RUN + 1))
        TESTS_FAILED=$((TESTS_FAILED + 1))
        echo -e "${RED}FAIL${NC}: Entries not trimmed (total lines: $total_lines)"
    fi

    # Most recent entries should be preserved
    local content
    content="$(cat "${TEST_HOME}/state/progress.txt")"
    assert_contains "$content" "Entry number 115" "Most recent entry preserved"
}

test_progress_unknown_command() {
    echo ""
    echo -e "${YELLOW}=== Progress: unknown command ===${NC}"

    local exit_code=0
    "${TOOLS_DIR}/progress" invalid_command 2>/dev/null || exit_code=$?

    assert_equals "1" "$exit_code" "Unknown command returns error"
}

# ============================================================================
# Integration Tests
# ============================================================================

test_audit_logging() {
    echo ""
    echo -e "${YELLOW}=== Integration: audit logging ===${NC}"

    # Clear audit log
    rm -f "${TEST_HOME}/log/audit.log"

    "${TOOLS_DIR}/heartbeat" update >/dev/null
    "${TOOLS_DIR}/heartbeat" read >/dev/null
    "${TOOLS_DIR}/progress" append "Test audit" >/dev/null
    "${TOOLS_DIR}/progress" read >/dev/null

    assert_file_exists "${TEST_HOME}/log/audit.log" "Audit log created"

    local content
    content="$(cat "${TEST_HOME}/log/audit.log")"

    assert_contains "$content" "heartbeat" "Heartbeat actions logged"
    assert_contains "$content" "progress" "Progress actions logged"
    assert_contains "$content" "$AGENT_SESSION_ID" "Session ID in audit log"
}

test_session_id_propagation() {
    echo ""
    echo -e "${YELLOW}=== Integration: session ID propagation ===${NC}"

    local custom_session="custom-session-12345"
    export AGENT_SESSION_ID="$custom_session"

    "${TOOLS_DIR}/heartbeat" update >/dev/null
    "${TOOLS_DIR}/progress" append "Session test" >/dev/null

    local heartbeat_json
    heartbeat_json="$(cat "${TEST_HOME}/state/heartbeat.json")"
    assert_json_field "$heartbeat_json" "session" "$custom_session" "Heartbeat has custom session"

    local progress_content
    progress_content="$(cat "${TEST_HOME}/state/progress.txt")"
    assert_contains "$progress_content" "$custom_session" "Progress has custom session"

    # Restore
    export AGENT_SESSION_ID="test-session-$$"
}

test_missing_state_directory() {
    echo ""
    echo -e "${YELLOW}=== Integration: missing state directory ===${NC}"

    rm -rf "${TEST_HOME}/state"

    local output
    output="$("${TOOLS_DIR}/heartbeat" update 2>&1)"

    assert_contains "$output" "Heartbeat updated" "Heartbeat creates state directory"
    assert_file_exists "${TEST_HOME}/state/heartbeat.json" "State directory recreated"
}

# ============================================================================
# Main Test Runner
# ============================================================================

main() {
    echo "========================================"
    echo "Testing heartbeat and progress tools"
    echo "========================================"

    # Check for required commands
    if ! command -v jq &>/dev/null; then
        echo -e "${RED}ERROR: jq is required for tests${NC}"
        exit 1
    fi

    # Setup test environment
    setup

    # Run heartbeat tests
    echo ""
    echo -e "${YELLOW}>>> HEARTBEAT TESTS <<<${NC}"
    test_heartbeat_help
    test_heartbeat_update_default
    test_heartbeat_update_custom
    test_heartbeat_read
    test_heartbeat_read_missing_file
    test_heartbeat_age
    test_heartbeat_age_missing_file
    test_heartbeat_unknown_command

    # Run progress tests
    echo ""
    echo -e "${YELLOW}>>> PROGRESS TESTS <<<${NC}"
    test_progress_help
    test_progress_append
    test_progress_append_multiple
    test_progress_append_empty
    test_progress_read_default
    test_progress_read_custom
    test_progress_read_empty_file
    test_progress_search
    test_progress_search_case_insensitive
    test_progress_search_no_match
    test_progress_search_empty_pattern
    test_progress_clear_non_cct
    test_progress_max_entries_trim
    test_progress_unknown_command

    # Run integration tests
    echo ""
    echo -e "${YELLOW}>>> INTEGRATION TESTS <<<${NC}"
    test_audit_logging
    test_session_id_propagation
    test_missing_state_directory

    # Summary
    echo ""
    echo "========================================"
    echo "Test Summary"
    echo "========================================"
    echo "Tests run:    $TESTS_RUN"
    echo -e "Tests passed: ${GREEN}$TESTS_PASSED${NC}"
    echo -e "Tests failed: ${RED}$TESTS_FAILED${NC}"

    if [[ $TESTS_FAILED -eq 0 ]]; then
        echo ""
        echo -e "${GREEN}All tests passed!${NC}"
        exit 0
    else
        echo ""
        echo -e "${RED}Some tests failed.${NC}"
        exit 1
    fi
}

main "$@"
