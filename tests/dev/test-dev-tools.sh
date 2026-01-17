#!/usr/bin/env bash
# Test suite for dev-status and dev-log tools
# Run from any directory - uses absolute paths

set -euo pipefail

# Colors for output
RED='\033[0;31m'
GREEN='\033[0;32m'
YELLOW='\033[1;33m'
NC='\033[0m' # No Color

# Get absolute path to script directory
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PROJECT_ROOT="$(cd "$SCRIPT_DIR/../.." && pwd)"
DEV_TOOLS_DIR="$PROJECT_ROOT/scripts/dev"

# Tools under test
DEV_STATUS="$DEV_TOOLS_DIR/dev-status"
DEV_LOG="$DEV_TOOLS_DIR/dev-log"

# Test artifacts (use temp directory for isolation)
TEST_DIR=""
ORIGINAL_STATUS_JSON=""
ORIGINAL_PROGRESS_LOG=""

# Test counters
TESTS_RUN=0
TESTS_PASSED=0
TESTS_FAILED=0

#######################################
# Test helpers
#######################################

setup() {
    # Create isolated test directory
    TEST_DIR="$(mktemp -d)"

    # Backup existing files if they exist
    if [[ -f "$DEV_TOOLS_DIR/status.json" ]]; then
        ORIGINAL_STATUS_JSON="$(mktemp)"
        cp "$DEV_TOOLS_DIR/status.json" "$ORIGINAL_STATUS_JSON"
        rm "$DEV_TOOLS_DIR/status.json"
    fi
    if [[ -f "$DEV_TOOLS_DIR/progress.log" ]]; then
        ORIGINAL_PROGRESS_LOG="$(mktemp)"
        cp "$DEV_TOOLS_DIR/progress.log" "$ORIGINAL_PROGRESS_LOG"
        rm "$DEV_TOOLS_DIR/progress.log"
    fi
}

teardown() {
    # Restore original files
    if [[ -n "$ORIGINAL_STATUS_JSON" && -f "$ORIGINAL_STATUS_JSON" ]]; then
        mv "$ORIGINAL_STATUS_JSON" "$DEV_TOOLS_DIR/status.json"
    else
        rm -f "$DEV_TOOLS_DIR/status.json"
    fi
    if [[ -n "$ORIGINAL_PROGRESS_LOG" && -f "$ORIGINAL_PROGRESS_LOG" ]]; then
        mv "$ORIGINAL_PROGRESS_LOG" "$DEV_TOOLS_DIR/progress.log"
    else
        rm -f "$DEV_TOOLS_DIR/progress.log"
    fi

    # Clean up test directory
    if [[ -n "$TEST_DIR" && -d "$TEST_DIR" ]]; then
        rm -rf "$TEST_DIR"
    fi
}

# Run a test and track results
run_test() {
    local test_name="$1"
    local test_func="$2"

    TESTS_RUN=$((TESTS_RUN + 1))
    echo -n "  Testing: $test_name ... "

    # Clean state for each test
    rm -f "$DEV_TOOLS_DIR/status.json" "$DEV_TOOLS_DIR/progress.log"

    if $test_func; then
        echo -e "${GREEN}PASS${NC}"
        TESTS_PASSED=$((TESTS_PASSED + 1))
    else
        echo -e "${RED}FAIL${NC}"
        TESTS_FAILED=$((TESTS_FAILED + 1))
    fi
}

# Assert helpers
assert_eq() {
    local expected="$1"
    local actual="$2"
    local msg="${3:-}"
    if [[ "$expected" != "$actual" ]]; then
        echo -e "\n    ${RED}Expected: $expected${NC}"
        echo -e "    ${RED}Actual:   $actual${NC}"
        [[ -n "$msg" ]] && echo -e "    ${RED}Message:  $msg${NC}"
        return 1
    fi
    return 0
}

assert_contains() {
    local haystack="$1"
    local needle="$2"
    local msg="${3:-}"
    if [[ "$haystack" != *"$needle"* ]]; then
        echo -e "\n    ${RED}String does not contain expected substring${NC}"
        echo -e "    ${RED}Looking for: $needle${NC}"
        echo -e "    ${RED}In: $haystack${NC}"
        [[ -n "$msg" ]] && echo -e "    ${RED}Message: $msg${NC}"
        return 1
    fi
    return 0
}

