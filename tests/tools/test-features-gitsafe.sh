#!/bin/bash
# test-features-gitsafe.sh - Tests for features and git-safe tools
#
# Sets up a temporary CLAUDE_CODE_THYSELF_HOME and test git repo.
# Tests all commands for both tools.
# Cleans up after itself.
#
# Usage: ./test-features-gitsafe.sh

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
TEST_AGENT_HOME=""

# Cleanup function
cleanup() {
    if [[ -n "$TEST_HOME" && -d "$TEST_HOME" ]]; then
        rm -rf "$TEST_HOME"
    fi
    if [[ -n "$TEST_AGENT_HOME" && -d "$TEST_AGENT_HOME" ]]; then
        rm -rf "$TEST_AGENT_HOME"
    fi
}
trap cleanup EXIT

# Setup test environment
setup() {
    TEST_HOME="$(mktemp -d)"
    TEST_AGENT_HOME="$(mktemp -d)"

    export CLAUDE_CODE_THYSELF_HOME="$TEST_HOME"
    export CLAUDE_CODE_THYSELF_LOG_DIR="${TEST_HOME}/log"
    export CLAUDE_CODE_THYSELF_AGENT_HOME="$TEST_AGENT_HOME"
    export AGENT_SESSION_ID="test-session-$$"

    mkdir -p "${TEST_HOME}/state"
    mkdir -p "${TEST_HOME}/log"
    mkdir -p "${TEST_HOME}/tools"

    # Setup test git repository
    mkdir -p "${TEST_AGENT_HOME}/dev"
    git -C "${TEST_AGENT_HOME}/dev" init --initial-branch=main
    git -C "${TEST_AGENT_HOME}/dev" config user.email "test@example.com"
    git -C "${TEST_AGENT_HOME}/dev" config user.name "Test User"

    # Create initial commit
    echo "# Test Project" > "${TEST_AGENT_HOME}/dev/README.md"
    git -C "${TEST_AGENT_HOME}/dev" add README.md
    git -C "${TEST_AGENT_HOME}/dev" commit -m "Initial commit for testing"

    echo "Test environment: $TEST_HOME"
    echo "Test agent home:  $TEST_AGENT_HOME"
}

# Reset features state for clean tests
reset_features_state() {
    rm -f "${TEST_HOME}/state/feature_list.json"
    rm -rf "${TEST_HOME}/state/evidence"
}

