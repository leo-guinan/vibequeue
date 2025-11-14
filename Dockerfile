FROM golang:1.22-alpine AS builder

WORKDIR /build

# Copy go mod files
COPY go.mod go.sum* ./
RUN go mod download

# Copy source code
COPY . .

# Build binaries
RUN CGO_ENABLED=0 GOOS=linux go build -ldflags="-s -w" -o /build/bin/vq-enqueue ./cmd/vq-enqueue
RUN CGO_ENABLED=0 GOOS=linux go build -ldflags="-s -w" -o /build/bin/vq-worker ./cmd/vq-worker
RUN CGO_ENABLED=0 GOOS=linux go build -ldflags="-s -w" -o /build/bin/vq-promote ./cmd/vq-promote
RUN CGO_ENABLED=0 GOOS=linux go build -ldflags="-s -w" -o /build/bin/vq-reap ./cmd/vq-reap

# Final stage
FROM alpine:latest

RUN apk --no-cache add ca-certificates tzdata

WORKDIR /app

# Copy binaries
COPY --from=builder /build/bin/* /usr/local/bin/

# Create queue directories
RUN mkdir -p /var/queues

# Default queue name (can be overridden)
ENV QUEUE_NAME=default
ENV QUEUE_BASE=/var/queues

# Create entrypoint script
RUN echo '#!/bin/sh' > /entrypoint.sh && \
    echo 'set -e' >> /entrypoint.sh && \
    echo 'QUEUE_DIR="$QUEUE_BASE/$QUEUE_NAME"' >> /entrypoint.sh && \
    echo 'mkdir -p "$QUEUE_DIR"/{ready,in_progress,scheduled,dead,done}' >> /entrypoint.sh && \
    echo 'exec "$@"' >> /entrypoint.sh && \
    chmod +x /entrypoint.sh

ENTRYPOINT ["/entrypoint.sh"]

# Default command (can be overridden)
CMD ["vq-worker", "-base", "/var/queues/default", "-cmd", "cat", "-max", "200"]

