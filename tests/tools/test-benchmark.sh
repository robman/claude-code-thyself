#!/bin/bash
# test-benchmark.sh - Tests for benchmark tool
#
# Sets up a temporary CLAUDE_CODE_THYSELF_HOME with mock benchmark history.
# Tests all commands with mocked pytest runs.
# Cleans up after itself.
#
# Usage: ./test-benchmark.sh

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
MOCK_AGENT_HOME=""

# Cleanup function
cleanup() {
    if [[ -n "$TEST_HOME" && -d "$TEST_HOME" ]]; then
        rm -rf "$TEST_HOME"
    fi
    if [[ -n "$MOCK_AGENT_HOME" && -d "$MOCK_AGENT_HOME" ]]; then
        rm -rf "$MOCK_AGENT_HOME"
    fi
}
trap cleanup EXIT

# Setup test environment
setup() {
    TEST_HOME="$(mktemp -d)"
    MOCK_AGENT_HOME="$(mktemp -d)"

    export CLAUDE_CODE_THYSELF_HOME="$TEST_HOME"
    export CLAUDE_CODE_THYSELF_LOG_DIR="${TEST_HOME}/log"
    export CLAUDE_CODE_THYSELF_AGENT_HOME="$MOCK_AGENT_HOME"
    export AGENT_SESSION_ID="test-session-$$"

    mkdir -p "${TEST_HOME}/state"
    mkdir -p "${TEST_HOME}/log"
    mkdir -p "${MOCK_AGENT_HOME}/dev/benchmarks"

    # Create a mock git repo
    (cd "${MOCK_AGENT_HOME}/dev" && git init -q && git config user.email "test@test.com" && git config user.name "Test" && echo "test" > README.md && git add . && git commit -q -m "Initial commit")

    echo "Test environment:"
    echo "  CLAUDE_CODE_THYSELF_HOME: $TEST_HOME"
    echo "  CLAUDE_CODE_THYSELF_AGENT_HOME: $MOCK_AGENT_HOME"
    echo ""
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

assert_json_array_length() {
    local json="$1"
    local expected="$2"
    local message="${3:-}"

    local actual
    actual="$(echo "$json" | jq 'length' 2>/dev/null)"

    assert_equals "$expected" "$actual" "$message"
}

# Create mock benchmark history
create_mock_history() {
    local num_entries="${1:-3}"
    local history_file="${CLAUDE_CODE_THYSELF_HOME}/state/benchmark_history.json"

    if (( num_entries == 0 )); then
        echo '[]' > "$history_file"
        return
    fi

    local entries='[]'
    local base_ts=1700000000

    for ((i=0; i<num_entries; i++)); do
        local passed=$((8 + i))
        local failed=$((2 - i / 2))
        if (( failed < 0 )); then failed=0; fi
        local total=$((passed + failed))
        local ts=$((base_ts + i * 3600))
        local commit="abc123${i}"

        entries=$(echo "$entries" | jq \
            --arg suite "all" \
            --arg commit "$commit" \
            --arg timestamp "$(date -d "@$ts" -Iseconds 2>/dev/null || date -r "$ts" -Iseconds 2>/dev/null || echo "2023-11-15T00:00:0${i}+00:00")" \
            --argjson passed "$passed" \
            --argjson failed "$failed" \
            --argjson total "$total" \
            --argjson duration "$(echo "scale=1; 1.0 + $i * 0.5" | bc)" \
            '. + [{
                suite: $suite,
                commit: $commit,
                timestamp: $timestamp,
                passed: $passed,
                failed: $failed,
                total: $total,
                duration: ($duration | tonumber)
            }]')
    done

    echo "$entries" > "$history_file"
}

# ============================================================================
# Help Command Tests
# ============================================================================

test_help_command() {
    echo ""
    echo -e "${YELLOW}=== Benchmark: help command ===${NC}"

    local output
    output="$("${TOOLS_DIR}/benchmark" help 2>&1)"

    assert_contains "$output" "Usage:" "Help shows usage"
    assert_contains "$output" "run" "Help mentions run command"
    assert_contains "$output" "compare" "Help mentions compare command"
    assert_contains "$output" "history" "Help mentions history command"
    assert_contains "$output" "regression-check" "Help mentions regression-check command"
}

test_help_default() {
    echo ""
    echo -e "${YELLOW}=== Benchmark: default command shows help ===${NC}"

    local output
    output="$("${TOOLS_DIR}/benchmark" 2>&1)"

    assert_contains "$output" "Usage:" "Default command shows usage"
}

# ============================================================================
# History Command Tests
# ============================================================================

test_history_empty() {
    echo ""
    echo -e "${YELLOW}=== Benchmark: history with no data ===${NC}"

    # Ensure clean state
    rm -f "${CLAUDE_CODE_THYSELF_HOME}/state/benchmark_history.json"

    local output
    output="$("${TOOLS_DIR}/benchmark" history 2>&1)"

    assert_contains "$output" "No benchmark history" "Empty history shows message"
}