# Reset git state for clean tests
reset_git_state() {
    git -C "${TEST_AGENT_HOME}/dev" checkout main 2>/dev/null || true
    git -C "${TEST_AGENT_HOME}/dev" reset --hard HEAD 2>/dev/null || true

    # Delete all branches except main
    local branches
    branches="$(git -C "${TEST_AGENT_HOME}/dev" branch | grep -v '^\*' | grep -v 'main' || true)"
    for branch in $branches; do
        git -C "${TEST_AGENT_HOME}/dev" branch -D "$branch" 2>/dev/null || true
    done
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

assert_dir_exists() {
    local dirpath="$1"
    local message="${2:-Directory exists: $dirpath}"

    TESTS_RUN=$((TESTS_RUN + 1))

    if [[ -d "$dirpath" ]]; then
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

# ============================================================================
# Features Tests
# ============================================================================

test_features_help() {
    echo ""
    echo -e "${YELLOW}=== Features: help command ===${NC}"

    local output
    output="$("${TOOLS_DIR}/features" help 2>&1)"

    assert_contains "$output" "Usage:" "Help shows usage"
    assert_contains "$output" "list" "Help mentions list command"
    assert_contains "$output" "get" "Help mentions get command"
    assert_contains "$output" "add" "Help mentions add command"
    assert_contains "$output" "mark-pass" "Help mentions mark-pass command"
    assert_contains "$output" "mark-fail" "Help mentions mark-fail command"
    assert_contains "$output" "stats" "Help mentions stats command"
}

test_features_add() {
    echo ""
    echo -e "${YELLOW}=== Features: add command ===${NC}"

    reset_features_state

    local output
    output="$("${TOOLS_DIR}/features" add test-feature core "Test feature description" 2>&1)"

    assert_contains "$output" "Added feature: test-feature" "Add confirms success"
    assert_file_exists "${TEST_HOME}/state/feature_list.json" "Features file created"

    # Verify JSON structure
    local json
    json="$(cat "${TEST_HOME}/state/feature_list.json")"
    local feature
    feature="$(echo "$json" | jq '.[0]')"

    assert_json_field "$feature" "id" "test-feature" "Feature ID matches"
    assert_json_field "$feature" "category" "core" "Category matches"
    assert_json_field "$feature" "description" "Test feature description" "Description matches"
    assert_json_field "$feature" "passes" "false" "Default passes is false"
}

test_features_add_duplicate_fails() {
    echo ""
    echo -e "${YELLOW}=== Features: add duplicate fails ===${NC}"

    reset_features_state

    "${TOOLS_DIR}/features" add dup-feature core "First feature" 2>&1

    local output
    local exit_code=0
    output="$("${TOOLS_DIR}/features" add dup-feature core "Duplicate feature" 2>&1)" || exit_code=$?

    assert_exit_code "1" "$exit_code" "Duplicate add returns error code"
    assert_contains "$output" "already exists" "Error mentions feature exists"
}

test_features_get() {
    echo ""
    echo -e "${YELLOW}=== Features: get command ===${NC}"

    reset_features_state

    "${TOOLS_DIR}/features" add get-test core "Feature for get test" 2>&1

    local output
    output="$("${TOOLS_DIR}/features" get get-test 2>&1)"

    assert_contains "$output" "get-test" "Get returns feature ID"
    assert_contains "$output" "Feature for get test" "Get returns description"
}

test_features_get_not_found() {
    echo ""
    echo -e "${YELLOW}=== Features: get not found ===${NC}"

    reset_features_state

    local output
    local exit_code=0
    output="$("${TOOLS_DIR}/features" get nonexistent-feature 2>&1)" || exit_code=$?

    assert_exit_code "1" "$exit_code" "Get nonexistent returns error code"
    assert_contains "$output" "not found" "Error mentions feature not found"
}

test_features_list() {
    echo ""
    echo -e "${YELLOW}=== Features: list command ===${NC}"

    reset_features_state

    "${TOOLS_DIR}/features" add list-test-1 core "First feature" 2>&1
    "${TOOLS_DIR}/features" add list-test-2 auth "Second feature" 2>&1

    local output
    output="$("${TOOLS_DIR}/features" list 2>&1)"

    assert_contains "$output" "list-test-1" "List shows first feature"
    assert_contains "$output" "list-test-2" "List shows second feature"

    # Test category filter
    output="$("${TOOLS_DIR}/features" list core 2>&1)"
    assert_contains "$output" "list-test-1" "Category filter shows core feature"
    assert_not_contains "$output" "list-test-2" "Category filter excludes auth feature"
}

test_features_mark_pass_requires_evidence() {
    echo ""
    echo -e "${YELLOW}=== Features: mark-pass requires evidence ===${NC}"

    reset_features_state

    "${TOOLS_DIR}/features" add pass-test core "Feature for pass test" 2>&1

    # Test without evidence file
    local output
    local exit_code=0
    output="$("${TOOLS_DIR}/features" mark-pass pass-test 2>&1)" || exit_code=$?

    assert_exit_code "1" "$exit_code" "mark-pass without evidence returns error"
    assert_contains "$output" "Evidence file required" "Error mentions evidence required"
}

test_features_mark_pass_requires_min_lines() {
    echo ""
    echo -e "${YELLOW}=== Features: mark-pass requires minimum lines ===${NC}"

    reset_features_state

    "${TOOLS_DIR}/features" add min-lines-test core "Feature for min lines test" 2>&1

    # Create evidence file with only 2 lines
    local evidence_file="${TEST_HOME}/short-evidence.txt"
    echo -e "Line 1\nLine 2" > "$evidence_file"

    local output
    local exit_code=0
    output="$("${TOOLS_DIR}/features" mark-pass min-lines-test "$evidence_file" 2>&1)" || exit_code=$?

    assert_exit_code "1" "$exit_code" "mark-pass with short evidence returns error"
    assert_contains "$output" "too short" "Error mentions evidence too short"
}

test_features_mark_pass_success() {
    echo ""
    echo -e "${YELLOW}=== Features: mark-pass success ===${NC}"

    reset_features_state

    "${TOOLS_DIR}/features" add pass-success-test core "Feature for pass success test" 2>&1

    # Create valid evidence file
    local evidence_file="${TEST_HOME}/valid-evidence.txt"
    cat > "$evidence_file" << 'EOF'
Test Output
===========
Running test suite...
All 5 tests passed
Test completed successfully
EOF

    local output
    output="$("${TOOLS_DIR}/features" mark-pass pass-success-test "$evidence_file" 2>&1)"

    assert_contains "$output" "Marked feature 'pass-success-test' as passing" "mark-pass confirms success"
    assert_contains "$output" "Evidence archived" "mark-pass mentions evidence archived"

    # Verify feature status
    local json
    json="$("${TOOLS_DIR}/features" get pass-success-test 2>&1)"
    assert_json_field "$json" "passes" "true" "Feature passes is true"

    # Verify evidence directory exists
    assert_dir_exists "${TEST_HOME}/state/evidence" "Evidence directory created"
}

test_features_mark_fail() {
    echo ""
    echo -e "${YELLOW}=== Features: mark-fail command ===${NC}"

    reset_features_state

    "${TOOLS_DIR}/features" add fail-test core "Feature for fail test" 2>&1

    local output
    output="$("${TOOLS_DIR}/features" mark-fail fail-test "Tests are failing" 2>&1)"

    assert_contains "$output" "Marked feature 'fail-test' as failing" "mark-fail confirms success"

    # Verify feature status
    local json
    json="$("${TOOLS_DIR}/features" get fail-test 2>&1)"
    assert_json_field "$json" "passes" "false" "Feature passes is false"
    assert_json_field "$json" "failure_reason" "Tests are failing" "Failure reason recorded"
}

test_features_stats() {
    echo ""
    echo -e "${YELLOW}=== Features: stats command ===${NC}"

    reset_features_state

    "${TOOLS_DIR}/features" add stats-1 core "Feature 1" 2>&1
    "${TOOLS_DIR}/features" add stats-2 core "Feature 2" 2>&1
    "${TOOLS_DIR}/features" add stats-3 core "Feature 3" 2>&1

    # Mark one as passing
    local evidence_file="${TEST_HOME}/stats-evidence.txt"
    cat > "$evidence_file" << 'EOF'
Test output line 1
Test output line 2
Test output line 3
EOF
    "${TOOLS_DIR}/features" mark-pass stats-1 "$evidence_file" 2>&1

    local output
    output="$("${TOOLS_DIR}/features" stats 2>&1)"

    assert_contains "$output" "Total:   3" "Stats shows total"
    assert_contains "$output" "Passing: 1" "Stats shows passing"
    assert_contains "$output" "Failing: 2" "Stats shows failing"
    assert_contains "$output" "Progress: 33%" "Stats shows percentage"
}

test_features_list_filters() {
    echo ""
    echo -e "${YELLOW}=== Features: list filters ===${NC}"

    reset_features_state

    "${TOOLS_DIR}/features" add filter-1 core "Feature 1" 2>&1
    "${TOOLS_DIR}/features" add filter-2 core "Feature 2" 2>&1

    # Mark one as passing
    local evidence_file="${TEST_HOME}/filter-evidence.txt"
    cat > "$evidence_file" << 'EOF'
Test output line 1
Test output line 2
Test output line 3
EOF
    "${TOOLS_DIR}/features" mark-pass filter-1 "$evidence_file" 2>&1

    # Test pending filter
    local output
    output="$("${TOOLS_DIR}/features" list pending 2>&1)"
    assert_contains "$output" "filter-2" "Pending filter shows failing feature"
    assert_not_contains "$output" "filter-1" "Pending filter excludes passing feature"

    # Test passing filter
    output="$("${TOOLS_DIR}/features" list passing 2>&1)"
    assert_contains "$output" "filter-1" "Passing filter shows passing feature"
    assert_not_contains "$output" "filter-2" "Passing filter excludes failing feature"
}

# ============================================================================
# Git-Safe Tests
# ============================================================================

test_gitsafe_help() {
    echo ""
    echo -e "${YELLOW}=== Git-Safe: help command ===${NC}"

    local output
    output="$("${TOOLS_DIR}/git-safe" help 2>&1)"

    assert_contains "$output" "Usage:" "Help shows usage"
    assert_contains "$output" "status" "Help mentions status command"
    assert_contains "$output" "log" "Help mentions log command"
    assert_contains "$output" "branch" "Help mentions branch command"
    assert_contains "$output" "commit" "Help mentions commit command"
    assert_contains "$output" "push" "Help mentions push command"
    assert_contains "$output" "merge" "Help mentions merge command"
}

test_gitsafe_status() {
    echo ""
    echo -e "${YELLOW}=== Git-Safe: status command ===${NC}"

    reset_git_state

    # Create a new file
    echo "New content" > "${TEST_AGENT_HOME}/dev/new-file.txt"

    local output
    output="$("${TOOLS_DIR}/git-safe" status 2>&1)"

    assert_contains "$output" "new-file.txt" "Status shows new file"
}

test_gitsafe_log() {
    echo ""
    echo -e "${YELLOW}=== Git-Safe: log command ===${NC}"

    reset_git_state

    local output
    output="$("${TOOLS_DIR}/git-safe" log 2>&1)"

    assert_contains "$output" "Initial commit" "Log shows initial commit"
}

test_gitsafe_branch_create_naming() {
    echo ""
    echo -e "${YELLOW}=== Git-Safe: branch create naming convention ===${NC}"

    reset_git_state

    # Test invalid branch name
    local output
    local exit_code=0
    output="$("${TOOLS_DIR}/git-safe" branch create invalid-name 2>&1)" || exit_code=$?

    assert_exit_code "1" "$exit_code" "Invalid branch name returns error"
    assert_contains "$output" "must start with" "Error mentions naming convention"

    # Test valid branch names
    for prefix in "dev" "feature/test" "fix/bug" "experiment/new"; do
        reset_git_state
        output="$("${TOOLS_DIR}/git-safe" branch create "$prefix" 2>&1)" || true
        assert_contains "$output" "Created" "Valid branch '$prefix' created"
    done
}

test_gitsafe_branch_delete_protection() {
    echo ""
    echo -e "${YELLOW}=== Git-Safe: branch delete protection ===${NC}"

    reset_git_state

    local output
    local exit_code=0
    output="$("${TOOLS_DIR}/git-safe" branch delete main 2>&1)" || exit_code=$?

    assert_exit_code "1" "$exit_code" "Delete main returns error"
    assert_contains "$output" "Cannot delete" "Error mentions cannot delete main"
}

test_gitsafe_branch_operations() {
    echo ""
    echo -e "${YELLOW}=== Git-Safe: branch operations ===${NC}"

    reset_git_state

    # Create branch
    "${TOOLS_DIR}/git-safe" branch create feature/test-ops 2>&1

    # Check current branch
    local output
    output="$("${TOOLS_DIR}/git-safe" branch current 2>&1)"
    assert_equals "feature/test-ops" "$output" "Current branch is feature/test-ops"

    # List branches
    output="$("${TOOLS_DIR}/git-safe" branch list 2>&1)"
    assert_contains "$output" "feature/test-ops" "Branch list shows new branch"
    assert_contains "$output" "main" "Branch list shows main"

    # Switch back to main
    "${TOOLS_DIR}/git-safe" branch switch main 2>&1
    output="$("${TOOLS_DIR}/git-safe" branch current 2>&1)"
    assert_equals "main" "$output" "Switched back to main"

    # Delete branch
    output="$("${TOOLS_DIR}/git-safe" branch delete feature/test-ops 2>&1)"
    assert_contains "$output" "Deleted branch" "Branch deleted successfully"
}

test_gitsafe_add_commit() {
    echo ""
    echo -e "${YELLOW}=== Git-Safe: add and commit ===${NC}"

    reset_git_state

    # Create a new file
    echo "Test content for commit" > "${TEST_AGENT_HOME}/dev/commit-test.txt"

    # Add files
    local output
    output="$("${TOOLS_DIR}/git-safe" add 2>&1)"
    assert_contains "$output" "Staged all changes" "Add confirms staging"

    # Commit with valid message
    output="$("${TOOLS_DIR}/git-safe" commit "Add test file for commit testing" 2>&1)"
    assert_contains "$output" "Committed:" "Commit confirms success"
}

test_gitsafe_commit_min_length() {
    echo ""
    echo -e "${YELLOW}=== Git-Safe: commit message minimum length ===${NC}"

    reset_git_state

    # Create a new file
    echo "Test content" > "${TEST_AGENT_HOME}/dev/short-msg.txt"
    "${TOOLS_DIR}/git-safe" add 2>&1

    # Try commit with short message
    local output
    local exit_code=0
    output="$("${TOOLS_DIR}/git-safe" commit "Short" 2>&1)" || exit_code=$?

    assert_exit_code "1" "$exit_code" "Short message returns error"
    assert_contains "$output" "too short" "Error mentions message too short"
}

test_gitsafe_push_main_protection() {
    echo ""
    echo -e "${YELLOW}=== Git-Safe: push main protection ===${NC}"

    reset_git_state

    local output
    local exit_code=0
    output="$("${TOOLS_DIR}/git-safe" push main 2>&1)" || exit_code=$?

    assert_exit_code "1" "$exit_code" "Push to main returns error"
    assert_contains "$output" "Cannot push directly to main" "Error mentions cannot push to main"
}

test_gitsafe_diff() {
    echo ""
    echo -e "${YELLOW}=== Git-Safe: diff command ===${NC}"

    reset_git_state

    # Create and stage a file
    echo "Diff test content" > "${TEST_AGENT_HOME}/dev/diff-test.txt"
    "${TOOLS_DIR}/git-safe" add 2>&1

    local output
    output="$("${TOOLS_DIR}/git-safe" diff 2>&1)"

    assert_contains "$output" "Diff test content" "Diff shows staged changes"
}

test_gitsafe_stash() {
    echo ""
    echo -e "${YELLOW}=== Git-Safe: stash operations ===${NC}"

    reset_git_state

    # Create uncommitted changes
    echo "Stash test content" > "${TEST_AGENT_HOME}/dev/stash-test.txt"
    git -C "${TEST_AGENT_HOME}/dev" add stash-test.txt

    # Stash changes
    local output
    output="$("${TOOLS_DIR}/git-safe" stash push "Test stash" 2>&1)"
    assert_contains "$output" "stashed" "Stash push confirms success"

    # List stashes
    output="$("${TOOLS_DIR}/git-safe" stash list 2>&1)"
    assert_contains "$output" "Test stash" "Stash list shows stash"

    # Pop stash
    output="$("${TOOLS_DIR}/git-safe" stash pop 2>&1)"
    assert_contains "$output" "applied" "Stash pop confirms success"
}

test_gitsafe_reset_validation() {
    echo ""
    echo -e "${YELLOW}=== Git-Safe: reset validation ===${NC}"

    reset_git_state

    # Test invalid reset target
    local output
    local exit_code=0
    output="$("${TOOLS_DIR}/git-safe" reset "some-invalid-ref" 2>&1)" || exit_code=$?

    assert_exit_code "1" "$exit_code" "Invalid reset target returns error"
    assert_contains "$output" "Invalid reset target" "Error mentions invalid target"

    # Test valid reset targets (HEAD references)
    output="$("${TOOLS_DIR}/git-safe" reset HEAD 2>&1)"
    assert_contains "$output" "Reset" "Reset to HEAD succeeds"

    output="$("${TOOLS_DIR}/git-safe" reset HEAD~0 2>&1)"
    assert_contains "$output" "Reset" "Reset to HEAD~0 succeeds"
}

test_gitsafe_merge_requires_clean() {
    echo ""
    echo -e "${YELLOW}=== Git-Safe: merge requires clean working directory ===${NC}"

    reset_git_state

    # Create a feature branch with changes
    "${TOOLS_DIR}/git-safe" branch create feature/merge-test 2>&1
    echo "Feature content" > "${TEST_AGENT_HOME}/dev/feature.txt"
    "${TOOLS_DIR}/git-safe" add 2>&1
    "${TOOLS_DIR}/git-safe" commit "Add feature file for merge test" 2>&1

    # Switch to main and create uncommitted changes
    "${TOOLS_DIR}/git-safe" branch switch main 2>&1
    echo "Uncommitted changes" > "${TEST_AGENT_HOME}/dev/uncommitted.txt"
    git -C "${TEST_AGENT_HOME}/dev" add uncommitted.txt

    # Try to merge
    local output
    local exit_code=0
    output="$("${TOOLS_DIR}/git-safe" merge feature/merge-test main 2>&1)" || exit_code=$?

    assert_exit_code "1" "$exit_code" "Merge with dirty working dir returns error"
    assert_contains "$output" "not clean" "Error mentions working directory not clean"
}

# ============================================================================
# Main Test Runner
# ============================================================================

run_features_tests() {
    echo ""
    echo "========================================"
    echo "Running Features Tool Tests"
    echo "========================================"

    test_features_help
    test_features_add
    test_features_add_duplicate_fails
    test_features_get
    test_features_get_not_found
    test_features_list
    test_features_mark_pass_requires_evidence
    test_features_mark_pass_requires_min_lines
    test_features_mark_pass_success
    test_features_mark_fail
    test_features_stats
    test_features_list_filters
}

run_gitsafe_tests() {
    echo ""
    echo "========================================"
    echo "Running Git-Safe Tool Tests"
    echo "========================================"

    test_gitsafe_help
    test_gitsafe_status
    test_gitsafe_log
    test_gitsafe_branch_create_naming
    test_gitsafe_branch_delete_protection
    test_gitsafe_branch_operations
    test_gitsafe_add_commit
    test_gitsafe_commit_min_length
    test_gitsafe_push_main_protection
    test_gitsafe_diff
    test_gitsafe_stash
    test_gitsafe_reset_validation
    test_gitsafe_merge_requires_clean
}

main() {
    echo "========================================"
    echo "Features and Git-Safe Tool Tests"
    echo "========================================"

    setup

    run_features_tests
    run_gitsafe_tests

    echo ""
    echo "========================================"
    echo "Test Summary"
    echo "========================================"
    echo "Tests run:    $TESTS_RUN"
    echo -e "Tests passed: ${GREEN}$TESTS_PASSED${NC}"
    echo -e "Tests failed: ${RED}$TESTS_FAILED${NC}"

    if [[ $TESTS_FAILED -gt 0 ]]; then
        echo ""
        echo -e "${RED}SOME TESTS FAILED${NC}"
        exit 1
    else
        echo ""
        echo -e "${GREEN}ALL TESTS PASSED${NC}"
        exit 0
    fi
}

main "$@"
