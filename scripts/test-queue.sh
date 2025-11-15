#!/bin/bash
set -e

# Comprehensive test script for VibeQueue
# Tests: enqueue, worker processing, scheduled jobs, retries, dead letters, cleanup

TEST_QUEUE_NAME="test-queue-$$"
TEST_QUEUE_BASE="${TEST_QUEUE_BASE:-/tmp/vq-test}"
TEST_QUEUE_DIR="$TEST_QUEUE_BASE/$TEST_QUEUE_NAME"
TEST_HANDLER="/tmp/vq-test-handler-$$"
BIN_DIR="${BIN_DIR:-./bin}"

# Colors for output
RED='\033[0;31m'
GREEN='\033[0;32m'
YELLOW='\033[1;33m'
NC='\033[0m' # No Color

# Counters (declare as integers for arithmetic)
declare -i TESTS_PASSED=0
declare -i TESTS_FAILED=0

# Cleanup function
cleanup() {
    echo -e "\n${YELLOW}Cleaning up test environment...${NC}"
    rm -rf "$TEST_QUEUE_DIR" 2>/dev/null || true
    rm -f "$TEST_HANDLER" 2>/dev/null || true
    # Remove test queue base if empty
    rmdir "$TEST_QUEUE_BASE" 2>/dev/null || true
}

trap cleanup EXIT

# Test helper functions
test_pass() {
    echo -e "${GREEN}✓${NC} $1"
    TESTS_PASSED=$((TESTS_PASSED + 1))
}

test_fail() {
    echo -e "${RED}✗${NC} $1"
    TESTS_FAILED=$((TESTS_FAILED + 1))
    return 1
}

test_assert() {
    local condition="$1"
    local message="$2"
    if eval "$condition"; then
        test_pass "$message"
    else
        test_fail "$message"
        return 1
    fi
}

