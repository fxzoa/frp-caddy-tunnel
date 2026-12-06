#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "${ROOT_DIR}"

if [[ -f ".env" ]]; then
  # shellcheck disable=SC1091
  set -a
  source ".env"
  set +a
fi

BASE="${BASE_DOMAIN:-btczoa.app}"
SERVER_HOST="${TUNNEL_SERVER_HOST:-t.btczoa.app}"
BIND_PORT="${FRP_BIND_PORT:-443}"
PROXY_PORT="${CADDY_HTTPS_PORT:-8765}"
DASH_PORT="${FRP_DASHBOARD_PORT:-7500}"
FAIL=0

pass() { echo "[PASS] $*"; }
fail() { echo "[FAIL] $*" >&2; FAIL=1; }

echo "=== frp + Caddy Verification (Server: ${SERVER_HOST}, Domain: *.${BASE}) ==="

# 1. DNS Resolution Check (tunnel server + wildcard app subdomain)
if python3 -c "import socket; print(socket.gethostbyname('${SERVER_HOST}'))" >/dev/null 2>&1; then
  SERVER_IP="$(python3 -c "import socket; print(socket.gethostbyname('${SERVER_HOST}'))")"
  pass "Tunnel server DNS resolved: ${SERVER_HOST} -> ${SERVER_IP}"
else
  fail "Tunnel server DNS failed to resolve: ${SERVER_HOST}"
fi

if python3 -c "import socket; print(socket.gethostbyname('probe.${BASE}'))" >/dev/null 2>&1; then
  WILD_IP="$(python3 -c "import socket; print(socket.gethostbyname('probe.${BASE}'))")"
  pass "Wildcard app DNS resolved: probe.${BASE} -> ${WILD_IP}"
else
  fail "Wildcard app DNS failed to resolve: *.${BASE} (or register individual CNAMEs to ${SERVER_HOST})"
fi

# 2. Docker Containers Check (if docker is available on this host)
if command -v docker >/dev/null 2>&1 && docker compose ps >/dev/null 2>&1; then
  for svc in frp-caddy-edge frp-tunnel-server; do
    if docker ps --format '{{.Names}}' | grep -qx "${svc}"; then
      pass "Container running: ${svc}"
    else
      fail "Container NOT running: ${svc}"
    fi
  done
else
  echo "[INFO] Skipping local docker check (running remotely or docker unavailable)."
fi

# 3. Origin HTTPS Healthcheck (Cloudflare Origin CA cert is trusted by Cloudflare Edge; use -k for direct origin check)
if curl -fkSs --max-time 10 "https://${SERVER_HOST}:${PROXY_PORT}/healthz" | grep -q "OK"; then
  pass "Origin HTTPS healthcheck OK: https://${SERVER_HOST}:${PROXY_PORT}/healthz"
else
  fail "Origin HTTPS healthcheck failed: https://${SERVER_HOST}:${PROXY_PORT}/healthz"
fi

# 3b. Edge Access Token Auth Check (unauthenticated request to wildcard app host must return 401)
if [[ -n "${SERVER_IP:-}" ]]; then
  UNAUTH_CODE="$(curl -kSs -o /dev/null -w '%{http_code}' --max-time 10 --resolve "probe.${BASE}:${PROXY_PORT}:${SERVER_IP}" "https://probe.${BASE}:${PROXY_PORT}/" || true)"
  if [[ "${UNAUTH_CODE}" == "401" ]]; then
    pass "Edge access token guard active (unauthenticated -> HTTP 401)"
  else
    fail "Edge access token guard check failed (expected 401, got HTTP ${UNAUTH_CODE:-ERR})"
  fi

  if [[ -n "${APP_ACCESS_TOKEN:-}" ]]; then
    AUTH_CODE="$(curl -kSs -o /dev/null -w '%{http_code}' --max-time 10 --resolve "probe.${BASE}:${PROXY_PORT}:${SERVER_IP}" -H "Authorization: Bearer ${APP_ACCESS_TOKEN}" "https://probe.${BASE}:${PROXY_PORT}/" || true)"
    if [[ -n "${AUTH_CODE}" && "${AUTH_CODE}" != "401" && "${AUTH_CODE}" != "000" ]]; then
      pass "Edge access token accepted (Bearer token -> HTTP ${AUTH_CODE})"
    else
      fail "Edge access token rejected (Bearer token -> HTTP ${AUTH_CODE:-ERR})"
    fi
  fi
fi

# 4. frps Control Port Reachability (TCP 443)
if python3 -c "import socket; s=socket.create_connection(('${SERVER_HOST}', ${BIND_PORT}), timeout=5); s.close()" 2>/dev/null; then
  pass "frps control port reachable: ${SERVER_HOST}:${BIND_PORT}"
else
  fail "frps control port unreachable: ${SERVER_HOST}:${BIND_PORT} (check VPS firewall / Security Group)"
fi

# 5. Local Dashboard Check (non-fatal if executed from remote workstation)
if curl -fsS --max-time 3 -o /dev/null "http://127.0.0.1:${DASH_PORT}" 2>/dev/null; then
  pass "frps local dashboard listening on 127.0.0.1:${DASH_PORT}"
else
  echo "[INFO] Local dashboard 127.0.0.1:${DASH_PORT} not reachable from this host (expected if remote)."
fi

if [[ "${FAIL}" -ne 0 ]]; then
  echo "=== Verification FAILED ===" >&2
  exit 1
fi
echo "=== All Checks PASSED ==="
