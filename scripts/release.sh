#!/bin/bash
set -e

# Release script for VibeQueue
# Usage: ./scripts/release.sh [version]
# Example: ./scripts/release.sh 1.0.0

if [ -z "$1" ]; then
    echo "Usage: $0 <version>"
    echo "Example: $0 1.0.0"
    exit 1
fi

VERSION="$1"
TAG="v$VERSION"

# Validate version format (semver)
if ! [[ "$VERSION" =~ ^[0-9]+\.[0-9]+\.[0-9]+(-[a-zA-Z0-9]+)?$ ]]; then
    echo "Error: Version must be in semver format (e.g., 1.0.0 or 1.0.0-beta)"
    exit 1
fi

echo "Preparing release $VERSION..."

# Check if we're on main branch
CURRENT_BRANCH=$(git rev-parse --abbrev-ref HEAD)
if [ "$CURRENT_BRANCH" != "main" ]; then
    echo "Warning: Not on main branch (currently on $CURRENT_BRANCH)"
    read -p "Continue anyway? (y/N) " -n 1 -r
    echo
    if [[ ! $REPLY =~ ^[Yy]$ ]]; then
        exit 1
    fi
fi

# Check for uncommitted changes
if ! git diff-index --quiet HEAD --; then
    echo "Error: You have uncommitted changes. Commit or stash them first."
    exit 1
fi

# Check if tag already exists
if git rev-parse "$TAG" >/dev/null 2>&1; then
    echo "Error: Tag $TAG already exists"
    exit 1
fi

# Run tests
echo "Running tests..."
make test
chmod +x scripts/test-queue.sh
scripts/test-queue.sh

# Build binaries
echo "Building binaries..."
make build-linux

# Update version in files (if needed)
# You can add version updates here, e.g., updating a VERSION file

# Create git tag
echo "Creating tag $TAG..."
git tag -a "$TAG" -m "Release $VERSION"

# Show what will be pushed
echo ""
echo "Ready to release $VERSION"
echo "Tag: $TAG"
echo ""
echo "To complete the release:"
echo "  1. Review the tag: git show $TAG"
echo "  2. Push the tag: git push origin $TAG"
echo "  3. GitHub Actions will automatically create the release"
echo ""
read -p "Push tag now? (y/N) " -n 1 -r
echo
if [[ $REPLY =~ ^[Yy]$ ]]; then
    git push origin "$TAG"
    echo "Tag pushed! GitHub Actions will create the release."
else
    echo "Tag created locally. Push it when ready:"
    echo "  git push origin $TAG"
fi

