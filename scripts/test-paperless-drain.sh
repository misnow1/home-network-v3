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

resumed() {
  grep -c -- ' -u /run/service/' "${work}/calls" || true
}

main() {
  work="$(mktemp -d)"
  trap 'rm -rf "${work}"' EXIT
  mkdir "${work}/bin"
  cp "${ROOT}/tests/fixtures/paperless/fake-docker.sh" "${work}/bin/docker"
  chmod +x "${work}/bin/docker"

  run 0 60
  [[ "${status}" -eq 0 ]] || die "idle stack: exit ${status}: ${output}"
  [[ "$(resumed)" -eq 0 ]] || die "idle stack: services started again"
  grep -q -- ' -d /run/service/svc-worker' "${work}/calls" || die "the worker did not stop"

  run 1 0
  [[ "${status}" -ne 0 ]] || die "busy queue: the drain succeeded"
  [[ "$(resumed)" -eq 4 ]] || die "busy queue: $(resumed) services started again, expected 4"
  ! grep -q -- ' -d /run/service/svc-worker' "${work}/calls" || die "busy queue: the worker stopped"

  run 0 60 worker
  [[ "${status}" -ne 0 ]] || die "slow worker: the drain succeeded"
  [[ "$(resumed)" -eq 4 ]] || die "slow worker: $(resumed) services started again, expected 4"

  log_info "Paperless drain script passed"
}

main "$@"
