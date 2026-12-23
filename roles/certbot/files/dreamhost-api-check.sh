#!/usr/bin/env bash
# Verify DreamHost REST API v1 access (read-only: lists TXT records in the zone).
set -euo pipefail

if [[ "${1:-}" == "-h" || "${1:-}" == "--help" ]]; then
  echo "Usage: ${0} [/etc/letsencrypt/dreamhost.env]"
  echo "Needs DREAMHOST_API_KEY (v1 Bearer key, dns:read) and DREAMHOST_ZONE."
  exit 0
fi

ENV_FILE="${1:-/etc/letsencrypt/dreamhost.env}"
if [[ -f "${ENV_FILE}" ]]; then
  # shellcheck disable=SC1090
  source "${ENV_FILE}"
fi
DREAMHOST_ZONE="${DREAMHOST_ZONE:-2123studios.com}"

here="$(dirname "$(readlink -f "${BASH_SOURCE[0]}")")"
for lib in "${here}/dreamhost-v1.sh" /etc/letsencrypt/dreamhost-v1.sh; do
  if [[ -f "${lib}" ]]; then
    # shellcheck disable=SC1090
    source "${lib}"
    break
  fi
done
type dh_api >/dev/null 2>&1 || { echo "error: dreamhost-v1.sh not found" >&2; exit 1; }

dh_init
dh_api GET "/v1/dns/${DREAMHOST_ZONE}?type=TXT"
echo "http_code=${DH_HTTP}"

case "${DH_HTTP}" in
  200) ;;
  401) echo "error: DreamHost rejected the API key (401). Legacy v0 keys do not work; create a v1 key." >&2; exit 1 ;;
  403) echo "error: API key lacks DNS permission (403). Grant dns:read and dns:write." >&2; exit 1 ;;
  *) echo "error: DreamHost API HTTP ${DH_HTTP}: ${DH_BODY:0:300}" >&2; exit 1 ;;
esac

if ! count="$(dh_json 'len(d["data"])' <<<"${DH_BODY}")"; then
  echo "error: response was not v1 JSON (is this a retired legacy endpoint/key?): ${DH_BODY:0:200}" >&2
  exit 1
fi
echo "ok: DreamHost v1 DNS list succeeded for ${DREAMHOST_ZONE} (${count} TXT records)"
