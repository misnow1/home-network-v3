#!/usr/bin/env bash
# Prove that each prose rule still matches, using tests/fixtures/prose.
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
# shellcheck source=lib/common.sh
source "${ROOT}/scripts/lib/common.sh"

lint() {
  vale --config "${ROOT}/.vale.ini" --output=line "tests/fixtures/prose/$1" 2>&1
}

# expect <fixture> <rule> <expected exit status> <number of findings>
# Each fixture has one paragraph per form, so a lost form lowers the number.
expect() {
  local fixture="$1" rule="$2" want="$3" count="$4" output status=0 found
  output="$(lint "${fixture}")" || status=$?
  [[ "${status}" -eq "${want}" ]] || die "${fixture}: exit ${status}, expected ${want}: ${output}"
  found="$(grep -cF ":STE.${rule}:" <<<"${output}")" || true
  [[ "${found}" -eq "${count}" ]] || die "${fixture}: ${found} findings of STE.${rule}, expected ${count}: ${output}"
}

main() {
  ensure_venv_path "${ROOT}"
  require_cmd vale
  cd "${ROOT}"

  local output
  output="$(lint good.md)" || die "good.md failed: ${output}"
  [[ -z "${output}" ]] || die "good.md has findings: ${output}"

  expect bad-sentence-length.md SentenceLength 1 1
  expect bad-contractions.md Contractions 1 8
  expect bad-semicolons.md Semicolons 1 1
  expect bad-terms.md Terms 1 9
  expect warn-passive.md PassiveVoice 0 5

  log_info "prose lint rules passed"
}

main "$@"