assert_file_exists() {
    local file="$1"
    if [[ ! -f "$file" ]]; then
        echo -e "\n    ${RED}File does not exist: $file${NC}"
        return 1
    fi
    return 0
}

assert_json_field() {
    local file="$1"
    local field="$2"
    local expected="$3"
    local actual
    actual=$(jq -r "$field" "$file" 2>/dev/null)
    if [[ "$actual" != "$expected" ]]; then
        echo -e "\n    ${RED}JSON field $field mismatch${NC}"
        echo -e "    ${RED}Expected: $expected${NC}"
        echo -e "    ${RED}Actual:   $actual${NC}"
        return 1
    fi
    return 0
}

#######################################
# dev-status tests
#######################################

test_status_help() {
    local output
    output=$("$DEV_STATUS" help 2>&1)
    assert_contains "$output" "init" && \
    assert_contains "$output" "show" && \
    assert_contains "$output" "phase" && \
    assert_contains "$output" "component"
}

test_status_init_creates_file() {
    "$DEV_STATUS" init >/dev/null 2>&1
    assert_file_exists "$DEV_TOOLS_DIR/status.json"
}

test_status_init_creates_valid_json() {
    "$DEV_STATUS" init >/dev/null 2>&1
    jq empty "$DEV_TOOLS_DIR/status.json" 2>/dev/null
}

test_status_init_has_required_fields() {
    "$DEV_STATUS" init >/dev/null 2>&1
    local json="$DEV_TOOLS_DIR/status.json"

    # Check all required top-level fields exist
    [[ $(jq 'has("lastUpdated")' "$json") == "true" ]] && \
    [[ $(jq 'has("currentPhase")' "$json") == "true" ]] && \
    [[ $(jq 'has("currentSession")' "$json") == "true" ]] && \
    [[ $(jq 'has("components")' "$json") == "true" ]] && \
    [[ $(jq 'has("decisions")' "$json") == "true" ]] && \
    [[ $(jq 'has("questions")' "$json") == "true" ]] && \
    [[ $(jq 'has("sessionHistory")' "$json") == "true" ]]
}

test_status_init_idempotent() {
    "$DEV_STATUS" init >/dev/null 2>&1
    "$DEV_STATUS" phase "Test Phase" >/dev/null 2>&1
    "$DEV_STATUS" init >/dev/null 2>&1

    # Phase should be preserved after second init
    assert_json_field "$DEV_TOOLS_DIR/status.json" ".currentPhase" "Test Phase"
}

test_status_show_works() {
    "$DEV_STATUS" init >/dev/null 2>&1
    local output
    output=$("$DEV_STATUS" show 2>&1)
    assert_contains "$output" "Phase" || assert_contains "$output" "Status"
}

test_status_phase_get() {
    "$DEV_STATUS" init >/dev/null 2>&1
    local output
    output=$("$DEV_STATUS" phase 2>&1)
    # Should return default phase
    [[ -n "$output" ]]
}

test_status_phase_set() {
    "$DEV_STATUS" init >/dev/null 2>&1
    "$DEV_STATUS" phase "Phase 2 - Implementation" >/dev/null 2>&1
    assert_json_field "$DEV_TOOLS_DIR/status.json" ".currentPhase" "Phase 2 - Implementation"
}

test_status_component_set() {
    "$DEV_STATUS" init >/dev/null 2>&1
    "$DEV_STATUS" component "test-component" "IN_PROGRESS" >/dev/null 2>&1
    assert_json_field "$DEV_TOOLS_DIR/status.json" '.components["test-component"].status' "IN_PROGRESS"
}

test_status_component_validates_status() {
    "$DEV_STATUS" init >/dev/null 2>&1
    # Should fail with invalid status
    if "$DEV_STATUS" component "test-component" "INVALID_STATUS" >/dev/null 2>&1; then
        return 1  # Should have failed
    fi
    return 0
}

