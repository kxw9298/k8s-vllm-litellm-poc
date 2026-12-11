#!/bin/sh
# Init container for vLLM: block until gs://$BUCKET/$PREFIX/_SUCCESS exists.
# Lets the GPU node provision and pull the vLLM image in parallel with the model download.
# Uses the GKE metadata server (Workload Identity) + the GCS JSON API; needs only curl.
set -eu

OBJECT=$(printf '%s/_SUCCESS' "$PREFIX" | sed 's#/#%2F#g')
URL="https://storage.googleapis.com/storage/v1/b/${BUCKET}/o/${OBJECT}"
TOKEN_URL="http://metadata.google.internal/computeMetadata/v1/instance/service-accounts/default/token"
MAX_TRIES=${MAX_TRIES:-360}   # 360 x 10 s = 60 min

i=0
while [ "$i" -lt "$MAX_TRIES" ]; do
  TOKEN=$(curl -sf -H 'Metadata-Flavor: Google' "$TOKEN_URL" \
          | sed -E 's/.*"access_token":"([^"]+)".*/\1/') || TOKEN=""
  if [ -n "$TOKEN" ]; then
    CODE=$(curl -s -o /dev/null -w '%{http_code}' -H "Authorization: Bearer ${TOKEN}" "$URL" || echo 000)
    if [ "$CODE" = "200" ]; then
      echo "$(date +%T) weights ready at gs://${BUCKET}/${PREFIX}"
      exit 0
    fi
    echo "$(date +%T) waiting for gs://${BUCKET}/${PREFIX}/_SUCCESS (HTTP ${CODE})"
  else
    echo "$(date +%T) waiting for the Workload Identity metadata server"
  fi
  i=$((i + 1))
  sleep 10
done

echo "timed out waiting for model weights" >&2
exit 1