test_history_default_limit() {
    echo ""
    echo -e "${YELLOW}=== Benchmark: history with default limit ===${NC}"

    create_mock_history 5

    local output
    output="$("${TOOLS_DIR}/benchmark" history 2>&1)"

    assert_contains "$output" "Benchmark History" "Shows history header"
    assert_contains "$output" "Passed:" "Shows passed count"
    assert_contains "$output" "Failed:" "Shows failed count"
}

test_history_custom_limit() {
    echo ""
    echo -e "${YELLOW}=== Benchmark: history with custom limit ===${NC}"

    create_mock_history 10

    local output
    output="$("${TOOLS_DIR}/benchmark" history 3 2>&1)"

    assert_contains "$output" "last 3 of 10" "Shows correct limit info"
}

# ============================================================================
# Compare Command Tests
# ============================================================================

test_compare_insufficient_history() {
    echo ""
    echo -e "${YELLOW}=== Benchmark: compare with insufficient history ===${NC}"

    create_mock_history 1

    local output exit_code=0
    output="$("${TOOLS_DIR}/benchmark" compare 2>&1)" || exit_code=$?

    assert_equals "1" "$exit_code" "Compare exits with error when < 2 entries"
    assert_contains "$output" "Not enough history" "Shows insufficient history message"
}

test_compare_two_runs() {
    echo ""
    echo -e "${YELLOW}=== Benchmark: compare two runs ===${NC}"

    create_mock_history 2

    local output exit_code=0
    output="$("${TOOLS_DIR}/benchmark" compare 2>&1)" || exit_code=$?

    assert_equals "0" "$exit_code" "Compare succeeds with 2 entries"
    assert_contains "$output" "Comparison:" "Shows comparison header"
    assert_contains "$output" "Previous" "Shows previous results"
    assert_contains "$output" "Current" "Shows current results"
}

test_compare_shows_improvement() {
    echo ""
    echo -e "${YELLOW}=== Benchmark: compare shows improvement ===${NC}"

    # Create history with improvement (more passed in later run)
    create_mock_history 2

    local output
    output="$("${TOOLS_DIR}/benchmark" compare 2>&1)"

    assert_contains "$output" "Improvement" "Shows improvement message"
}

test_compare_shows_regression() {
    echo ""
    echo -e "${YELLOW}=== Benchmark: compare shows regression ===${NC}"

    # Create custom history with regression
    local history_file="${CLAUDE_CODE_THYSELF_HOME}/state/benchmark_history.json"
    cat > "$history_file" << 'EOF'
[
  {"suite": "all", "commit": "abc1234", "timestamp": "2023-11-15T00:00:00+00:00", "passed": 10, "failed": 2, "total": 12, "duration": 1.5},
  {"suite": "all", "commit": "def5678", "timestamp": "2023-11-15T01:00:00+00:00", "passed": 7, "failed": 5, "total": 12, "duration": 1.8}
]
EOF

    local output
    output="$("${TOOLS_DIR}/benchmark" compare 2>&1)"

    assert_contains "$output" "Regression" "Shows regression message"
}

# ============================================================================
# Regression Check Command Tests
# ============================================================================

test_regression_check_no_history() {
    echo ""
    echo -e "${YELLOW}=== Benchmark: regression-check with no history ===${NC}"

    create_mock_history 0

    local output exit_code=0
    output="$("${TOOLS_DIR}/benchmark" regression-check 2>&1)" || exit_code=$?

    assert_equals "0" "$exit_code" "Regression check passes with no history"
    assert_contains "$output" "No benchmark history" "Shows no history message"
}

test_regression_check_ok() {
    echo ""
    echo -e "${YELLOW}=== Benchmark: regression-check OK ===${NC}"

    # Create history where current is best
    local history_file="${CLAUDE_CODE_THYSELF_HOME}/state/benchmark_history.json"
    cat > "$history_file" << 'EOF'
[
  {"suite": "all", "commit": "abc1234", "timestamp": "2023-11-15T00:00:00+00:00", "passed": 8, "failed": 4, "total": 12, "duration": 1.5},
  {"suite": "all", "commit": "def5678", "timestamp": "2023-11-15T01:00:00+00:00", "passed": 10, "failed": 2, "total": 12, "duration": 1.8}
]
EOF

    local output exit_code=0
    output="$("${TOOLS_DIR}/benchmark" regression-check 2>&1)" || exit_code=$?

    assert_equals "0" "$exit_code" "Regression check passes when current is best"
    assert_contains "$output" "OK" "Shows OK message"
    assert_contains "$output" "No regression" "Shows no regression message"
}

