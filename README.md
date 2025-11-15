# VibeQueue - File-Based Queue System

A production-ready, file-based job queue system written in Go. Perfect for DevOps deployments where you need reliable job processing without external dependencies like Redis or RabbitMQ.

## Features

- **Atomic operations** using file renames and fsync for durability
- **At-least-once delivery** semantics
- **Exponential backoff** retry logic with configurable max retries
- **Scheduled jobs** with automatic promotion
- **Lease-based processing** with visibility timeouts
- **Dead letter queue** for failed jobs
- **Zero external dependencies** - just filesystem
- **Simple CLI tools** for enqueueing, processing, and maintenance
- **Systemd integration** for production deployments
- **Docker support** for containerized environments

## Quick Start

### Build from Source

```bash
# Clone the repository
git clone <repo-url>
cd file-based-queue

# Build all binaries
make build

# Binaries will be in bin/
ls bin/
# vq-enqueue  vq-worker  vq-promote  vq-reap
```

### Install on Linux System

```bash
# Full installation (binaries + systemd + user setup)
sudo make install-all

# Or use the install script
sudo ./scripts/install.sh
```

### Create a Queue

```bash
# Using the script
sudo ./scripts/create-queue.sh my-queue

# Or manually
sudo mkdir -p /var/queues/my-queue/{ready,in_progress,scheduled,dead,done}
sudo chown -R vq:vq /var/queues/my-queue
```

### Create a Handler Script

Create `/usr/local/bin/handle-my-queue`:

```bash
#!/bin/bash
# Read job JSON from stdin
job=$(cat)

# Extract payload (using jq if available)
payload=$(echo "$job" | jq -r '.payload')

# Process the job
# ... your logic here ...

# Exit 0 on success, non-zero on failure
exit 0
```

Make it executable:
```bash
sudo chmod +x /usr/local/bin/handle-my-queue
```

### Enable and Start Services

```bash
# Enable timers (runs worker, promote, and reap automatically)
sudo systemctl enable vq-worker@my-queue.timer
sudo systemctl enable vq-promote@my-queue.timer
sudo systemctl enable vq-reap@my-queue.timer

# Start timers
sudo systemctl start vq-worker@my-queue.timer
sudo systemctl start vq-promote@my-queue.timer
sudo systemctl start vq-reap@my-queue.timer

# Check status
sudo systemctl status vq-worker@my-queue.timer
sudo journalctl -u vq-worker@my-queue -f
```

## Usage

### Enqueue a Job

```bash
# Immediate job
echo '{"task":"email","to":"user@example.com"}' | \
  vq-enqueue -base /var/queues/my-queue -vis 2m -max_retries 5

# Scheduled job (delay 1 minute)
echo '{"task":"report","period":"daily"}' | \
  vq-enqueue -base /var/queues/my-queue -delay 1m

# With custom visibility timeout and backoff
echo '{"task":"process"}' | \
  vq-enqueue \
    -base /var/queues/my-queue \
    -vis 5m \
    -max_retries 10 \
    -backoff 30s
```

### Run a Worker Manually

```bash
# Process up to 200 jobs
vq-worker \
  -base /var/queues/my-queue \
  -cmd '/usr/local/bin/handle-my-queue' \
  -max 200 \
  -batch 100

# Keep successful jobs in done/ directory
vq-worker \
  -base /var/queues/my-queue \
  -cmd '/usr/local/bin/handle-my-queue' \
  -max 200 \
  -keep_done
```

### Maintenance Commands

```bash
# Promote scheduled jobs to ready
vq-promote -base /var/queues/my-queue -max 5000

# Reap expired leases back to ready
vq-reap -base /var/queues/my-queue -max 5000
```

## Architecture

### Directory Structure

```
/var/queues/my-queue/
├── ready/          # Jobs ready to be processed
├── in_progress/    # Jobs currently being processed (leased)
├── scheduled/      # Jobs scheduled for future execution
├── dead/           # Jobs that exceeded max retries (poisoned)
└── done/           # Successfully completed jobs (optional)
```

### Job Lifecycle

