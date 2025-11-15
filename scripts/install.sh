#!/bin/bash
set -e

# Installation script for VibeQueue
# Usage: sudo ./scripts/install.sh [--prefix=/usr/local] [--user=vq] [--group=vq]

INSTALL_PREFIX="${INSTALL_PREFIX:-/usr/local}"
QUEUE_USER="${QUEUE_USER:-vq}"
QUEUE_GROUP="${QUEUE_GROUP:-vq}"
QUEUE_BASE="${QUEUE_BASE:-/var/queues}"

# Parse arguments
for arg in "$@"; do
    case $arg in
        --prefix=*)
            INSTALL_PREFIX="${arg#*=}"
            shift
            ;;
        --user=*)
            QUEUE_USER="${arg#*=}"
            shift
            ;;
        --group=*)
            QUEUE_GROUP="${arg#*=}"
            shift
            ;;
        *)
            echo "Unknown option: $arg"
            echo "Usage: $0 [--prefix=/usr/local] [--user=vq] [--group=vq]"
            exit 1
            ;;
    esac
done

echo "Installing VibeQueue..."
echo "  Prefix: $INSTALL_PREFIX"
echo "  User: $QUEUE_USER"
echo "  Group: $QUEUE_GROUP"
echo "  Queue Base: $QUEUE_BASE"

# Check for Go
if ! command -v go &> /dev/null; then
    echo "Error: Go is not installed. Please install Go 1.22 or later."
    exit 1
fi

# Build binaries
echo "Building binaries..."
make build

# Install binaries
echo "Installing binaries to $INSTALL_PREFIX/bin..."
sudo install -m 755 bin/vq-enqueue "$INSTALL_PREFIX/bin/"
sudo install -m 755 bin/vq-worker "$INSTALL_PREFIX/bin/"
sudo install -m 755 bin/vq-promote "$INSTALL_PREFIX/bin/"
sudo install -m 755 bin/vq-reap "$INSTALL_PREFIX/bin/"

# Create user/group
echo "Creating user and group..."
sudo groupadd -r "$QUEUE_GROUP" 2>/dev/null || true
sudo useradd -r -g "$QUEUE_GROUP" -d "$QUEUE_BASE" -s /bin/false "$QUEUE_USER" 2>/dev/null || true

# Create queue base directory
echo "Creating queue base directory..."
sudo mkdir -p "$QUEUE_BASE"
sudo chown -R "$QUEUE_USER:$QUEUE_GROUP" "$QUEUE_BASE"
sudo chmod 755 "$QUEUE_BASE"

# Install systemd services
echo "Installing systemd services..."
sudo mkdir -p /etc/systemd/system/vq-worker@.service.d
sudo install -m 644 systemd/vq-worker@.service /etc/systemd/system/
sudo install -m 644 systemd/vq-worker@.timer /etc/systemd/system/
sudo install -m 644 systemd/vq-promote@.service /etc/systemd/system/
sudo install -m 644 systemd/vq-promote@.timer /etc/systemd/system/
sudo install -m 644 systemd/vq-reap@.service /etc/systemd/system/
sudo install -m 644 systemd/vq-reap@.timer /etc/systemd/system/
sudo install -m 644 systemd/vq-worker@.service.d/override.conf.example /etc/systemd/system/vq-worker@.service.d/override.conf.example
sudo systemctl daemon-reload

# Run post-installation tests
echo ""
echo "Running post-installation tests..."
if [ -f scripts/test-queue.sh ]; then
    chmod +x scripts/test-queue.sh
    if BIN_DIR="$INSTALL_PREFIX/bin" scripts/test-queue.sh; then
        echo "Post-installation tests passed!"
    else
        echo "Warning: Post-installation tests failed. Installation completed but please verify manually."
    fi
else
    echo "Warning: test-queue.sh not found, skipping tests"
fi

echo ""
echo "Installation complete!"
echo ""
echo "Next steps:"
echo "  1. Create a queue: sudo mkdir -p $QUEUE_BASE/my-queue/{ready,in_progress,scheduled,dead,done}"
echo "     sudo chown -R $QUEUE_USER:$QUEUE_GROUP $QUEUE_BASE/my-queue"
echo ""
echo "  2. Create a handler script at $INSTALL_PREFIX/bin/handle-my-queue"
echo "     (reads job JSON from stdin, exits 0 on success, non-zero on failure)"
echo ""
echo "  3. Enable and start timers:"
echo "     sudo systemctl enable vq-worker@my-queue.timer"
echo "     sudo systemctl enable vq-promote@my-queue.timer"
echo "     sudo systemctl enable vq-reap@my-queue.timer"
echo "     sudo systemctl start vq-worker@my-queue.timer"
echo "     sudo systemctl start vq-promote@my-queue.timer"
echo "     sudo systemctl start vq-reap@my-queue.timer"
echo ""
echo "  4. Check status:"
echo "     sudo systemctl status vq-worker@my-queue.timer"
echo "     sudo journalctl -u vq-worker@my-queue -f"

