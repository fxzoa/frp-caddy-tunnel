#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT_DIR="$(cd "${SCRIPT_DIR}/.." && pwd)"
BIN_DIR="${SCRIPT_DIR}/bin"
FRPC_BIN="${BIN_DIR}/frpc"
CONFIG_FILE="${SCRIPT_DIR}/frpc.toml"
FRP_VERSION="${FRP_VERSION:-0.61.1}"

usage() {
  cat <<EOF
Usage:
  ./client/start-client.sh                          # Start using client/frpc.toml
  ./client/start-client.sh -c /path/to/frpc.toml    # Start using a custom config
  ./client/start-client.sh --quick <subd> <port>    # Quick one-off tunnel (e.g. --quick app1 3000)
EOF
}

ensure_frpc() {
  if command -v frpc >/dev/null 2>&1; then
    FRPC_BIN="$(command -v frpc)"
    return
  fi
  if [[ -x "${FRPC_BIN}" ]]; then
    return
  fi

  local os arch archive url tmpdir
  os="$(uname -s | tr '[:upper:]' '[:lower:]')"
  case "$(uname -m)" in
    x86_64|amd64) arch="amd64" ;;
    aarch64|arm64) arch="arm64" ;;
    *) echo "[ERROR] Unsupported architecture: $(uname -m)" >&2; exit 1 ;;
  esac

  archive="frp_${FRP_VERSION}_${os}_${arch}.tar.gz"
  url="https://github.com/fatedier/frp/releases/download/v${FRP_VERSION}/${archive}"
  echo "[client] Downloading frpc v${FRP_VERSION} (${os}/${arch})..."
  mkdir -p "${BIN_DIR}"
  tmpdir="$(mktemp -d)"
  trap 'rm -rf "${tmpdir}"' EXIT

  curl -fsSL "${url}" -o "${tmpdir}/${archive}"
  tar -xzf "${tmpdir}/${archive}" -C "${tmpdir}"
  cp "${tmpdir}/frp_${FRP_VERSION}_${os}_${arch}/frpc" "${FRPC_BIN}"
  chmod +x "${FRPC_BIN}"
  echo "[client] Installed frpc to ${FRPC_BIN}"
}

if [[ "${1:-}" == "-h" || "${1:-}" == "--help" ]]; then
  usage
  exit 0
fi

ensure_frpc

if [[ "${1:-}" == "--quick" ]]; then
  SUBD="${2:?Missing subdomain (e.g. app1)}"
  PORT="${3:?Missing local port (e.g. 3000)}"
  if [[ -f "${ROOT_DIR}/.env" ]]; then
    # shellcheck disable=SC1091
    set -a; source "${ROOT_DIR}/.env"; set +a
  fi
  BASE="${BASE_DOMAIN:-btczoa.app}"
  SERVER_HOST="${TUNNEL_SERVER_HOST:-t.btczoa.app}"
  BIND_PORT="${FRP_BIND_PORT:-443}"
  PROXY_PORT="${CADDY_HTTPS_PORT:-8765}"
  TOKEN="${FRP_AUTH_TOKEN:?Set FRP_AUTH_TOKEN in .env or environment}"
  echo "[client] Publishing http://127.0.0.1:${PORT} -> https://${SUBD}.${BASE}:${PROXY_PORT} (via ${SERVER_HOST}:${BIND_PORT})"
  exec "${FRPC_BIN}" http \
    -s "${SERVER_HOST}:${BIND_PORT}" \
    -t "${TOKEN}" \
    --tls-enable \
    -l "${PORT}" \
    -d "${SUBD}"
fi

if [[ "${1:-}" == "-c" ]]; then
  CONFIG_FILE="${2:?Missing config file path}"
fi

if [[ ! -f "${CONFIG_FILE}" ]]; then
  echo "[ERROR] Config file not found: ${CONFIG_FILE}" >&2
  echo "        Run ./scripts/init.sh or copy client/frpc.toml.example to client/frpc.toml." >&2
  exit 1
fi

echo "[client] Starting frpc with ${CONFIG_FILE}..."
exec "${FRPC_BIN}" -c "${CONFIG_FILE}"
