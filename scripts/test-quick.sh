#!/usr/bin/env bash
# Tier 1+2 tests: linters, syntax-check, and structural playbooks.
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
# shellcheck source=lib/common.sh
source "${ROOT}/scripts/lib/common.sh"
# shellcheck source=lib/ansible.sh
source "${ROOT}/scripts/lib/ansible.sh"

main() {
  ensure_venv_path "${ROOT}"

  require_cmd yamllint
  require_cmd ansible-lint
  require_cmd ansible-playbook
  require_cmd shellcheck
  require_cmd vale

  ensure_vault_password_file "${ROOT}" >/dev/null

  log_info "Tier 1 — shellcheck"
  mapfile -t shell_scripts < <(find "${ROOT}/scripts" "${ROOT}/roles/backup/files" "${ROOT}/roles/paperless/files" -type f -name '*.sh' | sort)
  shellcheck -S warning "${shell_scripts[@]}"

  log_info "Tier 1 — yamllint"
  (cd "${ROOT}" && yamllint .)

  log_info "Tier 1 — prose lint"
  "${ROOT}/scripts/test-prose-lint.sh"
  "${ROOT}/scripts/lint-prose.sh"

  log_info "Tier 1 — inline-code check"
  "${ROOT}/scripts/test-check-inline-code.sh"
  "${ROOT}/scripts/check-inline-code.py"

  log_info "Tier 1 — ansible-lint"
  (cd "${ROOT}" && ansible-lint)

  log_info "Tier 1 — ansible-playbook --syntax-check"
  run_ansible_syntax_check "${ROOT}"
  run_ansible_playbook "${ROOT}" --syntax-check \
    "${ROOT}/tests/integration/setup_lab_hardening_stack.yml" \
    "${ROOT}/tests/integration/test_compose_hardening.yml"

  log_info "Tier 1 — role template Jinja syntax"
  bash "${ROOT}/scripts/test-template-syntax.sh"

  log_info "Tier 1 — dhcp-ddns-hook parse tests"
  "${ROOT}/scripts/test-dhcp-ddns-hook-parse.sh"

  log_info "Tier 1 — offsite bundle script tests"
  "${ROOT}/scripts/test-backup-offsite-bundle.sh"

  log_info "Tier 1 — hardening check rule tests"
  "${ROOT}/scripts/test-compose-hardening.sh"
  "${ROOT}/scripts/test-compose-hardening-collector.py"
  "${ROOT}/scripts/test-paperless-drain.sh"
  "${ROOT}/scripts/test-paperless-visible-counts.py"

  log_info "Tier 1 — vm-create dry-run smoke test"
  "${ROOT}/scripts/test-vm-create-dry-run.sh"

  log_info "Tier 2 — production safety script"
  "${ROOT}/scripts/test-prod-safety.sh"

  log_info "Tier 2 — structural tests"
  for test_playbook in "${ROOT}"/tests/structural/*.yml; do
    [[ -f "${test_playbook}" ]] || continue
    log_info "running ${test_playbook}"
    run_ansible_playbook "${ROOT}" "${test_playbook}"
  done

  log_info "test-quick.sh passed"
}

main "$@"
