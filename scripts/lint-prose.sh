#!/usr/bin/env bash
# Lint Markdown prose against the rules in styles/STE (see CONTRIBUTING.md).
# The script skips the files in .prose-lint-exempt, but each of them must still fail.
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
# shellcheck source=lib/common.sh
source "${ROOT}/scripts/lib/common.sh"

EXEMPT_FILE="${ROOT}/.prose-lint-exempt"

main() {
  ensure_venv_path "${ROOT}"
  require_cmd vale
  cd "${ROOT}"

  local -A exempt=()
  local line path
  while IFS= read -r line; do
    path="${line%%#*}"
    path="${path//[[:space:]]/}"
    [[ -n "${path}" ]] || continue
    [[ -f "${path}" ]] || die "Stale entry in .prose-lint-exempt: ${path}"
    exempt["${path}"]=1
  done < "${EXEMPT_FILE}"

  local files=()
  while IFS= read -r -d '' path; do
    [[ -f "${path}" && -z "${exempt[${path}]:-}" ]] || continue
    files+=("${path}")
  done < <(git ls-files -z --cached --others --exclude-standard -- \
    '*.md' ':!learn' ':!docs/adr' ':!tests/fixtures')

  # An exempt file that passes must leave the list.
  local name status
  for name in "${!exempt[@]}"; do
    status=0
    vale --config "${ROOT}/.vale.ini" --minAlertLevel=error --output=line "${name}" >/dev/null || status=$?
    [[ "${status}" -ne 0 ]] || die "Stale entry in .prose-lint-exempt, the file passes now: ${name}"
  done

  vale --config "${ROOT}/.vale.ini" "${files[@]}"
}

main "$@"
