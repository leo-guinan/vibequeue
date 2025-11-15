.PHONY: build install clean test test-integration test-all lint docker-build

# Build configuration
BINARY_DIR := bin
INSTALL_PREFIX := /usr/local
QUEUE_USER := vq
QUEUE_GROUP := vq
QUEUE_BASE := /var/queues

# Build all binaries
build:
	@mkdir -p $(BINARY_DIR)
	@echo "Building vq-enqueue..."
	@go build -o $(BINARY_DIR)/vq-enqueue ./cmd/vq-enqueue
	@echo "Building vq-worker..."
	@go build -o $(BINARY_DIR)/vq-worker ./cmd/vq-worker
	@echo "Building vq-promote..."
	@go build -o $(BINARY_DIR)/vq-promote ./cmd/vq-promote
	@echo "Building vq-reap..."
	@go build -o $(BINARY_DIR)/vq-reap ./cmd/vq-reap
	@echo "Build complete. Binaries in $(BINARY_DIR)/"

# Install binaries to system
install: build
	@echo "Installing binaries to $(INSTALL_PREFIX)/bin..."
	@sudo install -m 755 $(BINARY_DIR)/vq-enqueue $(INSTALL_PREFIX)/bin/
	@sudo install -m 755 $(BINARY_DIR)/vq-worker $(INSTALL_PREFIX)/bin/
	@sudo install -m 755 $(BINARY_DIR)/vq-promote $(INSTALL_PREFIX)/bin/
	@sudo install -m 755 $(BINARY_DIR)/vq-reap $(INSTALL_PREFIX)/bin/
	@echo "Binaries installed."

# Install systemd services (requires root)
install-systemd: install
	@echo "Installing systemd service files..."
	@sudo mkdir -p /etc/systemd/system/vq-worker@.service.d
	@sudo install -m 644 systemd/vq-worker@.service /etc/systemd/system/
	@sudo install -m 644 systemd/vq-worker@.timer /etc/systemd/system/
	@sudo install -m 644 systemd/vq-promote@.service /etc/systemd/system/
	@sudo install -m 644 systemd/vq-promote@.timer /etc/systemd/system/
	@sudo install -m 644 systemd/vq-reap@.service /etc/systemd/system/
	@sudo install -m 644 systemd/vq-reap@.timer /etc/systemd/system/
	@sudo install -m 644 systemd/vq-worker@.service.d/override.conf.example /etc/systemd/system/vq-worker@.service.d/override.conf.example
	@sudo systemctl daemon-reload
	@echo "Systemd services installed. Use 'systemctl enable vq-worker@QUEUE_NAME.timer' to enable."

# Create queue directory structure
setup-queue:
	@echo "Creating queue directory structure at $(QUEUE_BASE)/$(QUEUE_NAME)..."
	@if [ -z "$(QUEUE_NAME)" ]; then \
		echo "Error: QUEUE_NAME not set. Usage: make setup-queue QUEUE_NAME=my-queue"; \
		exit 1; \
	fi
	@sudo mkdir -p $(QUEUE_BASE)/$(QUEUE_NAME)/{ready,in_progress,scheduled,dead,done}
	@sudo chmod 755 $(QUEUE_BASE)/$(QUEUE_NAME)
	@sudo chmod 755 $(QUEUE_BASE)/$(QUEUE_NAME)/{ready,in_progress,scheduled,dead,done}
	@echo "Queue directory created: $(QUEUE_BASE)/$(QUEUE_NAME)"

# Create dedicated user/group for queues
setup-user:
	@echo "Creating queue user and group..."
	@sudo groupadd -r $(QUEUE_GROUP) 2>/dev/null || true
	@sudo useradd -r -g $(QUEUE_GROUP) -d $(QUEUE_BASE) -s /bin/false $(QUEUE_USER) 2>/dev/null || true
	@sudo mkdir -p $(QUEUE_BASE)
	@sudo chown -R $(QUEUE_USER):$(QUEUE_GROUP) $(QUEUE_BASE)
	@sudo chmod 755 $(QUEUE_BASE)
	@echo "User $(QUEUE_USER) created."

# Full installation (binaries + systemd + user)
install-all: install-systemd setup-user
	@echo "Installation complete!"
	@echo ""
	@echo "Running post-installation tests..."
	@chmod +x scripts/test-queue.sh
	@BIN_DIR=$(INSTALL_PREFIX)/bin scripts/test-queue.sh || (echo "Tests failed but installation completed. Check your setup."; exit 1)
	@echo ""
	@echo "Next steps:"
	@echo "  1. Create a queue: make setup-queue QUEUE_NAME=my-queue"
	@echo "  2. Create a handler script at /usr/local/bin/handle-my-queue"
	@echo "  3. Enable timers:"
	@echo "     sudo systemctl enable vq-worker@my-queue.timer"
	@echo "     sudo systemctl enable vq-promote@my-queue.timer"
	@echo "     sudo systemctl enable vq-reap@my-queue.timer"
	@echo "  4. Start timers:"
	@echo "     sudo systemctl start vq-worker@my-queue.timer"
	@echo "     sudo systemctl start vq-promote@my-queue.timer"
	@echo "     sudo systemctl start vq-reap@my-queue.timer"

# Run unit tests
test:
	@echo "Running unit tests..."
	@go test -v ./...

# Run integration tests (requires built binaries)
test-integration: build
	@echo "Running integration tests..."
	@chmod +x scripts/test-queue.sh
	@scripts/test-queue.sh

# Run all tests
test-all: test test-integration

# Lint and format check
lint:
	@echo "Running linter..."
	@go vet ./...
	@go fmt ./...
	@if [ -n "$$(gofmt -s -l .)" ]; then \
		echo "Code is not formatted. Run 'go fmt ./...'"; \
		exit 1; \
	fi

# Clean build artifacts
clean:
	@rm -rf $(BINARY_DIR)
	@go clean

# Build Docker image
docker-build:
	@docker build -t vibequeue:latest .

# Build statically linked binaries for Linux
build-linux:
	@mkdir -p $(BINARY_DIR)/linux
	@GOOS=linux GOARCH=amd64 go build -ldflags="-s -w" -o $(BINARY_DIR)/linux/vq-enqueue ./cmd/vq-enqueue
	@GOOS=linux GOARCH=amd64 go build -ldflags="-s -w" -o $(BINARY_DIR)/linux/vq-worker ./cmd/vq-worker
	@GOOS=linux GOARCH=amd64 go build -ldflags="-s -w" -o $(BINARY_DIR)/linux/vq-promote ./cmd/vq-promote
	@GOOS=linux GOARCH=amd64 go build -ldflags="-s -w" -o $(BINARY_DIR)/linux/vq-reap ./cmd/vq-reap
	@echo "Linux binaries built in $(BINARY_DIR)/linux/"