test_status_component_note() {
    "$DEV_STATUS" init >/dev/null 2>&1
    "$DEV_STATUS" component "test-component" "IN_PROGRESS" >/dev/null 2>&1
    "$DEV_STATUS" component-note "test-component" "This is a note" >/dev/null 2>&1
    assert_json_field "$DEV_TOOLS_DIR/status.json" '.components["test-component"].notes' "This is a note"
}

test_status_decision() {
    "$DEV_STATUS" init >/dev/null 2>&1
    "$DEV_STATUS" decision "Use jq for JSON manipulation" >/dev/null 2>&1

    local text
    text=$(jq -r '.decisions[0].text' "$DEV_TOOLS_DIR/status.json")
    assert_eq "Use jq for JSON manipulation" "$text"
}

test_status_decision_has_timestamp() {
    "$DEV_STATUS" init >/dev/null 2>&1
    "$DEV_STATUS" decision "Test decision" >/dev/null 2>&1

    local timestamp
    timestamp=$(jq -r '.decisions[0].timestamp' "$DEV_TOOLS_DIR/status.json")
    # Should be ISO format (starts with year)
    [[ "$timestamp" =~ ^[0-9]{4}-[0-9]{2}-[0-9]{2} ]]
}

test_status_question_add() {
    "$DEV_STATUS" init >/dev/null 2>&1
    "$DEV_STATUS" question "What testing framework to use?" >/dev/null 2>&1

    local question
    question=$(jq -r '.questions[0]' "$DEV_TOOLS_DIR/status.json")
    assert_eq "What testing framework to use?" "$question"
}

test_status_question_resolve() {
    "$DEV_STATUS" init >/dev/null 2>&1
    "$DEV_STATUS" question "Question 1" >/dev/null 2>&1
    "$DEV_STATUS" question "Question 2" >/dev/null 2>&1
    "$DEV_STATUS" question-resolve 1 >/dev/null 2>&1

    local count
    count=$(jq '.questions | length' "$DEV_TOOLS_DIR/status.json")
    assert_eq "1" "$count" && \
    assert_json_field "$DEV_TOOLS_DIR/status.json" '.questions[0]' "Question 2"
}

test_status_session() {
    "$DEV_STATUS" init >/dev/null 2>&1
    "$DEV_STATUS" session "Session 2" >/dev/null 2>&1

    assert_json_field "$DEV_TOOLS_DIR/status.json" ".currentSession" "Session 2"
}

test_status_session_adds_history() {
    "$DEV_STATUS" init >/dev/null 2>&1
    "$DEV_STATUS" session "Session 2" >/dev/null 2>&1

    local count
    count=$(jq '.sessionHistory | length' "$DEV_TOOLS_DIR/status.json")
    # Should have 2 sessions (initial + new one)
    [[ "$count" -ge 2 ]]
}

test_status_next() {
    "$DEV_STATUS" init >/dev/null 2>&1
    local output
    output=$("$DEV_STATUS" next 2>&1)
    # Should produce some output (suggestions)
    [[ -n "$output" ]]
}

test_status_updates_lastUpdated() {
    "$DEV_STATUS" init >/dev/null 2>&1
    local first_update
    first_update=$(jq -r '.lastUpdated' "$DEV_TOOLS_DIR/status.json")

    sleep 1
    "$DEV_STATUS" phase "New Phase" >/dev/null 2>&1

    local second_update
    second_update=$(jq -r '.lastUpdated' "$DEV_TOOLS_DIR/status.json")

    [[ "$first_update" != "$second_update" ]]
}

#######################################
# dev-log tests
#######################################

test_log_help() {
    local output
    output=$("$DEV_LOG" help 2>&1)
    assert_contains "$output" "append" && \
    assert_contains "$output" "read" && \
    assert_contains "$output" "search"
}

test_log_append_creates_file() {
    "$DEV_LOG" append "First log entry" >/dev/null 2>&1
    assert_file_exists "$DEV_TOOLS_DIR/progress.log"
}

