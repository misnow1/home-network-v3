#!/usr/bin/env bash
# Lint Markdown prose against the rules in styles/STE (see CONTRIBUTING.md).
# Files listed in .prose-lint-exempt are not checked.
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

  vale --config "${ROOT}/.vale.ini" "${files[@]}"
}

main "$@"
