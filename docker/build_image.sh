#!/bin/bash
# Build the unified 'android-builder' Docker image (LineageOS 17.1 - 20.0)
set -e

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
IMAGE_NAME="android-builder"
USER_ID=$(id -u)
GROUP_ID=$(id -g)

echo ">> Building Docker image '${IMAGE_NAME}:latest' (UID=${USER_ID}, GID=${GROUP_ID})..."
sudo docker build \
    --build-arg USER_ID="${USER_ID}" \
    --build-arg GROUP_ID="${GROUP_ID}" \
    -t "${IMAGE_NAME}:latest" \
    "${SCRIPT_DIR}"

echo ""
echo ">> Image '${IMAGE_NAME}:latest' is ready."
echo ">> Tip: reclaim old Docker build cache with: sudo docker builder prune -f"
