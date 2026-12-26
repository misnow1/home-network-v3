#!/usr/bin/env bash
# Prove that each inline-code rule still matches, using tests/fixtures/inline-code.
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
# shellcheck source=lib/common.sh
source "${ROOT}/scripts/lib/common.sh"

check() {
  python3 "${ROOT}/scripts/check-inline-code.py" "tests/fixtures/inline-code/$1"
}

# expect <fixture> <message fragment> <line>...
# The fixture must produce findings on exactly those lines.
expect() {
  local fixture="$1" message="$2" output status=0 lines
  shift 2
  output="$(check "${fixture}")" || status=$?
  [[ "${status}" -eq 1 ]] || die "${fixture}: exit ${status}, expected 1: ${output}"
  lines="$(grep -F ": ${message}" <<<"${output}" | cut -d: -f2 | tr '\n' ' ')"
  [[ "${lines% }" == "$*" ]] || die "${fixture}: findings on lines '${lines% }', expected '$*': ${output}"
}

main() {
  ensure_venv_path "${ROOT}"
  cd "${ROOT}"

  local fixture output
  for fixture in good.sh good.yml; do
    output="$(check "${fixture}")" || die "${fixture} has findings: ${output}"
  done

  expect bad-inline-program.sh "inline program" 2 3 4 5 6 7 8 9 10
  expect bad-inline-program.yml "inline program" 3 7 11
  expect bad-heredoc.sh "heredoc feeds" 2 5 8 11 14 17 20 23 26 29
  expect bad-continued-heredoc.sh "heredoc feeds" 3
  expect bad-written-script.sh "heredoc writes a script" 2
  expect bad-heredoc.yml "heredoc in YAML" 4
  expect bad-long-shell.yml "shell block has 6 lines" 3
  expect bad-long-legacy-shell.yml "shell block has 6 lines" 3
  expect bad-long-raw.yml "shell block has 6 lines" 3
  expect bad-long-plain-shell.yml "shell block has 6 lines" 3

  log_info "inline-code rules passed"
}

main "$@"