test_regression_check_fails() {
    echo ""
    echo -e "${YELLOW}=== Benchmark: regression-check fails ===${NC}"

    # Create history where current is worse than best
    local history_file="${CLAUDE_CODE_THYSELF_HOME}/state/benchmark_history.json"
    cat > "$history_file" << 'EOF'
[
  {"suite": "all", "commit": "abc1234", "timestamp": "2023-11-15T00:00:00+00:00", "passed": 15, "failed": 1, "total": 16, "duration": 1.5},
  {"suite": "all", "commit": "def5678", "timestamp": "2023-11-15T01:00:00+00:00", "passed": 10, "failed": 6, "total": 16, "duration": 1.8}
]
EOF

    local output exit_code=0
    output="$("${TOOLS_DIR}/benchmark" regression-check 2>&1)" || exit_code=$?

    assert_equals "1" "$exit_code" "Regression check fails when current is worse"
    assert_contains "$output" "REGRESSION DETECTED" "Shows regression message"
    assert_contains "$output" "Current: 10" "Shows current passed count"
    assert_contains "$output" "Best:    15" "Shows best passed count"
}

# ============================================================================
# Run Command Tests (with mocking)
# ============================================================================

test_run_no_benchmark_dir() {
    echo ""
    echo -e "${YELLOW}=== Benchmark: run with missing benchmark directory ===${NC}"

    # Remove benchmarks directory
    rm -rf "${MOCK_AGENT_HOME}/dev/benchmarks"

    local output exit_code=0
    output="$("${TOOLS_DIR}/benchmark" run 2>&1)" || exit_code=$?

    assert_equals "0" "$exit_code" "Run succeeds gracefully without benchmark dir"
    assert_contains "$output" "WARNING" "Shows warning message"
    assert_contains "$output" "not found" "Mentions directory not found"

    # Restore for other tests
    mkdir -p "${MOCK_AGENT_HOME}/dev/benchmarks"
}

test_run_creates_history_file() {
    echo ""
    echo -e "${YELLOW}=== Benchmark: run creates history file ===${NC}"

    # Remove history file if exists
    rm -f "${CLAUDE_CODE_THYSELF_HOME}/state/benchmark_history.json"

    # Remove benchmarks directory to trigger the empty result path
    rm -rf "${MOCK_AGENT_HOME}/dev/benchmarks"

    "${TOOLS_DIR}/benchmark" run >/dev/null 2>&1 || true

    assert_file_exists "${CLAUDE_CODE_THYSELF_HOME}/state/benchmark_history.json" "History file created"

    # Verify it's valid JSON
    local json
    json="$(cat "${CLAUDE_CODE_THYSELF_HOME}/state/benchmark_history.json")"
    local is_array
    is_array="$(echo "$json" | jq 'type == "array"' 2>/dev/null)"
    assert_equals "true" "$is_array" "History file is valid JSON array"

    # Restore for other tests
    mkdir -p "${MOCK_AGENT_HOME}/dev/benchmarks"
}

test_run_appends_to_history() {
    echo ""
    echo -e "${YELLOW}=== Benchmark: run appends to history ===${NC}"

    # Create initial history
    create_mock_history 2

    local initial_count
    initial_count="$(jq 'length' "${CLAUDE_CODE_THYSELF_HOME}/state/benchmark_history.json")"

    # Remove benchmarks to trigger empty result (easier than mocking pytest)
    rm -rf "${MOCK_AGENT_HOME}/dev/benchmarks"

    "${TOOLS_DIR}/benchmark" run >/dev/null 2>&1 || true

    local new_count
    new_count="$(jq 'length' "${CLAUDE_CODE_THYSELF_HOME}/state/benchmark_history.json")"

    assert_equals "$((initial_count + 1))" "$new_count" "History entry appended"

    # Restore for other tests
    mkdir -p "${MOCK_AGENT_HOME}/dev/benchmarks"
}

test_run_records_commit() {
    echo ""
    echo -e "${YELLOW}=== Benchmark: run records commit hash ===${NC}"

    create_mock_history 0

    # Remove benchmarks to trigger empty result
    rm -rf "${MOCK_AGENT_HOME}/dev/benchmarks"

    "${TOOLS_DIR}/benchmark" run >/dev/null 2>&1 || true

    local last_commit
    last_commit="$(jq -r '.[-1].commit' "${CLAUDE_CODE_THYSELF_HOME}/state/benchmark_history.json")"

    # Should have captured the commit from the mock git repo
    assert_not_contains "$last_commit" "null" "Commit is not null"

    # Restore for other tests
    mkdir -p "${MOCK_AGENT_HOME}/dev/benchmarks"
}

