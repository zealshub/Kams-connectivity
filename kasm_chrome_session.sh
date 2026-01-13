#!/usr/bin/env bash
set -euo pipefail

# ---------------------------
# CONFIG (edit these)
# ---------------------------
KASM_URL="https://34.42.27.117"                 # no trailing slash
API_KEY="12BghzsgfuY"
API_SECRET="a00gIYOAIR3qA7dEdUnLeAANODaBKUV4"
IMAGE_SRC="kasmweb/chrome:1.17.0"

# Optional session options
ENABLE_SHARING=true
CLIENT_TIMEZONE="Asia/Karachi"
CLIENT_LANGUAGE="en"

# Polling
MAX_TRIES=60          # 60 * 2s = 120s
SLEEP_SECONDS=2

# ---------------------------
# REQUIREMENTS
# ---------------------------
command -v curl >/dev/null 2>&1 || { echo "curl is required"; exit 1; }
command -v jq   >/dev/null 2>&1 || { echo "jq is required"; exit 1; }

post_json () {
  local endpoint="$1"
  local data="$2"
  curl -sk -X POST "${KASM_URL}${endpoint}" \
    -H "Accept: application/json" \
    -H "Content-Type: application/json" \
    -d "$data"
}

auth_json () {
  jq -cn --arg k "$API_KEY" --arg s "$API_SECRET" '{api_key:$k, api_key_secret:$s}'
}

echo "==> 1) Get Images"
images_resp="$(post_json "/api/public/get_images" "$(auth_json)")"

# If your server returns something else, this will still show you what came back:
if ! echo "$images_resp" | jq -e . >/dev/null 2>&1; then
  echo "❌ Invalid JSON response from get_images"
  echo "$images_resp"
  exit 1
fi

# Kasm returns images in .images[] (common). We search by image_src.
image_id="$(echo "$images_resp" | jq -r --arg src "$IMAGE_SRC" '
  (.images // [])[] | select(.image_src == $src) | .image_id
' | head -n1)"

if [[ -z "${image_id:-}" || "$image_id" == "null" ]]; then
  echo "❌ Image not found in Kasm: $IMAGE_SRC"
  echo "Tip: Add this image in Kasm UI first (Workspaces/Images), then rerun."
  exit 1
fi

echo "✅ Found image_id: $image_id"

echo "==> 2) Request Kasm session"
req_payload="$(jq -cn \
  --arg k "$API_KEY" \
  --arg s "$API_SECRET" \
  --arg img "$image_id" \
  --arg tz "$CLIENT_TIMEZONE" \
  --arg lang "$CLIENT_LANGUAGE" \
  --argjson share "$ENABLE_SHARING" \
  '{
    api_key:$k,
    api_key_secret:$s,
    image_id:$img,
    enable_sharing:$share,
    client_timezone:$tz,
    client_language:$lang
  }'
)"

req_resp="$(post_json "/api/public/request_kasm" "$req_payload")"

if ! echo "$req_resp" | jq -e . >/dev/null 2>&1; then
  echo "❌ Invalid JSON response from request_kasm"
  echo "$req_resp"
  exit 1
fi

kasm_id="$(echo "$req_resp" | jq -r '.kasm_id // empty')"
if [[ -z "${kasm_id:-}" ]]; then
  echo "❌ request_kasm failed:"
  echo "$req_resp" | jq .
  exit 1
fi

echo "✅ kasm_id: $kasm_id"
echo "==> 3) Wait for RUNNING (poll get_kasm_status)"

status_payload="$(jq -cn \
  --arg k "$API_KEY" \
  --arg s "$API_SECRET" \
  --arg id "$kasm_id" \
  '{api_key:$k, api_key_secret:$s, kasm_id:$id}'
)"

connect_path=""
for ((i=1; i<=MAX_TRIES; i++)); do
  status_resp="$(post_json "/api/public/get_kasm_status" "$status_payload")"
  operational="$(echo "$status_resp" | jq -r '.kasm.operational_status // .operational_status // empty')"
  connect_path="$(echo "$status_resp" | jq -r '.kasm_url // empty')"

  echo "  [$i/$MAX_TRIES] status=${operational:-unknown}"

  if [[ "${operational:-}" == "running" || "${operational:-}" == "Running" ]]; then
    break
  fi

  sleep "$SLEEP_SECONDS"
done

# Final check
final_resp="$(post_json "/api/public/get_kasm_status" "$status_payload")"
final_status="$(echo "$final_resp" | jq -r '.kasm.operational_status // .operational_status // empty')"
final_path="$(echo "$final_resp" | jq -r '.kasm_url // empty')"

if [[ "${final_status:-}" != "running" && "${final_status:-}" != "Running" ]]; then
  echo "❌ Session did not reach RUNNING. Last response:"
  echo "$final_resp" | jq .
  exit 1
fi

if [[ -z "${final_path:-}" ]]; then
  echo "✅ Session is RUNNING, but kasm_url was not returned."
  echo "$final_resp" | jq .
  exit 0
fi

echo "✅ Session is RUNNING"
echo "🔗 Connect URL:"
echo "${KASM_URL}${final_path}"
