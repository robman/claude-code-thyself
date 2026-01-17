#!/bin/bash
# test-setup-scripts.sh - Validate setup scripts for 'Claude, Code Thyself'
#
# This test script validates:
#   - Config file parsing works
#   - Scripts have correct shebang and are executable
#   - Scripts source common.sh correctly
#   - Idempotency checks exist
#
# Usage: ./test-setup-scripts.sh
#
# Note: This is a static analysis test that does NOT run the setup scripts.
#       It validates the script structure and syntax.

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PROJECT_ROOT="$(cd "${SCRIPT_DIR}/../.." && pwd)"
SETUP_DIR="${PROJECT_ROOT}/scripts/setup"
CONFIG_DIR="${PROJECT_ROOT}/config"

# Colors for output
readonly COLOR_RED='\033[0;31m'
readonly COLOR_GREEN='\033[0;32m'
readonly COLOR_YELLOW='\033[0;33m'
readonly COLOR_RESET='\033[0m'

# Test counters
TESTS_RUN=0
TESTS_PASSED=0
TESTS_FAILED=0

# Test result functions
pass() {
    ((TESTS_PASSED++))
    echo -e "${COLOR_GREEN}[PASS]${COLOR_RESET} $1"
}

fail() {
    ((TESTS_FAILED++))
    echo -e "${COLOR_RED}[FAIL]${COLOR_RESET} $1"
}

skip() {
    echo -e "${COLOR_YELLOW}[SKIP]${COLOR_RESET} $1"
}

run_test() {
    local test_name="$1"
    ((TESTS_RUN++))
    echo -e "\n--- Test: $test_name ---"
}

echo "============================================"
echo "'Claude, Code Thyself' Setup Scripts Test Suite"
echo "============================================"
echo ""
echo "Project root: ${PROJECT_ROOT}"
echo "Setup dir: ${SETUP_DIR}"
echo ""

# ============================================
# Test: Config template exists
# ============================================
run_test "Config template exists"

if [[ -f "${CONFIG_DIR}/claude-code-thyself.conf.template" ]]; then
    pass "Config template file exists"
else
    fail "Config template file not found: ${CONFIG_DIR}/claude-code-thyself.conf.template"
fi

# ============================================
# Test: Config template has required variables
# ============================================
run_test "Config template has required variables"

REQUIRED_VARS=(
    "CLAUDE_CODE_THYSELF_ADMIN_USER"
    "CLAUDE_CODE_THYSELF_HOME"
    "CLAUDE_CODE_THYSELF_LOG_DIR"
    "CLAUDE_CODE_THYSELF_REPO_SOURCE"
    "CLAUDE_CODE_THYSELF_AGENT_HOME"
    "CLAUDE_MEM_PORT"
    "ANTHROPIC_API_KEY"
)

if [[ -f "${CONFIG_DIR}/claude-code-thyself.conf.template" ]]; then
    all_vars_present=true
    for var in "${REQUIRED_VARS[@]}"; do
        if grep -q "^${var}=" "${CONFIG_DIR}/claude-code-thyself.conf.template"; then
            pass "Config has variable: ${var}"
        else
            fail "Config missing variable: ${var}"
            all_vars_present=false
        fi
    done
else
    skip "Cannot check variables - config template missing"
fi

# ============================================
# Test: Common library exists
# ============================================
run_test "Common library exists"

if [[ -f "${SETUP_DIR}/lib/common.sh" ]]; then
    pass "Common library exists"
else
    fail "Common library not found: ${SETUP_DIR}/lib/common.sh"
fi

# ============================================
# Test: Common library has required functions
# ============================================
run_test "Common library has required functions"

REQUIRED_FUNCTIONS=(
    "load_config"
    "require_sudo"
    "log_info"
    "log_warn"
    "log_error"
    "check_user_exists"
    "ensure_directory"
)

if [[ -f "${SETUP_DIR}/lib/common.sh" ]]; then
    for func in "${REQUIRED_FUNCTIONS[@]}"; do
        if grep -qE "^${func}\(\)|^function ${func}" "${SETUP_DIR}/lib/common.sh"; then
            pass "Common library has function: ${func}"
        else
            fail "Common library missing function: ${func}"
        fi
    done
else
    skip "Cannot check functions - common library missing"
fi

# ============================================
# Test: Setup scripts exist
# ============================================
run_test "Setup scripts exist"

SETUP_SCRIPTS=(
    "00-prereqs.sh"
    "01-users.sh"
    "02-directories.sh"
    "03-clone-repo.sh"
    "setup-all.sh"
)

for script in "${SETUP_SCRIPTS[@]}"; do
    if [[ -f "${SETUP_DIR}/${script}" ]]; then
        pass "Script exists: ${script}"
    else
        fail "Script not found: ${script}"
    fi
done

# ============================================
# Test: Scripts have correct shebang
# ============================================
run_test "Scripts have correct shebang"

for script in "${SETUP_SCRIPTS[@]}"; do
    script_path="${SETUP_DIR}/${script}"
    if [[ -f "$script_path" ]]; then
        first_line=$(head -n1 "$script_path")
        if [[ "$first_line" == "#!/bin/bash" ]]; then
            pass "Correct shebang: ${script}"
        else
            fail "Incorrect shebang in ${script}: ${first_line}"
        fi
    fi
done

# Also check common.sh
if [[ -f "${SETUP_DIR}/lib/common.sh" ]]; then
    first_line=$(head -n1 "${SETUP_DIR}/lib/common.sh")
    if [[ "$first_line" == "#!/bin/bash" ]]; then
        pass "Correct shebang: lib/common.sh"
    else
        fail "Incorrect shebang in lib/common.sh: ${first_line}"
    fi