1. **Enqueue**: Job written to `ready/` or `scheduled/` directory
2. **Lease**: Worker moves job from `ready/` to `in_progress/` and sets `lease_until`
3. **Process**: Handler command executes with job JSON on stdin
4. **Complete**: On success, job deleted or moved to `done/`
5. **Retry**: On failure, job moved to `scheduled/` with exponential backoff
6. **Poison**: After max retries, job moved to `dead/` directory
7. **Reap**: Expired leases moved back to `ready/` for reprocessing

### Job JSON Format

```json
{
  "id": "a1b2c3d4e5f6...",
  "enqueue_at": 1234567890.123,
  "retry": {
    "count": 0,
    "max": 5,
    "base_s": 10,
    "backoff": "exponential"
  },
  "visibility_timeout_s": 120,
  "lease_until": 1234568010.123,
  "payload": {"task": "email", "to": "user@example.com"}
}
```

## Systemd Integration

### Service Files

The installation includes systemd service files:

- `vq-worker@QUEUE_NAME.service` - Worker service
- `vq-worker@QUEUE_NAME.timer` - Worker timer (runs every 10s)
- `vq-promote@QUEUE_NAME.service` - Promotion service
- `vq-promote@QUEUE_NAME.timer` - Promotion timer (runs every 10s)
- `vq-reap@QUEUE_NAME.service` - Reaping service
- `vq-reap@QUEUE_NAME.timer` - Reaping timer (runs every 60s)

### Customizing Worker Service

Create an override file:

```bash
sudo mkdir -p /etc/systemd/system/vq-worker@my-queue.service.d
sudo cp systemd/vq-worker@.service.d/override.conf.example \
        /etc/systemd/system/vq-worker@my-queue.service.d/override.conf
sudo nano /etc/systemd/system/vq-worker@my-queue.service.d/override.conf
```

Example override:

```ini
[Service]
ExecStart=
ExecStart=/usr/local/bin/vq-worker -base /var/queues/%i -cmd /usr/local/bin/handle-%i -max 500 -batch 200 -keep_done
Environment="QUEUE_LOG_LEVEL=debug"
LimitNOFILE=131072
```

Reload and restart:

```bash
sudo systemctl daemon-reload
sudo systemctl restart vq-worker@my-queue
```

## Docker Deployment

### Using Docker Compose

```bash
# Start all services
docker-compose up -d

# View logs
docker-compose logs -f queue-worker

# Stop services
docker-compose down
```

### Using Docker Directly

```bash
# Build image
docker build -t vibequeue:latest .

# Create volume for queue data
docker volume create queue-data

# Run worker
docker run -d \
  --name vibequeue-worker \
  -v queue-data:/var/queues \
  -v $(pwd)/handlers:/usr/local/bin/handlers:ro \
  vibequeue:latest \
  vq-worker -base /var/queues/default -cmd 'handlers/my-handler' -max 200

# Run promoter
docker run -d \
  --name vibequeue-promote \
  -v queue-data:/var/queues \
  vibequeue:latest \
  sh -c "while true; do vq-promote -base /var/queues/default -max 5000; sleep 10; done"

# Run reaper
docker run -d \
  --name vibequeue-reap \
  -v queue-data:/var/queues \
  vibequeue:latest \
  sh -c "while true; do vq-reap -base /var/queues/default -max 5000; sleep 60; done"
```

## Monitoring

### Check Queue Status

```bash
# Count files in each directory
ls /var/queues/my-queue/ready | wc -l
ls /var/queues/my-queue/in_progress | wc -l
ls /var/queues/my-queue/scheduled | wc -l
ls /var/queues/my-queue/dead | wc -l
```

### View Systemd Logs

```bash
# Worker logs
sudo journalctl -u vq-worker@my-queue -f

# All queue logs
sudo journalctl -u 'vq-*@my-queue' -f

# Last 100 lines
sudo journalctl -u vq-worker@my-queue -n 100
```

### Check Service Status

```bash
# Timer status
sudo systemctl status vq-timers@my-queue.timer

# All queue services
systemctl list-units 'vq-*@my-queue*'
```

## Production Considerations

### Filesystem

