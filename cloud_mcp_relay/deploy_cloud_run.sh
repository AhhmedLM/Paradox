#!/usr/bin/env bash
set -euo pipefail

SERVICE_NAME="${SERVICE_NAME:-paradox-mcp-relay}"
REGION="${REGION:-us-central1}"
SECRET_FILE=".signing_secret"

if [[ -z "${SIGNING_SECRET:-}" ]]; then
  if [[ -f "${SECRET_FILE}" ]]; then
    SIGNING_SECRET="$(cat "${SECRET_FILE}")"
  else
    SIGNING_SECRET="$(openssl rand -hex 32)"
    echo "${SIGNING_SECRET}" > "${SECRET_FILE}"
    chmod 600 "${SECRET_FILE}"
    echo "Generated persistent SIGNING_SECRET in ${SECRET_FILE}"
  fi
fi

ENV_VARS="SIGNING_SECRET=${SIGNING_SECRET}"
if [[ -n "${GCS_BUCKET:-}" ]]; then
  ENV_VARS="${ENV_VARS},GCS_BUCKET=${GCS_BUCKET}"
fi
if [[ -n "${OWNER_PIN:-}" ]]; then
  ENV_VARS="${ENV_VARS},OWNER_PIN=${OWNER_PIN}"
fi

echo "Deploying ${SERVICE_NAME} to Google Cloud Run (${REGION})..."
gcloud run deploy "${SERVICE_NAME}" \
  --source . \
  --region "${REGION}" \
  --platform managed \
  --allow-unauthenticated \
  --min-instances 0 \
  --max-instances 1 \
  --memory 512Mi \
  --cpu 1 \
  --timeout 3600 \
  --session-affinity \
  --set-env-vars "${ENV_VARS}"

SERVICE_URL="$(gcloud run services describe "${SERVICE_NAME}" --region "${REGION}" --format 'value(status.url)')"
echo ""
echo "=========================================="
echo "Paradox Cloud MCP Relay is live!"
echo "Paradox App URL : ${SERVICE_URL}"
echo "Gemini MCP URL  : ${SERVICE_URL}/mcp"
echo "=========================================="
