#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
ENV_FILE="${ROOT_DIR}/.env"
ENV_EXAMPLE="${ROOT_DIR}/.env.example"
FRPS_TMPL="${ROOT_DIR}/frps/frps.toml.tmpl"
FRPS_OUT="${ROOT_DIR}/frps/frps.toml"
FRPC_EXAMPLE="${ROOT_DIR}/client/frpc.toml.example"
FRPC_OUT="${ROOT_DIR}/client/frpc.toml"
CERT_PEM="${ROOT_DIR}/certs/origin.pem"
CERT_KEY="${ROOT_DIR}/certs/origin.key"

gen_secret() {
  local bytes="${1:-24}"
  if command -v openssl >/dev/null 2>&1; then
    openssl rand -hex "${bytes}"
  else
    python3 -c "import secrets; print(secrets.token_hex(${bytes}))"
  fi
}

echo "[init] Project root: ${ROOT_DIR}"

if [[ ! -f "${ENV_FILE}" ]]; then
  cp "${ENV_EXAMPLE}" "${ENV_FILE}"
  chmod 600 "${ENV_FILE}"
  AUTH_TOKEN="$(gen_secret 32)"
  APP_TOKEN="$(gen_secret 32)"
  DASH_PASS="$(gen_secret 16)"

  python3 - "${ENV_FILE}" "${AUTH_TOKEN}" "${APP_TOKEN}" "${DASH_PASS}" <<'PY'
import sys
from pathlib import Path

env_path, auth_token, app_token, dash_pass = Path(sys.argv[1]), sys.argv[2], sys.argv[3], sys.argv[4]
text = env_path.read_text(encoding="utf-8")
text = text.replace("CHANGE_ME_STRONG_RANDOM_TOKEN", auth_token)
text = text.replace("CHANGE_ME_APP_ACCESS_TOKEN", app_token)
text = text.replace("CHANGE_ME_DASHBOARD_PASSWORD", dash_pass)
env_path.write_text(text, encoding="utf-8")
PY

  echo "[init] Created .env with auto-generated FRP_AUTH_TOKEN, APP_ACCESS_TOKEN, and FRP_DASHBOARD_PASSWORD."
else
  echo "[init] Existing .env found — keeping current values."
fi

# shellcheck disable=SC1090
set -a
source "${ENV_FILE}"
set +a

: "${BASE_DOMAIN:=btczoa.app}"
: "${TUNNEL_SERVER_HOST:=t.btczoa.app}"
: "${FRP_BIND_PORT:=443}"
: "${CADDY_HTTPS_PORT:=8765}"
: "${FRP_VHOST_HTTP_PORT:=8080}"
: "${FRP_DASHBOARD_PORT:=7500}"
: "${FRP_TLS_FORCE:=true}"
: "${FRP_DASHBOARD_USER:=admin}"

if [[ -z "${FRP_AUTH_TOKEN:-}" || "${FRP_AUTH_TOKEN}" == CHANGE_ME* ]]; then
  echo "[ERROR] FRP_AUTH_TOKEN is missing or still a placeholder in .env" >&2
  exit 1
fi
if [[ -z "${APP_ACCESS_TOKEN:-}" || "${APP_ACCESS_TOKEN}" == CHANGE_ME* ]]; then
  echo "[ERROR] APP_ACCESS_TOKEN is missing or still a placeholder in .env" >&2
  exit 1
fi
if [[ -z "${FRP_DASHBOARD_PASSWORD:-}" || "${FRP_DASHBOARD_PASSWORD}" == CHANGE_ME* ]]; then
  echo "[ERROR] FRP_DASHBOARD_PASSWORD is missing or still a placeholder in .env" >&2
  exit 1
fi

python3 - "${FRPS_TMPL}" "${FRPS_OUT}" <<'PY'
import os, sys
from pathlib import Path

tmpl = Path(sys.argv[1]).read_text(encoding="utf-8")
replacements = {
    "__BASE_DOMAIN__": os.environ.get("BASE_DOMAIN", "btczoa.app"),
    "__FRP_AUTH_TOKEN__": os.environ["FRP_AUTH_TOKEN"],
    "__FRP_VHOST_HTTP_PORT__": os.environ.get("FRP_VHOST_HTTP_PORT", "8080"),
    "__FRP_DASHBOARD_PORT__": os.environ.get("FRP_DASHBOARD_PORT", "7500"),
    "__FRP_TLS_FORCE__": os.environ.get("FRP_TLS_FORCE", "true"),
    "__FRP_DASHBOARD_USER__": os.environ.get("FRP_DASHBOARD_USER", "admin"),
    "__FRP_DASHBOARD_PASSWORD__": os.environ["FRP_DASHBOARD_PASSWORD"],
}
for k, v in replacements.items():
    tmpl = tmpl.replace(k, v)

out = Path(sys.argv[2])
out.write_text(tmpl, encoding="utf-8")
os.chmod(out, 0o600)
PY

echo "[init] Rendered ${FRPS_OUT} (chmod 600)."

if [[ ! -f "${FRPC_OUT}" ]]; then
  python3 - "${FRPC_EXAMPLE}" "${FRPC_OUT}" <<'PY'
import os, sys
from pathlib import Path

text = Path(sys.argv[1]).read_text(encoding="utf-8")
text = text.replace('serverAddr = "t.btczoa.app"', f'serverAddr = "{os.environ.get("TUNNEL_SERVER_HOST", "t.btczoa.app")}"')
text = text.replace("serverPort = 443", f'serverPort = {os.environ.get("FRP_BIND_PORT", "443")}')
text = text.replace("CHANGE_ME_STRONG_RANDOM_TOKEN", os.environ["FRP_AUTH_TOKEN"])
out = Path(sys.argv[2])
out.write_text(text, encoding="utf-8")
os.chmod(out, 0o600)
PY
  echo "[init] Created ${FRPC_OUT} synced with .env token (chmod 600)."
else
  echo "[init] Existing ${FRPC_OUT} found — skipped overwrite."
fi

if [[ ! -f "${CERT_PEM}" || ! -f "${CERT_KEY}" ]]; then
  echo "[init] ACTION REQUIRED: Place Cloudflare Origin CA certificate files:"
  echo "       - ${CERT_PEM}"
  echo "       - ${CERT_KEY}"
  echo "       (Cloudflare Dashboard -> btczoa.app -> SSL/TLS -> Origin Server -> Create Certificate)"
else
  echo "[init] Cloudflare Origin CA certificate files detected."
fi

echo "[init] Done. Next: run ./scripts/deploy.sh"
