#!/usr/bin/env bash
# Shared helpers for the DreamHost REST API v1 (https://api.dreamhost.com/v1/...).
# The legacy ?cmd=dns-* API was retired; v1 uses a Bearer token and relative names.
# Sourced by dreamhost-auth.sh, dreamhost-cleanup.sh and dreamhost-api-check.sh.
#
# Expects DREAMHOST_API_KEY and DREAMHOST_ZONE (e.g. 2123studios.com) to be set.
# Sets DH_HTTP (status code) and DH_BODY (response body) after dh_api.

DH_BASE="${DREAMHOST_API_BASE:-https://api.dreamhost.com}"
DH_TASK_POLLS="${DREAMHOST_TASK_POLLS:-60}"
DH_TASK_INTERVAL="${DREAMHOST_TASK_POLL_INTERVAL:-5}"

dh_init() {
  : "${DREAMHOST_API_KEY:?DREAMHOST_API_KEY is not set}"
  : "${DREAMHOST_ZONE:?DREAMHOST_ZONE is not set}"
  # Keep the key out of the process list: hand curl a 0600 config file.
  DH_CFG="$(umask 077; mktemp)"
  printf 'header = "Authorization: Bearer %s"\nheader = "Accept: application/json"\n' \
    "${DREAMHOST_API_KEY}" >"${DH_CFG}"
  trap 'rm -f "${DH_CFG:-}"' EXIT
}

# dh_api METHOD PATH [JSON_BODY]
dh_api() {
  local method="$1" path="$2" body="${3:-}" out
  out="$(mktemp)"
  local args=(-sS --max-time 30 -K "${DH_CFG}" -X "${method}" -o "${out}" -w '%{http_code}')
  if [[ -n "${body}" ]]; then
    args+=(-H 'Content-Type: application/json' --data-binary "${body}")
  fi
  DH_HTTP="$(curl "${args[@]}" "${DH_BASE}${path}" || true)"
  DH_BODY="$(cat "${out}")"
  rm -f "${out}"
}

# dh_json EXPR  — read JSON on stdin; EXPR is a Python expression on `d`.
dh_json() {
  python3 -I -c 'import json,sys
try:
    d = json.load(sys.stdin)
except Exception:
    sys.exit(2)
v = eval(sys.argv[1])
print("" if v is None else v)' "$1"
}

# dh_rel_name FQDN — name relative to the zone ("@" at the apex).
dh_rel_name() {
  local fqdn="${1%.}" zone="${DREAMHOST_ZONE%.}"
  if [[ "${fqdn}" == "${zone}" ]]; then
    echo "@"
  elif [[ "${fqdn}" == *".${zone}" ]]; then
    echo "${fqdn%."${zone}"}"
  else
    echo "error: ${fqdn} is not inside DreamHost zone ${zone}" >&2
    return 1
  fi
}

# dh_wait_task TASK_ID — poll /v1/tasks/{id}. Returns 0 on success, 1 on a failed
# task. If the task endpoint is unavailable to this key, warns and returns 0 (the
# caller still verifies the end result).
dh_wait_task() {
  local id="$1" i status
  for ((i = 0; i < DH_TASK_POLLS; i++)); do
    dh_api GET "/v1/tasks/${id}"
    if [[ "${DH_HTTP}" != 200 ]]; then
      echo "warning: task ${id} status unavailable (HTTP ${DH_HTTP}); continuing" >&2
      return 0
    fi
    status="$(dh_json 'd.get("status")' <<<"${DH_BODY}")" || status=""
    case "${status}" in
      success) return 0 ;;
      failure | died | killed | canceled)
        echo "error: DreamHost task ${id} ended with status ${status}: ${DH_BODY}" >&2
        return 1
        ;;
    esac
    sleep "${DH_TASK_INTERVAL}"
  done
  echo "warning: task ${id} still pending after $((DH_TASK_POLLS * DH_TASK_INTERVAL))s; continuing" >&2
  return 0
}

# dh_add_txt REL_NAME VALUE — idempotent create.
dh_add_txt() {
  local rel="$1" value="$2" body task
  body="$(python3 -I -c 'import json,sys
print(json.dumps({"records": [{"name": sys.argv[1], "type": "TXT", "fields": {"content": sys.argv[2]}}]}))' "${rel}" "${value}")"
  dh_api POST "/v1/dns/${DREAMHOST_ZONE}" "${body}"
  case "${DH_HTTP}" in
    2??)
      task="$(dh_json 'd.get("taskId")' <<<"${DH_BODY}")" || task=""
      if [[ -n "${task}" ]]; then dh_wait_task "${task}"; fi
      ;;
    400)
      if grep -q '"duplicate"' <<<"${DH_BODY}"; then
        echo "TXT ${rel} already present"
      else
        echo "error: DreamHost create failed (HTTP 400): ${DH_BODY}" >&2
        return 1
      fi
      ;;
    *)
      echo "error: DreamHost create failed (HTTP ${DH_HTTP}): ${DH_BODY}" >&2
      return 1
      ;;
  esac
}

# dh_remove_txt REL_NAME VALUE — delete the TXT whose stored value matches.
dh_remove_txt() {
  local rel="$1" value="$2" stored body task
  dh_api GET "/v1/dns/${DREAMHOST_ZONE}?name=${rel}&type=TXT"
  if [[ "${DH_HTTP}" != 200 ]]; then
    echo "error: DreamHost list failed (HTTP ${DH_HTTP}): ${DH_BODY}" >&2
    return 1
  fi
  # DELETE needs the exact stored value; match ignoring any surrounding quotes.
  stored="$(TARGET="${value}" python3 -I -c 'import json,os,sys
t = os.environ["TARGET"]
for r in json.load(sys.stdin).get("data", []):
    v = r.get("value", "")
    if v.strip("\"") == t and r.get("name") == sys.argv[1]:
        print(v)
        break' "${rel}" <<<"${DH_BODY}")" || stored=""
  if [[ -z "${stored}" ]]; then
    echo "TXT ${rel} already removed"
    return 0
  fi
  body="$(python3 -I -c 'import json,sys
print(json.dumps({"record": {"name": sys.argv[1], "type": "TXT", "value": sys.argv[2]}}))' "${rel}" "${stored}")"
  dh_api DELETE "/v1/dns/${DREAMHOST_ZONE}" "${body}"
  case "${DH_HTTP}" in
    2??)
      task="$(dh_json 'd.get("taskId")' <<<"${DH_BODY}")" || task=""
      if [[ -n "${task}" ]]; then dh_wait_task "${task}"; fi
      ;;
    404) echo "TXT ${rel} already removed" ;;
    *)
      echo "error: DreamHost delete failed (HTTP ${DH_HTTP}): ${DH_BODY}" >&2
      return 1
      ;;
  esac
}
