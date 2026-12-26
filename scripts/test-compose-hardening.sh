#!/usr/bin/env bash
# Prove that each hardening rule fails, using tests/fixtures/compose-hardening.
# good.json is a host that breaks no rule. Each other fixture is a jq filter that changes it.
# No Docker is necessary.
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
# shellcheck source=lib/common.sh
source "${ROOT}/scripts/lib/common.sh"

FIXTURES="${ROOT}/tests/fixtures/compose-hardening"
RULES=(
  process-id root-process account capabilities cache-healthcheck image-pin
  shared-image file-mode broad-mount public-port unknown-stack
)

output=""
status=0

# Print the facts of one fixture.
facts() {
  if [[ "$1" == good ]]; then
    cat "${FIXTURES}/good.json"
  else
    jq --from-file "${FIXTURES}/$1.jq" "${FIXTURES}/good.json"
  fi
}

check() {
  local fixture="$1" input
  shift
  input="$(facts "${fixture}")" || die "${fixture}: the filter failed"
  status=0
  output="$(python3 "${ROOT}/tests/integration/files/compose_hardening_check.py" \
    --policy "${FIXTURES}/policy.yml" "$@" <<<"${input}")" || status=$?
}

broken_rules() {
  awk '$1 == "FAIL" { print $2 }' <<<"${output}" | sort -u | tr '\n' ' '
}

# expect <fixture> <exit status> <broken rules, sorted>
expect() {
  local fixture="$1" wanted_status="$2" wanted_rules="$3" rules
  check "${fixture}"
  rules="$(broken_rules)"
  [[ "${status}" -eq "${wanted_status}" ]] ||
    die "${fixture}: exit ${status}, expected ${wanted_status}: ${output}"
  [[ "${rules% }" == "${wanted_rules}" ]] ||
    die "${fixture}: broke '${rules% }', expected '${wanted_rules}': ${output}"
}

expect_line() {
  grep -qF -- "$1" <<<"${output}" || die "missing '$1' in: ${output}"
}

main() {
  ensure_venv_path "${ROOT}"
  require_cmd jq

  expect good 0 ""
  expect_line "Result: 0 violations, 0 warnings."
  expect_line "ROOT media/server: 'httpd -DFOREGROUND' is a permitted root process"

  local rule fixture found
  for rule in "${RULES[@]}"; do
    found=0
    for fixture in "${FIXTURES}/bad-${rule}"*.jq; do
      [[ -f "${fixture}" ]] || continue
      found=1
      expect "$(basename "${fixture}" .jq)" 1 "${rule}"
    done
    [[ "${found}" -eq 1 ]] || die "no bad fixture for the rule ${rule}"
  done

  expect many 1 "cache-healthcheck capabilities image-pin public-port unknown-stack"

  check bad-process-id-uid
  expect_line "app/cache: valkey-server runs as 999:2000, not 2000:2000"
  check bad-process-id-group
  expect_line "app/cache: valkey-server has the extra groups 0"

  expect stopped 0 ""
  expect_line "WARN media: not running"
  expect_line "WARN app/cache: no running process"
  expect_line "WARN app/db: no running process"
  expect_line "WARN app: /srv/docker/app/absent-is-reported does not exist"

  expect empty 0 ""
  expect_line "WARN app: not found on this host"
  expect_line "Result: 0 violations, 2 warnings."

  check many --expect-rules cache-healthcheck,capabilities,image-pin,public-port,unknown-stack
  [[ "${status}" -eq 0 ]] || die "expected rules: exit ${status}: ${output}"
  check many --expect-rules capabilities
  [[ "${status}" -eq 1 ]] || die "too few expected rules: exit ${status}: ${output}"
  check good --expect-rules capabilities
  [[ "${status}" -eq 1 ]] || die "a rule that did not fail: exit ${status}: ${output}"
  check good --expect-rules no-such-rule
  [[ "${status}" -eq 2 ]] || die "unknown rule: exit ${status}: ${output}"
  check bad-process-id-uid
  local found
  found="$(sed -n 's/^FAIL //p' <<<"${output}" | jq --raw-input . | jq --slurp --compact-output .)"
  check bad-process-id-uid --expect-violations "${found}"
  [[ "${status}" -eq 0 ]] || die "expected violations: exit ${status}: ${output}"
  check good --expect-violations "${found}"
  [[ "${status}" -eq 1 ]] || die "a violation that is gone: exit ${status}: ${output}"
  expect_line "ERROR expected but not reported:"
  check many --expect-violations "${found}"
  [[ "${status}" -eq 1 ]] || die "another violation: exit ${status}: ${output}"
  expect_line "ERROR not expected:"
  check good --expect-violations 'not-json'
  [[ "${status}" -eq 2 ]] || die "bad expected violations: exit ${status}: ${output}"

  status=0
  python3 "${ROOT}/tests/integration/files/compose_hardening_check.py" \
    --policy "${FIXTURES}/policy.yml" </dev/null >/dev/null || status=$?
  [[ "${status}" -eq 2 ]] || die "empty input: exit ${status}, expected 2"

  log_info "hardening check rules passed"
}

main "$@"
