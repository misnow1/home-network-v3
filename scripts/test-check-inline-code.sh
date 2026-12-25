#!/usr/bin/env bash
# Prove that each inline-code rule still matches, using tests/fixtures/inline-code.
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
# shellcheck source=lib/common.sh
source "${ROOT}/scripts/lib/common.sh"

check() {
  python3 "${ROOT}/scripts/check-inline-code.py" "tests/fixtures/inline-code/$1"
}

# expect <fixture> <line> <message fragment>
expect() {
  local output status=0
  output="$(check "$1")" || status=$?
  [[ "${status}" -eq 1 ]] || die "$1: exit ${status}, expected 1: ${output}"
  grep -qF "$1:$2: $3" <<<"${output}" || die "$1: missing finding at line $2: ${output}"
}

main() {
  ensure_venv_path "${ROOT}"
  cd "${ROOT}"

  local fixture output
  for fixture in good.sh good.yml; do
    output="$(check "${fixture}")" || die "${fixture} has findings: ${output}"
  done

  expect bad-heredoc.sh 2 "heredoc feeds"
  expect bad-continued-heredoc.sh 3 "heredoc feeds"
  expect bad-cat-pipe.sh 2 "heredoc feeds"
  expect bad-inline-program.sh 2 "inline program"
  expect bad-heredoc.yml 4 "heredoc in YAML"
  expect bad-long-shell.yml 3 "shell block has 6 lines"

  log_info "inline-code rules passed"
}

main "$@"
