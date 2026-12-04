#!/usr/bin/env bash
set -Eeuo pipefail

cd /home/travis/homelab/Homelab.Api

IMAGE="ghcr.io/travisboyd-dev/homelab-api:latest"
HEALTH_URL="http://127.0.0.1:8080/health"
STATE_DIR="/var/lib/homelab-api-deploy"

# Store deployment state in a protected directory.
install -d -m 0700 "$STATE_DIR"

# Prevent two deployments from running simultaneously.
exec 9>"$STATE_DIR/deploy.lock"
flock -n 9 || {
  echo "Another deployment is already running."
  exit 1
}

# Confirm our deployment configuration is valid.
docker compose config --quiet

# Identify the image currently running.
CONTAINER=$(docker compose ps -q api)

if [[ -z "$CONTAINER" ]]; then
  echo "No existing API container found. Aborting."
  exit 1
fi

OLD_IMAGE=$(docker inspect --format '{{.Image}}' "$CONTAINER")

# Download the latest published image.
echo "Checking GitHub Container Registry..."
docker compose pull api

NEW_IMAGE=$(docker image inspect --format '{{.Id}}' "$IMAGE")

# If unchanged, verify health without restarting.
if [[ "$OLD_IMAGE" == "$NEW_IMAGE" ]]; then
  if curl --fail --silent --max-time 3 "$HEALTH_URL" > /dev/null; then
    echo "Already running the latest healthy image."
    exit 0
  fi

  echo "Current API is unhealthy. Manual investigation required."
  exit 1
fi

# Avoid repeatedly deploying an image that already failed.
if [[ -f "$STATE_DIR/failed-image-id" ]] &&
   [[ "$(cat "$STATE_DIR/failed-image-id")" == "$NEW_IMAGE" ]]; then
  echo "Skipping previously failed image: $NEW_IMAGE"
  docker tag "$OLD_IMAGE" "$IMAGE"
  exit 1
fi

# Preserve the exact image currently running.
docker tag "$OLD_IMAGE" homelab-api:known-good

echo "New image found. Deploying..."

DEPLOY_STARTED=false

if docker compose up -d --no-build --pull never api; then
  DEPLOY_STARTED=true
fi

# Verify the new application is responding.
if [[ "$DEPLOY_STARTED" == true ]]; then
  for attempt in {1..30}; do
    if curl --fail --silent --max-time 3 "$HEALTH_URL" > /dev/null; then
      echo "Deployment successful. API is healthy."
      rm -f "$STATE_DIR/failed-image-id"
      exit 0
    fi

    echo "Waiting for API... attempt $attempt/30"
    sleep 2
  done
fi

echo "New deployment failed. Recording failed image."
printf '%s\n' "$NEW_IMAGE" > "$STATE_DIR/failed-image-id"

# Restore the previous image reference.
echo "Rolling back to the previous image..."
docker tag "$OLD_IMAGE" "$IMAGE"

docker compose up -d \
  --force-recreate \
  --no-build \
  --pull never api

# Verify the restored application.
for attempt in {1..30}; do
  if curl --fail --silent --max-time 3 "$HEALTH_URL" > /dev/null; then
    echo "Rollback successful. Previous API is healthy."
    exit 1
  fi

  sleep 2
done

echo "CRITICAL: Rollback health check failed."
exit 1
