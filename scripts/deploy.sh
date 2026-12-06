#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "${ROOT_DIR}"

if [[ ! -f ".env" ]]; then
  echo "[ERROR] .env not found. Run ./scripts/init.sh first." >&2
  exit 1
fi

if [[ ! -f "certs/origin.pem" || ! -f "certs/origin.key" ]]; then
  echo "[ERROR] Cloudflare Origin CA certificate not found in certs/." >&2
  echo "        Save the certificate to certs/origin.pem and private key to certs/origin.key." >&2
  echo "        (Cloudflare Dashboard -> btczoa.app -> SSL/TLS -> Origin Server -> Create Certificate)" >&2
  exit 1
fi

if [[ ! -f "frps/frps.toml" ]]; then
  echo "[deploy] frps/frps.toml missing — running scripts/init.sh..."
  ./scripts/init.sh
fi

echo "[deploy] Validating docker-compose.yml..."
docker compose config >/dev/null

echo "[deploy] Starting official caddy:2.8-alpine and frps containers..."
docker compose up -d

echo "[deploy] Service status:"
docker compose ps

echo "[deploy] Done. Run ./scripts/verify.sh to verify DNS, Origin HTTPS (:8765), and tunnel port (:443)."
