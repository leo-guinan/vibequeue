#!/bin/bash
# Setup git hooks for pre-commit and pre-push validation

set -e

HOOKS_DIR=".git/hooks"
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PROJECT_ROOT="$(cd "$SCRIPT_DIR/.." && pwd)"

echo "Setting up git hooks..."

# Create hooks directory if it doesn't exist
mkdir -p "$HOOKS_DIR"

# Install pre-commit hook
if [ -f "$PROJECT_ROOT/.githooks/pre-commit" ]; then
    cp "$PROJECT_ROOT/.githooks/pre-commit" "$HOOKS_DIR/pre-commit"
    chmod +x "$HOOKS_DIR/pre-commit"
    echo "✓ Installed pre-commit hook"
else
    echo "✗ pre-commit hook not found"
    exit 1
fi

# Install pre-push hook
if [ -f "$PROJECT_ROOT/.githooks/pre-push" ]; then
    cp "$PROJECT_ROOT/.githooks/pre-push" "$HOOKS_DIR/pre-push"
    chmod +x "$HOOKS_DIR/pre-push"
    echo "✓ Installed pre-push hook"
else
    echo "✗ pre-push hook not found"
    exit 1
fi

echo ""
echo "Git hooks installed successfully!"
echo ""
echo "Pre-commit hook will:"
echo "  - Check code formatting"
echo "  - Run linter"
echo "  - Run unit tests"
echo ""
echo "Pre-push hook will:"
echo "  - Run full lint check"
echo "  - Run all unit tests"
echo "  - Build binaries"
echo "  - Run integration tests"
echo ""
echo "To skip hooks (not recommended):"
echo "  git commit --no-verify"
echo "  git push --no-verify"

