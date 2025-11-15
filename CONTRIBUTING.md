# Contributing to VibeQueue

Thank you for your interest in contributing to VibeQueue!

## Development Setup

1. **Clone the repository**
   ```bash
   git clone <repo-url>
   cd file-based-queue
   ```

2. **Set up git hooks** (recommended)
   ```bash
   ./scripts/setup-githooks.sh
   ```
   This installs pre-commit and pre-push hooks that run tests automatically.

3. **Build the project**
   ```bash
   make build
   ```

4. **Run tests**
   ```bash
   make test-all        # Run all tests
   make test            # Unit tests only
   make test-integration # Integration tests only
   ```

## Development Workflow

### Before Committing

1. **Format your code**
   ```bash
   go fmt ./...
   ```

2. **Run linter**
   ```bash
   make lint
   ```

3. **Run tests**
   ```bash
   make test-all
   ```

The pre-commit hook will automatically run these checks, but it's good practice to run them manually first.

### Before Pushing

The pre-push hook will automatically:
- Run full lint check
- Run all unit tests
- Build binaries
- Run integration tests

If any check fails, the push will be blocked. Fix the issues and try again.

### Making Changes

1. Create a feature branch from `main`
   ```bash
   git checkout -b feature/your-feature-name
   ```

2. Make your changes

3. Ensure tests pass
   ```bash
   make test-all
   ```

4. Commit your changes
   ```bash
   git add .
   git commit -m "Description of your changes"
   ```
   The pre-commit hook will run automatically.

5. Push your branch
   ```bash
   git push origin feature/your-feature-name
   ```
   The pre-push hook will run automatically.

6. Create a pull request

## Testing

### Unit Tests

Unit tests are in `*_test.go` files alongside the code they test.

```bash
go test ./...
```

### Integration Tests

Integration tests validate the entire queue system end-to-end:

```bash
./scripts/test-queue.sh
```

The integration test script:
- Creates a test queue
- Tests enqueueing jobs
- Tests worker processing
- Tests scheduled jobs
- Tests retries and dead letters
- Tests lease expiration
- Validates cleanup

### Running Tests Locally

```bash
# All tests
make test-all

# Just unit tests
make test

# Just integration tests
make test-integration
```

## Code Style

- Follow Go standard formatting (`go fmt`)
- Run `go vet` before committing
- Write tests for new functionality
- Keep functions focused and small
- Add comments for exported functions

## Release Process

### Creating a Release

1. **Ensure all tests pass**
   ```bash
   make test-all
   ```

2. **Create release tag**
   ```bash
   ./scripts/release.sh 1.0.0
   ```

3. **Push the tag**
   ```bash
   git push origin v1.0.0
   ```

4. **GitHub Actions will automatically:**
   - Build binaries for Linux, macOS, and Windows
   - Create checksums
   - Create a GitHub release with artifacts

### Version Numbering

We follow [Semantic Versioning](https://semver.org/):
- `MAJOR.MINOR.PATCH` (e.g., `1.0.0`)
- Pre-release versions: `1.0.0-beta`, `1.0.0-rc1`

## CI/CD

### GitHub Actions Workflows

- **CI** (`.github/workflows/ci.yml`):
  - Runs on every push and PR
  - Runs linter, tests, and builds
  - Must pass before merge

- **Release** (`.github/workflows/release.yml`):
  - Runs when a tag matching `v*.*.*` is pushed
  - Builds binaries for all platforms
  - Creates GitHub release with artifacts

### Local CI Validation

Before pushing, ensure CI will pass:

```bash
# Run the same checks CI runs
make lint
make test-all
make build-linux
```

## Questions?

- Open an issue for bugs or feature requests
- Check existing issues before creating new ones
- Be respectful and constructive in discussions

Thank you for contributing!

