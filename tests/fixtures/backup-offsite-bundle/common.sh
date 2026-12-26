#!/usr/bin/env bash
# Test stand-in for the rendered backup-common.sh.
export RESTIC_REPOSITORY="${STUB_DIR}/source-repo"
export RESTIC_PASSWORD_FILE="${STUB_DIR}/password"

backup_mail() {
  printf '%s\n%s\n' "$1" "$2" >> "${STUB_DIR}/mail.log"
}

backup_repo_space_ok() {
  [ ! -e "${STUB_DIR}/disk-full" ]
}
