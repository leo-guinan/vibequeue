#!/bin/bash
set -e

# Script to create a new queue
# Usage: sudo ./scripts/create-queue.sh QUEUE_NAME [--user=vq] [--group=vq]

if [ -z "$1" ]; then
    echo "Usage: $0 QUEUE_NAME [--user=USER] [--group=GROUP]"
    echo "Example: $0 my-queue"
    exit 1
fi

QUEUE_NAME="$1"
QUEUE_USER="${QUEUE_USER:-vq}"
QUEUE_GROUP="${QUEUE_GROUP:-vq}"
QUEUE_BASE="${QUEUE_BASE:-/var/queues}"

# Parse arguments
for arg in "$@"; do
    case $arg in
        --user=*)
            QUEUE_USER="${arg#*=}"
            shift
            ;;
        --group=*)
            QUEUE_GROUP="${arg#*=}"
            shift
            ;;
    esac
done

QUEUE_DIR="$QUEUE_BASE/$QUEUE_NAME"

if [ -d "$QUEUE_DIR" ]; then
    echo "Error: Queue directory already exists: $QUEUE_DIR"
    exit 1
fi

echo "Creating queue: $QUEUE_NAME"
echo "  Directory: $QUEUE_DIR"
echo "  Owner: $QUEUE_USER:$QUEUE_GROUP"

sudo mkdir -p "$QUEUE_DIR"/{ready,in_progress,scheduled,dead,done}
sudo chown -R "$QUEUE_USER:$QUEUE_GROUP" "$QUEUE_DIR"
sudo chmod 755 "$QUEUE_DIR"
sudo chmod 755 "$QUEUE_DIR"/{ready,in_progress,scheduled,dead,done}

echo ""
echo "Queue created successfully!"
echo ""
echo "Next steps:"
echo "  1. Create handler script: /usr/local/bin/handle-$QUEUE_NAME"
echo "  2. Enable timers:"
echo "     sudo systemctl enable vq-worker@$QUEUE_NAME.timer"
echo "     sudo systemctl enable vq-promote@$QUEUE_NAME.timer"
echo "     sudo systemctl enable vq-reap@$QUEUE_NAME.timer"
echo "  3. Start timers:"
echo "     sudo systemctl start vq-worker@$QUEUE_NAME.timer"
echo "     sudo systemctl start vq-promote@$QUEUE_NAME.timer"
echo "     sudo systemctl start vq-reap@$QUEUE_NAME.timer"