- Use a reliable filesystem (ext4, xfs, zfs)
- Ensure sufficient disk space
- Consider using a dedicated mount point for queues
- Monitor disk I/O performance

### Performance

- Multiple workers can run concurrently (filesystem handles locking)
- Adjust `-batch` parameter based on queue size
- Run `vq-promote` and `vq-reap` frequently (every 10-60 seconds)
- Consider using `-keep_done` for audit trails

### Reliability

- Jobs are durable once written (fsync ensures persistence)
- Use visibility timeouts appropriate for your workload
- Monitor `dead/` directory for poisoned jobs
- Set up alerts for disk space and service failures

### Security

- Run workers as dedicated user (`vq` user created by install)
- Set appropriate directory permissions
- Restrict handler script permissions
- Use read-only mounts for handler scripts in containers

## Troubleshooting

### Jobs Stuck in `in_progress/`

Check if leases expired:
```bash
# Manually reap expired leases
vq-reap -base /var/queues/my-queue -max 5000
```

### Jobs Not Processing

1. Check worker is running: `systemctl status vq-worker@my-queue`
2. Check handler script exists and is executable
3. Check logs: `journalctl -u vq-worker@my-queue -f`
4. Verify queue directory permissions

### Scheduled Jobs Not Promoting

1. Check promoter is running: `systemctl status vq-promote@my-queue`
2. Manually promote: `vq-promote -base /var/queues/my-queue`
3. Check system clock is synchronized

### High Disk Usage

1. Clean up `done/` directory if using `-keep_done`
2. Investigate `dead/` directory for poisoned jobs
3. Archive old jobs if needed
4. Monitor disk space: `df -h /var/queues`

## Development

### Building

```bash
# Build for current platform
make build

# Build for Linux (statically linked)
make build-linux

# Run all tests (unit + integration)
make test-all

# Run unit tests only
make test

# Run integration tests only
make test-integration

# Run linter
make lint

# Clean build artifacts
make clean
```

### Testing

The project includes comprehensive testing:

**Unit Tests:**
```bash
make test
```

**Integration Tests:**
```bash
make test-integration
# Or directly:
./scripts/test-queue.sh
```

The integration test script validates:
- Basic enqueue and process
- Scheduled job promotion
- Failed job retries
- Dead letter queue
- Lease expiration and reaping
- Multiple job processing
- Cleanup validation

**All Tests:**
```bash
make test-all
```

### CI/CD

The project uses GitHub Actions for continuous integration:

- **CI Workflow**: Runs on every push and PR
  - Linter checks
  - Unit tests
  - Integration tests
  - Build validation
  - Must pass before merge

- **Release Workflow**: Runs on version tags (`v*.*.*`)
  - Builds binaries for Linux, macOS, Windows
  - Creates checksums
  - Publishes GitHub release

### Pre-commit Hooks

Set up git hooks to run tests automatically:

```bash
./scripts/setup-githooks.sh
```

This installs:
- **pre-commit**: Runs linter and unit tests before commit
- **pre-push**: Runs full test suite before push (blocks if tests fail)

### Release Process

1. **Run all tests**
   ```bash
   make test-all
   ```

2. **Create release**
   ```bash
   ./scripts/release.sh 1.0.0
   ```

3. **Push tag** (GitHub Actions will create release automatically)
   ```bash
   git push origin v1.0.0
   ```

See [CONTRIBUTING.md](CONTRIBUTING.md) for detailed development guidelines.

### Project Structure

```
.
├── cmd/
│   ├── vq-enqueue/    # Enqueue CLI
│   ├── vq-worker/     # Worker CLI
│   ├── vq-promote/    # Promote CLI
│   └── vq-reap/       # Reap CLI
├── pkg/
│   └── vq/            # Core library
│       ├── job.go     # Job types and logic
│       └── fsqueue.go # Filesystem queue implementation
├── systemd/           # Systemd service files
├── scripts/           # Installation scripts
├── Dockerfile         # Docker image
├── docker-compose.yml # Docker Compose setup
└── Makefile           # Build automation
```

## License

[Add your license here]

## Contributing

[Add contribution guidelines here]