fi

# ============================================
# Test: Scripts are executable
# ============================================
run_test "Scripts are executable"

for script in "${SETUP_SCRIPTS[@]}"; do
    script_path="${SETUP_DIR}/${script}"
    if [[ -f "$script_path" ]]; then
        if [[ -x "$script_path" ]]; then
            pass "Executable: ${script}"
        else
            fail "Not executable: ${script}"
        fi
    fi
done

# ============================================
# Test: Scripts use set -euo pipefail
# ============================================
run_test "Scripts use strict mode (set -euo pipefail)"

for script in "${SETUP_SCRIPTS[@]}"; do
    script_path="${SETUP_DIR}/${script}"
    if [[ -f "$script_path" ]]; then
        if grep -q "set -euo pipefail" "$script_path"; then
            pass "Has strict mode: ${script}"
        else
            fail "Missing strict mode: ${script}"
        fi
    fi
done

# ============================================
# Test: Scripts source common.sh
# ============================================
run_test "Scripts source common.sh"

# All scripts except common.sh itself should source it
for script in "${SETUP_SCRIPTS[@]}"; do
    script_path="${SETUP_DIR}/${script}"
    if [[ -f "$script_path" ]]; then
        if grep -qE 'source.*common\.sh|\..*common\.sh' "$script_path"; then
            pass "Sources common.sh: ${script}"
        else
            fail "Does not source common.sh: ${script}"
        fi
    fi
done

# ============================================
# Test: Scripts have idempotency checks
# ============================================
run_test "Scripts have idempotency patterns"

# Check for common idempotency patterns
IDEMPOTENCY_PATTERNS=(
    "already exists"
    "already installed"
    "skipping"
    "skip"
    "if.*exist"
    "check_user_exists"
)

for script in "${SETUP_SCRIPTS[@]}"; do
    script_path="${SETUP_DIR}/${script}"
    if [[ -f "$script_path" ]]; then
        has_idempotency=false
        for pattern in "${IDEMPOTENCY_PATTERNS[@]}"; do
            if grep -qiE "$pattern" "$script_path"; then
                has_idempotency=true
                break
            fi
        done

        if [[ "$has_idempotency" == "true" ]]; then
            pass "Has idempotency checks: ${script}"
        else
            fail "Missing idempotency checks: ${script}"
        fi
    fi
done

# ============================================
# Test: Scripts have usage/description comments
# ============================================
run_test "Scripts have description comments"

for script in "${SETUP_SCRIPTS[@]}"; do
    script_path="${SETUP_DIR}/${script}"
    if [[ -f "$script_path" ]]; then
        # Check for comment block after shebang
        if head -n10 "$script_path" | grep -qE "^#.*Usage:|^#.*Prerequisites:|^#.*This script"; then
            pass "Has description: ${script}"
        else
            fail "Missing description: ${script}"
        fi
    fi
done

# ============================================
# Test: Bash syntax check
# ============================================
run_test "Bash syntax validation"

for script in "${SETUP_SCRIPTS[@]}"; do
    script_path="${SETUP_DIR}/${script}"
    if [[ -f "$script_path" ]]; then
        if bash -n "$script_path" 2>/dev/null; then
            pass "Valid syntax: ${script}"
        else
            fail "Syntax error: ${script}"
        fi
    fi
done

# Also check common.sh
if [[ -f "${SETUP_DIR}/lib/common.sh" ]]; then
    if bash -n "${SETUP_DIR}/lib/common.sh" 2>/dev/null; then
        pass "Valid syntax: lib/common.sh"
    else
        fail "Syntax error: lib/common.sh"
    fi
fi

# ============================================
# Test: Config file can be sourced (with mock values)
# ============================================
run_test "Config template can be sourced"

# Create a temporary config with filled-in values
TEMP_CONFIG=$(mktemp)
cp "${CONFIG_DIR}/claude-code-thyself.conf.template" "$TEMP_CONFIG" 2>/dev/null || true

if [[ -f "$TEMP_CONFIG" ]]; then
    # Fill in required values for sourcing test
    sed -i 's/CLAUDE_CODE_THYSELF_REPO_SOURCE=""/CLAUDE_CODE_THYSELF_REPO_SOURCE="https:\/\/example.com\/repo.git"/' "$TEMP_CONFIG"
    sed -i 's/ANTHROPIC_API_KEY=""/ANTHROPIC_API_KEY="test-key"/' "$TEMP_CONFIG"

    # Try to source it
    if ( source "$TEMP_CONFIG" 2>/dev/null ); then
        pass "Config template can be sourced"
    else
        fail "Config template cannot be sourced"
    fi

    rm -f "$TEMP_CONFIG"
else
    skip "Cannot test config sourcing - template missing"
fi

# ============================================
# Summary
# ============================================
echo ""
echo "============================================"
echo "Test Summary"
echo "============================================"
echo ""
echo "Tests run:    ${TESTS_RUN}"
echo -e "Tests passed: ${COLOR_GREEN}${TESTS_PASSED}${COLOR_RESET}"
echo -e "Tests failed: ${COLOR_RED}${TESTS_FAILED}${COLOR_RESET}"
echo ""

if [[ ${TESTS_FAILED} -eq 0 ]]; then
    echo -e "${COLOR_GREEN}All tests passed!${COLOR_RESET}"
    exit 0
else
    echo -e "${COLOR_RED}Some tests failed.${COLOR_RESET}"
    exit 1
fi
