#!/usr/bin/env bash
set -euo pipefail

# -------------------------
# Config (EDIT THESE)
# -------------------------
KASM_URL="http://localhost"
API_KEY="KgGK10AnXFJt"
API_SECRET="GCbSMFadbTMlXE4CSX7XiNPnOkqIT76W"

# Zone selection (choose one)
ZONE_NAME="default"   # will try to match this name; if not found uses first enabled

# RDP server details
SERVER_DISPLAY_NAME="rdp-server-01"
SERVER_HOSTNAME="10.128.0.21"
RDP_PORT=3389

MAX_SIM_SESSIONS=1
MAX_SIM_USERS=1

# -------------------------
# Helpers
# -------------------------
need_cmd() { command -v "$1" >/dev/null 2>&1 || { echo "Missing required command: $1" >&2; exit 1; }; }
need_cmd curl
need_cmd jq

api_post() {
  local endpoint="$1"
  local payload="$2"

  curl -sk \
    -H "Content-Type: application/json" \
    --data-binary "$payload" \
    "${KASM_URL}${endpoint}"
}

# -------------------------
# 1) Get zones
# -------------------------
echo "Fetching zones from ${KASM_URL} ..."
zones_json="$(api_post "/api/admin/get_zones" "{
  \"api_key\": \"${API_KEY}\",
  \"api_key_secret\": \"${API_SECRET}\"
}")"

# Basic error check
if echo "$zones_json" | jq -e '.zones' >/dev/null 2>&1; then
  :
else
  echo "ERROR: get_zones did not return zones. Full response:" >&2
  echo "$zones_json" | jq . >&2 || echo "$zones_json" >&2
  exit 1
fi

# -------------------------
# 2) Pick zone_id
# -------------------------
zone_id="$(
  echo "$zones_json" | jq -r --arg zn "$ZONE_NAME" '
    # Try match by zone_name first:
    (.zones[] | select((.zone_name // "") == $zn) | .zone_id) // empty
  ' | head -n1
)"

if [[ -z "${zone_id}" ]]; then
  # Fallback: first enabled zone
  zone_id="$(
    echo "$zones_json" | jq -r '
      (.zones[] | select(.enabled == true) | .zone_id) // empty
    ' | head -n1
  )"
fi

if [[ -z "${zone_id}" || "${zone_id}" == "null" ]]; then
  echo "ERROR: Could not determine a zone_id (no matching zone_name and no enabled zones found)." >&2
  echo "Zones response:" >&2
  echo "$zones_json" | jq . >&2
  exit 1
fi

echo "Using zone_id: ${zone_id}"

# -------------------------
# 3) Create RDP server
# -------------------------
echo "Creating RDP server '${SERVER_DISPLAY_NAME}' -> ${SERVER_HOSTNAME}:${RDP_PORT} ..."
create_payload="$(cat <<JSON
{
  "api_key": "${API_KEY}",
  "api_key_secret": "${API_SECRET}",
  "target_server": {
    "server_type": "rdp",
    "zone_id": "${zone_id}",
    "enabled": true,

    "server_display_name": "${SERVER_DISPLAY_NAME}",
    "server_hostname": "${SERVER_HOSTNAME}",

    "connection_type": "rdp",
    "connection_port": ${RDP_PORT},
    "connection_credential_type": "dynamic",
    "connection_info": {},

    "max_simultaneous_sessions": ${MAX_SIM_SESSIONS},
    "max_simultaneous_users": ${MAX_SIM_USERS},
    "kasm_desktop_service": true,
    "pool_id": null
  }
}
JSON
)"

create_resp="$(api_post "/api/admin/create_server" "$create_payload")"

echo "Create response:"
echo "$create_resp" | jq .

# -------------------------
# Done
# -------------------------
echo "Done."
