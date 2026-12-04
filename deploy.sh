#!/usr/bin/env bash
set -Eeuo pipefail

cd /home/travis/homelab/Homelab.Api

IMAGE="ghcr.io/travisboyd-dev/homelab-api:latest"
HEALTH_URL="http://127.0.0.1:8080/health"

# Verify our Compose configuration is valid.
docker compose config --quiet

# Identify the image currently running.
CONTAINER=$(docker compose ps -q api)

if [[ -z "$CONTAINER" ]]; then
  echo "No existing API container found. Aborting."
  exit 1
fi

OLD_IMAGE=$(docker inspect --format '{{.Image}}' "$CONTAINER")

# Preserve the previous working image.
docker tag "$OLD_IMAGE" homelab-api:known-good

# Download the latest published image.
echo "Checking GitHub Container Registry..."
docker compose pull api

NEW_IMAGE=$(docker image inspect --format '{{.Id}}' "$IMAGE")

# Skip deployment when nothing has changed.
if [[ "$OLD_IMAGE" == "$NEW_IMAGE" ]]; then
  echo "Already running the latest image."
  exit 0
fi

echo "New image found. Deploying..."

# Recreate the container using the downloaded image.
if docker compose up -d --no-build --pull never api; then

  # Give ASP.NET Core time to become ready.
  for attempt in {1..30}; do
    if curl --fail --silent --max-time 3 "$HEALTH_URL" > /dev/null; then
      echo "Deployment successful. API is healthy."
      exit 0
    fi

    echo "Waiting for API... attempt $attempt/30"
    sleep 2
  done
fi

# Restore the previous image if deployment failed.
echo "Deployment failed. Attempting rollback..."

docker tag "$OLD_IMAGE" "$IMAGE"
docker compose up -d --force-recreate --no-build --pull never api

echo "Previous image restored. Checking API..."
if curl --retry 10 --retry-delay 2 --retry-connrefused \
  --fail --silent "$HEALTH_URL" > /dev/null; then
  echo "Rollback health check passed."
else
  echo "WARNING: Rollback health check failed."
fi

exit 1