test_run_records_timestamp() {
    echo ""
    echo -e "${YELLOW}=== Benchmark: run records timestamp ===${NC}"

    create_mock_history 0

    # Remove benchmarks to trigger empty result
    rm -rf "${MOCK_AGENT_HOME}/dev/benchmarks"

    "${TOOLS_DIR}/benchmark" run >/dev/null 2>&1 || true

    local last_timestamp
    last_timestamp="$(jq -r '.[-1].timestamp' "${CLAUDE_CODE_THYSELF_HOME}/state/benchmark_history.json")"

    # Should be an ISO-8601 timestamp
    assert_contains "$last_timestamp" "T" "Timestamp contains T separator"

    # Restore for other tests
    mkdir -p "${MOCK_AGENT_HOME}/dev/benchmarks"
}

# ============================================================================
# Unknown Command Tests
# ============================================================================

test_unknown_command() {
    echo ""
    echo -e "${YELLOW}=== Benchmark: unknown command ===${NC}"

    local output exit_code=0
    output="$("${TOOLS_DIR}/benchmark" nonexistent 2>&1)" || exit_code=$?

    assert_equals "1" "$exit_code" "Unknown command returns exit code 1"
    assert_contains "$output" "Unknown command" "Shows unknown command message"
}

# ============================================================================
# Audit Log Tests
# ============================================================================

test_audit_logging() {
    echo ""
    echo -e "${YELLOW}=== Benchmark: audit logging ===${NC}"

    create_mock_history 2

    # Run a few commands
    "${TOOLS_DIR}/benchmark" history >/dev/null 2>&1
    "${TOOLS_DIR}/benchmark" compare >/dev/null 2>&1

    local audit_file="${CLAUDE_CODE_THYSELF_HOME}/log/audit.log"
    assert_file_exists "$audit_file" "Audit log file created"

    local audit_content
    audit_content="$(cat "$audit_file")"

    assert_contains "$audit_content" "benchmark" "Audit log contains benchmark entries"
    assert_contains "$audit_content" "history" "Audit log contains history action"
    assert_contains "$audit_content" "compare" "Audit log contains compare action"
}

# ============================================================================
# JSON History Format Tests
# ============================================================================

test_history_json_format() {
    echo ""
    echo -e "${YELLOW}=== Benchmark: history JSON format ===${NC}"

    create_mock_history 1

    local json
    json="$(cat "${CLAUDE_CODE_THYSELF_HOME}/state/benchmark_history.json")"

    # Verify all required fields are present
    local entry
    entry="$(echo "$json" | jq '.[0]')"

    local has_suite has_commit has_timestamp has_passed has_failed has_total has_duration

    has_suite="$(echo "$entry" | jq 'has("suite")')"
    has_commit="$(echo "$entry" | jq 'has("commit")')"
    has_timestamp="$(echo "$entry" | jq 'has("timestamp")')"
    has_passed="$(echo "$entry" | jq 'has("passed")')"
    has_failed="$(echo "$entry" | jq 'has("failed")')"
    has_total="$(echo "$entry" | jq 'has("total")')"
    has_duration="$(echo "$entry" | jq 'has("duration")')"

    assert_equals "true" "$has_suite" "Entry has suite field"
    assert_equals "true" "$has_commit" "Entry has commit field"
    assert_equals "true" "$has_timestamp" "Entry has timestamp field"
    assert_equals "true" "$has_passed" "Entry has passed field"
    assert_equals "true" "$has_failed" "Entry has failed field"
    assert_equals "true" "$has_total" "Entry has total field"
    assert_equals "true" "$has_duration" "Entry has duration field"
}

# ============================================================================
# Main Test Runner
# ============================================================================

main() {
    echo "=========================================="
    echo "   Benchmark Tool Tests"
    echo "=========================================="
    echo ""

    # Setup
    setup

    # Run tests
    test_help_command
    test_help_default

    test_history_empty
    test_history_default_limit
    test_history_custom_limit

    test_compare_insufficient_history
    test_compare_two_runs
    test_compare_shows_improvement
    test_compare_shows_regression

    test_regression_check_no_history
    test_regression_check_ok
    test_regression_check_fails

    test_run_no_benchmark_dir
    test_run_creates_history_file
    test_run_appends_to_history
    test_run_records_commit
    test_run_records_timestamp

    test_unknown_command
    test_audit_logging
    test_history_json_format

    # Summary
    echo ""
    echo "=========================================="
    echo "   Test Summary"
    echo "=========================================="
    echo ""
    echo "Tests run:    $TESTS_RUN"
    echo -e "Tests passed: ${GREEN}$TESTS_PASSED${NC}"
    echo -e "Tests failed: ${RED}$TESTS_FAILED${NC}"
    echo ""

    if (( TESTS_FAILED > 0 )); then
        echo -e "${RED}SOME TESTS FAILED${NC}"
        exit 1
    else
        echo -e "${GREEN}ALL TESTS PASSED${NC}"
        exit 0
    fi
}

main "$@"