# Check if binaries exist
check_binaries() {
    echo -e "\n${YELLOW}Checking binaries...${NC}"
    MISSING_BINS=()
    for bin in vq-enqueue vq-worker vq-promote vq-reap; do
        if [ -n "$BIN_DIR" ] && [ -f "$BIN_DIR/$bin" ]; then
            test_pass "Binary $bin exists"
        elif command -v "$bin" &> /dev/null; then
            test_pass "Binary $bin found in PATH"
            if [ -n "$BIN_DIR" ]; then
                BIN_DIR=""  # Use system binaries
            fi
        else
            MISSING_BINS+=("$bin")
        fi
    done
    
    if [ ${#MISSING_BINS[@]} -gt 0 ]; then
        for bin in "${MISSING_BINS[@]}"; do
            test_fail "Binary $bin not found"
        done
        echo "  Build binaries first: make build"
        exit 1
    fi
}

# Get binary path
bin_path() {
    local bin="$1"
    if [ -n "$BIN_DIR" ] && [ -f "$BIN_DIR/$bin" ]; then
        echo "$BIN_DIR/$bin"
    else
        echo "$bin"
    fi
}

# Setup test environment
setup_test_env() {
    echo -e "\n${YELLOW}Setting up test environment...${NC}"
    mkdir -p "$TEST_QUEUE_DIR"/{ready,in_progress,scheduled,dead,done}
    
    # Create a simple handler that succeeds
    cat > "$TEST_HANDLER" << 'EOF'
#!/bin/bash
# Read job JSON
job=$(cat)
# Extract payload
payload=$(echo "$job" | grep -o '"payload":[^}]*' | cut -d':' -f2- | tr -d ' ')
# For test, just echo and succeed
echo "Processing: $payload" >&2
exit 0
EOF
    chmod +x "$TEST_HANDLER"
    
    test_pass "Test environment created"
}

# Test 1: Basic enqueue and process
test_basic_enqueue_process() {
    echo -e "\n${YELLOW}Test 1: Basic enqueue and process${NC}"
    
    # Enqueue a job
    echo '{"test":"basic","value":42}' | $(bin_path vq-enqueue) \
        -base "$TEST_QUEUE_DIR" \
        -vis 30s \
        -max_retries 3 \
        -backoff 1s > /dev/null 2>&1
    
    READY_COUNT=$(ls -1 $TEST_QUEUE_DIR/ready/*.job 2>/dev/null | wc -l)
    test_assert "[ $READY_COUNT -gt 0 ]" "Job enqueued to ready/"
    
    # Process the job
    $(bin_path vq-worker) \
        -base "$TEST_QUEUE_DIR" \
        -cmd "$TEST_HANDLER" \
        -max 10 \
        -batch 10 > /dev/null 2>&1
    
    READY_COUNT=$(ls -1 $TEST_QUEUE_DIR/ready/*.job 2>/dev/null | wc -l)
    test_assert "[ $READY_COUNT -eq 0 ]" "Job removed from ready/"
    INPROG_COUNT=$(ls -1 $TEST_QUEUE_DIR/in_progress/*.job 2>/dev/null | wc -l)
    test_assert "[ $INPROG_COUNT -eq 0 ]" "Job not in in_progress/"
    DEAD_COUNT=$(ls -1 $TEST_QUEUE_DIR/dead/*.job 2>/dev/null | wc -l)
    test_assert "[ $DEAD_COUNT -eq 0 ]" "No jobs in dead/"
}

# Test 2: Scheduled jobs promotion
test_scheduled_promotion() {
    echo -e "\n${YELLOW}Test 2: Scheduled jobs promotion${NC}"
    
    # Enqueue a job scheduled for immediate execution (1 second ago)
    echo '{"test":"scheduled"}' | $(bin_path vq-enqueue) \
        -base "$TEST_QUEUE_DIR" \
        -delay -1s \
        -vis 30s \
        -max_retries 3 \
        -backoff 1s > /dev/null 2>&1
    
    # Wait a moment
    sleep 1
    
    # Promote scheduled jobs
    $(bin_path vq-promote) -base "$TEST_QUEUE_DIR" -max 100 > /dev/null 2>&1
    
    READY_COUNT=$(ls -1 $TEST_QUEUE_DIR/ready/*.job 2>/dev/null | wc -l)
    test_assert "[ $READY_COUNT -gt 0 ]" "Scheduled job promoted to ready/"
    SCHED_COUNT=$(ls -1 $TEST_QUEUE_DIR/scheduled/*.job 2>/dev/null | wc -l)
    test_assert "[ $SCHED_COUNT -eq 0 ]" "Job removed from scheduled/"
}

# Test 3: Failed job retry
test_failed_retry() {
    echo -e "\n${YELLOW}Test 3: Failed job retry${NC}"
    
    # Create a failing handler
    cat > "$TEST_HANDLER" << 'EOF'
#!/bin/bash
exit 1  # Always fail
EOF
    chmod +x "$TEST_HANDLER"
    
    # Enqueue a job
    echo '{"test":"retry"}' | $(bin_path vq-enqueue) \
        -base "$TEST_QUEUE_DIR" \
        -vis 5s \
        -max_retries 2 \
        -backoff 1s > /dev/null 2>&1
    
    # Process (will fail)
    $(bin_path vq-worker) \
        -base "$TEST_QUEUE_DIR" \
        -cmd "$TEST_HANDLER" \
        -max 10 \
        -batch 10 > /dev/null 2>&1
    
    # Job should be in scheduled/ for retry
    SCHED_COUNT=$(ls -1 $TEST_QUEUE_DIR/scheduled/*.job 2>/dev/null | wc -l)
    test_assert "[ $SCHED_COUNT -gt 0 ]" "Failed job moved to scheduled/ for retry"
    
    # Restore working handler
    cat > "$TEST_HANDLER" << 'EOF'
#!/bin/bash
exit 0
EOF
    chmod +x "$TEST_HANDLER"
}

# Test 4: Dead letter queue (max retries exceeded)
test_dead_letter() {
    echo -e "\n${YELLOW}Test 4: Dead letter queue${NC}"
    
    # Create a failing handler
    cat > "$TEST_HANDLER" << 'EOF'
#!/bin/bash
exit 1  # Always fail
EOF
    chmod +x "$TEST_HANDLER"
    
    # Enqueue a job with max_retries=1
    echo '{"test":"dead"}' | $(bin_path vq-enqueue) \
        -base "$TEST_QUEUE_DIR" \
        -vis 5s \
        -max_retries 1 \
        -backoff 1s > /dev/null 2>&1
    
    # Process twice (will fail both times)
    $(bin_path vq-worker) \
        -base "$TEST_QUEUE_DIR" \
        -cmd "$TEST_HANDLER" \
        -max 10 \
        -batch 10 > /dev/null 2>&1
    
    # Promote scheduled job
    sleep 2
    $(bin_path vq-promote) -base "$TEST_QUEUE_DIR" -max 100 > /dev/null 2>&1
    
    # Process again (should exceed max retries)
    $(bin_path vq-worker) \
        -base "$TEST_QUEUE_DIR" \
        -cmd "$TEST_HANDLER" \
        -max 10 \
        -batch 10 > /dev/null 2>&1
    
    # Job should be in dead/
    DEAD_COUNT=$(ls -1 $TEST_QUEUE_DIR/dead/*.job 2>/dev/null | wc -l)
    test_assert "[ $DEAD_COUNT -gt 0 ]" "Job moved to dead/ after max retries"
    
    # Restore working handler
    cat > "$TEST_HANDLER" << 'EOF'
#!/bin/bash
exit 0
EOF
    chmod +x "$TEST_HANDLER"
}

# Test 5: Lease expiration and reaping
test_lease_expiration() {
    echo -e "\n${YELLOW}Test 5: Lease expiration and reaping${NC}"
    
    # Enqueue a job
    echo '{"test":"lease"}' | $(bin_path vq-enqueue) \
        -base "$TEST_QUEUE_DIR" \
        -vis 2s \
        -max_retries 3 \
        -backoff 1s > /dev/null 2>&1
    
    # Lease the job (but don't complete it)
    $(bin_path vq-worker) \
        -base "$TEST_QUEUE_DIR" \
        -cmd "sleep 5" \
        -max 1 \
        -batch 10 > /dev/null 2>&1 &
    
    WORKER_PID=$!
    sleep 1
    
    # Job should be in in_progress/
    INPROG_COUNT=$(ls -1 $TEST_QUEUE_DIR/in_progress/*.job 2>/dev/null | wc -l)
    test_assert "[ $INPROG_COUNT -gt 0 ]" "Job leased to in_progress/"
    
    # Wait for lease to expire
    sleep 3
    
    # Reap expired leases
    $(bin_path vq-reap) -base "$TEST_QUEUE_DIR" -max 100 > /dev/null 2>&1
    
    # Job should be back in ready/
    READY_COUNT=$(ls -1 $TEST_QUEUE_DIR/ready/*.job 2>/dev/null | wc -l)
    test_assert "[ $READY_COUNT -gt 0 ]" "Expired lease moved back to ready/"
    
    # Clean up worker
    kill $WORKER_PID 2>/dev/null || true
    wait $WORKER_PID 2>/dev/null || true
}

# Test 6: Multiple jobs processing
test_multiple_jobs() {
    echo -e "\n${YELLOW}Test 6: Multiple jobs processing${NC}"
    
    # Clean up any remaining jobs from previous tests
    $(bin_path vq-worker) \
        -base "$TEST_QUEUE_DIR" \
        -cmd "$TEST_HANDLER" \
        -max 100 \
        -batch 100 > /dev/null 2>&1
    $(bin_path vq-promote) -base "$TEST_QUEUE_DIR" -max 1000 > /dev/null 2>&1
    $(bin_path vq-worker) \
        -base "$TEST_QUEUE_DIR" \
        -cmd "$TEST_HANDLER" \
        -max 100 \
        -batch 100 > /dev/null 2>&1
    
    # Enqueue 5 jobs
    for i in {1..5}; do
        echo "{\"test\":\"multiple\",\"id\":$i}" | $(bin_path vq-enqueue) \
            -base "$TEST_QUEUE_DIR" \
            -vis 30s \
            -max_retries 3 \
            -backoff 1s > /dev/null 2>&1
    done
    
    # Count jobs in ready/
    READY_COUNT=$(ls -1 $TEST_QUEUE_DIR/ready/*.job 2>/dev/null | wc -l)
    test_assert "[ $READY_COUNT -eq 5 ]" "5 jobs enqueued"
    
    # Process all jobs
    $(bin_path vq-worker) \
        -base "$TEST_QUEUE_DIR" \
        -cmd "$TEST_HANDLER" \
        -max 10 \
        -batch 10 > /dev/null 2>&1
    
    # All jobs should be processed
    READY_COUNT=$(ls -1 $TEST_QUEUE_DIR/ready/*.job 2>/dev/null | wc -l)
    test_assert "[ $READY_COUNT -eq 0 ]" "All jobs processed"
}

# Test 7: Cleanup validation
test_cleanup() {
    echo -e "\n${YELLOW}Test 7: Cleanup validation${NC}"
    
    # Process any remaining jobs
    $(bin_path vq-worker) \
        -base "$TEST_QUEUE_DIR" \
        -cmd "$TEST_HANDLER" \
        -max 100 \
        -batch 100 > /dev/null 2>&1
    
    # Promote any scheduled jobs
    $(bin_path vq-promote) -base "$TEST_QUEUE_DIR" -max 1000 > /dev/null 2>&1
    
    # Process again
    $(bin_path vq-worker) \
        -base "$TEST_QUEUE_DIR" \
        -cmd "$TEST_HANDLER" \
        -max 100 \
        -batch 100 > /dev/null 2>&1
    
    # Count remaining jobs (should only be dead letters from test 4)
    READY_COUNT=$(ls -1 $TEST_QUEUE_DIR/ready/*.job 2>/dev/null | wc -l)
    INPROG_COUNT=$(ls -1 $TEST_QUEUE_DIR/in_progress/*.job 2>/dev/null | wc -l)
    SCHED_COUNT=$(ls -1 $TEST_QUEUE_DIR/scheduled/*.job 2>/dev/null | wc -l)
    
    test_assert "[ $READY_COUNT -eq 0 ]" "No jobs in ready/"
    test_assert "[ $INPROG_COUNT -eq 0 ]" "No jobs in in_progress/"
    test_assert "[ $SCHED_COUNT -eq 0 ]" "No jobs in scheduled/"
    
    # Dead letters are expected from test 4
    DEAD_COUNT=$(ls -1 $TEST_QUEUE_DIR/dead/*.job 2>/dev/null | wc -l)
    if [ $DEAD_COUNT -gt 0 ]; then
        test_pass "Dead letter queue contains $DEAD_COUNT job(s) (expected)"
    fi
}

# Main test execution
main() {
    echo -e "${GREEN}========================================${NC}"
    echo -e "${GREEN}VibeQueue Integration Tests${NC}"
    echo -e "${GREEN}========================================${NC}"
    
    check_binaries
    setup_test_env
    
    test_basic_enqueue_process
    test_scheduled_promotion
    test_failed_retry
    test_dead_letter
    test_lease_expiration
    test_multiple_jobs
    test_cleanup
    
    # Print summary
    echo -e "\n${GREEN}========================================${NC}"
    echo -e "${GREEN}Test Summary${NC}"
    echo -e "${GREEN}========================================${NC}"
    echo -e "Passed: ${GREEN}$TESTS_PASSED${NC}"
    echo -e "Failed: ${RED}$TESTS_FAILED${NC}"
    echo -e "${GREEN}========================================${NC}\n"
    
    if [ $TESTS_FAILED -eq 0 ]; then
        echo -e "${GREEN}All tests passed!${NC}"
        exit 0
    else
        echo -e "${RED}Some tests failed!${NC}"
        exit 1
    fi
}

# Run tests
main "$@"