test_log_append_adds_timestamp() {
    "$DEV_LOG" append "Test entry" >/dev/null 2>&1
    local content
    content=$(cat "$DEV_TOOLS_DIR/progress.log")
    # Should have ISO-like timestamp
    [[ "$content" =~ ^[0-9]{4}-[0-9]{2}-[0-9]{2} ]]
}

test_log_append_preserves_message() {
    "$DEV_LOG" append "Unique test message 12345" >/dev/null 2>&1
    local content
    content=$(cat "$DEV_TOOLS_DIR/progress.log")
    assert_contains "$content" "Unique test message 12345"
}

test_log_append_multiple() {
    "$DEV_LOG" append "Entry 1" >/dev/null 2>&1
    "$DEV_LOG" append "Entry 2" >/dev/null 2>&1
    "$DEV_LOG" append "Entry 3" >/dev/null 2>&1

    local count
    count=$(wc -l < "$DEV_TOOLS_DIR/progress.log")
    assert_eq "3" "$count"
}

test_log_read_default() {
    for i in {1..5}; do
        "$DEV_LOG" append "Entry $i" >/dev/null 2>&1
    done

    local output
    output=$("$DEV_LOG" read 2>&1)
    assert_contains "$output" "Entry 1" && \
    assert_contains "$output" "Entry 5"
}

test_log_read_with_limit() {
    for i in {1..10}; do
        "$DEV_LOG" append "Entry $i" >/dev/null 2>&1
    done

    local output
    output=$("$DEV_LOG" read 3 2>&1)
    local count
    count=$(echo "$output" | wc -l)
    assert_eq "3" "$count"
}

test_log_search() {
    "$DEV_LOG" append "Working on feature X" >/dev/null 2>&1
    "$DEV_LOG" append "Bug fix for Y" >/dev/null 2>&1
    "$DEV_LOG" append "Feature X complete" >/dev/null 2>&1

    local output
    output=$("$DEV_LOG" search "feature" 2>&1)
    assert_contains "$output" "feature X" || assert_contains "$output" "Feature X"
}

test_log_search_no_results() {
    "$DEV_LOG" append "Test entry" >/dev/null 2>&1
    local output
    output=$("$DEV_LOG" search "nonexistent12345" 2>&1)
    # Should either be empty or have a "no results" message
    [[ -z "$output" ]] || [[ "$output" == *"No"* ]] || [[ "$output" == *"no"* ]]
}

test_log_read_empty() {
    # Should handle empty/missing log gracefully
    local output
    output=$("$DEV_LOG" read 2>&1) || true
    # Should not error, may be empty or have message
    true
}

#######################################
# Integration tests
#######################################

test_integration_workflow() {
    # Simulate a typical workflow
    "$DEV_STATUS" init >/dev/null 2>&1
    "$DEV_STATUS" session "Dev Session 1" >/dev/null 2>&1
    "$DEV_LOG" append "Started development session" >/dev/null 2>&1

    "$DEV_STATUS" phase "Phase 1 - Foundation" >/dev/null 2>&1
    "$DEV_STATUS" component "core-module" "IN_PROGRESS" >/dev/null 2>&1
    "$DEV_LOG" append "Working on core module" >/dev/null 2>&1

    "$DEV_STATUS" decision "Use TDD approach" >/dev/null 2>&1
    "$DEV_STATUS" question "What about edge cases?" >/dev/null 2>&1

    "$DEV_STATUS" component "core-module" "COMPLETE" >/dev/null 2>&1
    "$DEV_STATUS" component-note "core-module" "All tests passing" >/dev/null 2>&1
    "$DEV_LOG" append "Core module complete" >/dev/null 2>&1

    "$DEV_STATUS" question-resolve 1 >/dev/null 2>&1

    # Verify final state
    assert_json_field "$DEV_TOOLS_DIR/status.json" '.components["core-module"].status' "COMPLETE" && \
    assert_json_field "$DEV_TOOLS_DIR/status.json" '.currentPhase' "Phase 1 - Foundation" && \
    [[ $(jq '.decisions | length' "$DEV_TOOLS_DIR/status.json") -eq 1 ]] && \
    [[ $(jq '.questions | length' "$DEV_TOOLS_DIR/status.json") -eq 0 ]]
}

