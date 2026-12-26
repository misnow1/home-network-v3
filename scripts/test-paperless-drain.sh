#!/usr/bin/env bash
# Prove what the Paperless drain script does when it succeeds and when it fails.
# A fake docker command answers for the stack. No Docker is necessary.
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
# shellcheck source=lib/common.sh
source "${ROOT}/scripts/lib/common.sh"

DRAIN="${ROOT}/roles/paperless/files/paperless-drain.sh"
work=""
output=""
status=0

# run <queue length> <idle limit> [fail the worker stop]
run() {
  : >"${work}/calls"
  status=0
  output="$(PATH="${work}/bin:${PATH}" CALLS="${work}/calls" QUEUE="$1" IDLE_SECONDS="$2" \
    FAIL_STOP="${3:-}" bash "${DRAIN}" "${work}" 2>&1)" || status=$?
}

# Fail unless the drain started all four services again. The first start of the worker is not one.
require_resumed() {
  local name expected
  for name in worker consumer scheduler webserver; do
    expected=1
    [[ "${name}" != worker ]] || expected=2
    [[ "$(grep -c -- " -u /run/service/svc-${name}\$" "${work}/calls")" -eq "${expected}" ]] ||
      die "$1: svc-${name} did not start again"
  done
}

main() {
  work="$(mktemp -d)"
  trap 'rm -rf "${work}"' EXIT
  mkdir "${work}/bin"
  cp "${ROOT}/tests/fixtures/paperless/fake-docker.sh" "${work}/bin/docker"
  chmod +x "${work}/bin/docker"

  run 0 60
  [[ "${status}" -eq 0 ]] || die "idle stack: exit ${status}: ${output}"
  ! grep -q -- ' -u /run/service/svc-webserver' "${work}/calls" || die "idle stack: services started again"
  grep -q -- ' -d /run/service/svc-worker' "${work}/calls" || die "the worker did not stop"

  [[ "$(grep -n -m1 -- ' -u /run/service/svc-worker' "${work}/calls" | cut -d: -f1)" -eq 1 ]] ||
    die "the drain did not start the worker first"

  run 1 0
  [[ "${status}" -ne 0 ]] || die "busy queue: the drain succeeded"
  require_resumed "busy queue"
  ! grep -q -- ' -d /run/service/svc-worker' "${work}/calls" || die "busy queue: the worker stopped"

  UNACKED_BEFORE_STOP=1 run 0 0
  [[ "${status}" -ne 0 ]] || die "unacknowledged task before the stop: the drain succeeded"
  ! grep -q -- ' -d /run/service/svc-worker' "${work}/calls" || die "unacknowledged task: the worker stopped"

  ACTIVE="* {'name': 'documents.tasks.consume_file'}" run 0 0
  [[ "${status}" -ne 0 ]] || die "active task: the drain succeeded"
  ! grep -q -- ' -d /run/service/svc-worker' "${work}/calls" || die "active task: the worker stopped"

  run 0 60 worker
  [[ "${status}" -ne 0 ]] || die "slow worker: the drain succeeded"
  require_resumed "slow worker"

  UNACKED_AFTER_STOP=1 run 0 60
  [[ "${status}" -ne 0 ]] || die "unacknowledged task: the drain succeeded"
  require_resumed "unacknowledged task"

  # The reader of the output is gone, as after a lost connection.
  : >"${work}/calls"
  PATH="${work}/bin:${PATH}" CALLS="${work}/calls" QUEUE=1 IDLE_SECONDS=0 FAIL_STOP="" \
    bash "${DRAIN}" "${work}" 2>&1 | true || true
  sleep 1
  require_resumed "closed output"

  log_info "Paperless drain script passed"
}

main "$@"