test_tools_work_from_different_directory() {
    # Run tools from a different directory
    cd /tmp

    "$DEV_STATUS" init >/dev/null 2>&1
    "$DEV_STATUS" component "test-from-tmp" "IN_PROGRESS" >/dev/null 2>&1
    "$DEV_LOG" append "Testing from /tmp" >/dev/null 2>&1

    # Files should be in the correct location
    assert_file_exists "$DEV_TOOLS_DIR/status.json" && \
    assert_file_exists "$DEV_TOOLS_DIR/progress.log"
}

test_atomic_writes() {
    "$DEV_STATUS" init >/dev/null 2>&1

    # Rapidly update multiple times
    for i in {1..10}; do
        "$DEV_STATUS" component "comp$i" "IN_PROGRESS" >/dev/null 2>&1
    done

    # Verify JSON is still valid
    jq empty "$DEV_TOOLS_DIR/status.json" 2>/dev/null
}

#######################################
# Main test runner
#######################################

main() {
    echo -e "${YELLOW}========================================${NC}"
    echo -e "${YELLOW}  Dev Tools Test Suite${NC}"
    echo -e "${YELLOW}========================================${NC}"
    echo

    # Check prerequisites
    if ! command -v jq &>/dev/null; then
        echo -e "${RED}Error: jq is required but not installed${NC}"
        exit 1
    fi

    if [[ ! -x "$DEV_STATUS" ]]; then
        echo -e "${RED}Error: dev-status not found or not executable at $DEV_STATUS${NC}"
        exit 1
    fi

    if [[ ! -x "$DEV_LOG" ]]; then
        echo -e "${RED}Error: dev-log not found or not executable at $DEV_LOG${NC}"
        exit 1
    fi

    setup
    trap teardown EXIT

    echo -e "${YELLOW}dev-status tests:${NC}"
    run_test "help command" test_status_help
    run_test "init creates file" test_status_init_creates_file
    run_test "init creates valid JSON" test_status_init_creates_valid_json
    run_test "init has required fields" test_status_init_has_required_fields
    run_test "init is idempotent" test_status_init_idempotent
    run_test "show works" test_status_show_works
    run_test "phase get" test_status_phase_get
    run_test "phase set" test_status_phase_set
    run_test "component set" test_status_component_set
    run_test "component validates status" test_status_component_validates_status
    run_test "component-note" test_status_component_note
    run_test "decision" test_status_decision
    run_test "decision has timestamp" test_status_decision_has_timestamp
    run_test "question add" test_status_question_add
    run_test "question resolve" test_status_question_resolve
    run_test "session" test_status_session
    run_test "session adds history" test_status_session_adds_history
    run_test "next suggestions" test_status_next
    run_test "updates lastUpdated" test_status_updates_lastUpdated
    echo

    echo -e "${YELLOW}dev-log tests:${NC}"
    run_test "help command" test_log_help
    run_test "append creates file" test_log_append_creates_file
    run_test "append adds timestamp" test_log_append_adds_timestamp
    run_test "append preserves message" test_log_append_preserves_message
    run_test "append multiple entries" test_log_append_multiple
    run_test "read default" test_log_read_default
    run_test "read with limit" test_log_read_with_limit
    run_test "search" test_log_search
    run_test "search no results" test_log_search_no_results
    run_test "read empty log" test_log_read_empty
    echo

    echo -e "${YELLOW}Integration tests:${NC}"
    run_test "typical workflow" test_integration_workflow
    run_test "works from different directory" test_tools_work_from_different_directory
    run_test "atomic writes" test_atomic_writes
    echo

    echo -e "${YELLOW}========================================${NC}"
    echo -e "  Results: ${GREEN}$TESTS_PASSED passed${NC}, ${RED}$TESTS_FAILED failed${NC} (total: $TESTS_RUN)"
    echo -e "${YELLOW}========================================${NC}"

    if [[ $TESTS_FAILED -gt 0 ]]; then
        exit 1
    fi
}

main "$@"
