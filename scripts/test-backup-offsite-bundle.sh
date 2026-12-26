#!/usr/bin/env bash
# Behaviour tests for roles/backup/files/backup-offsite-bundle.sh.
# Stub commands replace restic and the disk tools, so no disk is necessary.
set -uo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
SCRIPT="${ROOT}/roles/backup/files/backup-offsite-bundle.sh"
FIXTURES="${ROOT}/tests/fixtures/backup-offsite-bundle"

failures=0
STUB_DIR=""
status=0

cleanup() {
  [ -n "$STUB_DIR" ] && rm -rf "$STUB_DIR"
}
trap cleanup EXIT

# Makes a new sandbox with a mount directory, a Kopia tree and a config file.
setup() {
  cleanup
  STUB_DIR="$(mktemp -d)"
  mkdir -p "${STUB_DIR}/mount" "${STUB_DIR}/source-repo" "${STUB_DIR}/kopia"
  : > "${STUB_DIR}/password"
  : > "${STUB_DIR}/restic.log"
  : > "${STUB_DIR}/mail.log"
  echo "${STUB_DIR}/kopia" > "${STUB_DIR}/kopia.paths"
  printf '%s="%s"\n' \
    BUNDLE_MOUNT "${STUB_DIR}/mount" \
    BUNDLE_REPO "${STUB_DIR}/mount/restic" \
    SOURCE_REPO "${STUB_DIR}/source-repo" \
    BUNDLE_COPY_TAGS "home ad" \
    BUNDLE_KOPIA_LIST "${STUB_DIR}/kopia.paths" \
    BUNDLE_PRUNE_ENABLED "true" > "${STUB_DIR}/config"
}

# Arguments are VAR=value pairs that control the stubs.
run_bundle() {
  env PATH="${FIXTURES}/bin:${PATH}" \
    STUB_DIR="$STUB_DIR" \
    BACKUP_OFFSITE_BUNDLE_CONFIG="${STUB_DIR}/config" \
    BACKUP_COMMON_SCRIPT="${FIXTURES}/common.sh" \
    BACKUP_LOCK_FILE="${STUB_DIR}/lock" \
    "$@" bash "$SCRIPT" > "${STUB_DIR}/output" 2>&1
  status=$?
}

check() {
  local description="$1"
  shift
  if "$@"; then
    echo "ok — ${description}"
  else
    echo "FAIL — ${description}" >&2
    failures=$((failures + 1))
  fi
}

failed() { [ "$status" -ne 0 ]; }
passed() { [ "$status" -eq 0 ]; }
logged() { grep -q -- "$1" "${STUB_DIR}/restic.log"; }
not_logged() { ! logged "$1"; }
logged_after() {
  sed -n "/$1/,\$p" "${STUB_DIR}/restic.log" | grep -q -- "$2"
}
no_restic_calls() { [ ! -s "${STUB_DIR}/restic.log" ]; }
mailed() { grep -q -- "$1" "${STUB_DIR}/mail.log"; }

setup
run_bundle
check "a good run passes" passed
check "a good run copies each tag" logged "copy .*--tag ad"
check "a good run backs up the Kopia tree" logged "backup ${STUB_DIR}/kopia"
check "a good run prunes" logged "forget"

setup
run_bundle STUB_MOUNTED=false
check "no mount: fails" failed
check "no mount: does not call restic" no_restic_calls

setup
run_bundle STUB_DISKS=raid
check "disk not removable: fails" failed
check "disk not removable: does not call restic" no_restic_calls

setup
sed -i "s|^BUNDLE_REPO=.*|BUNDLE_REPO=\"${STUB_DIR}/elsewhere\"|" "${STUB_DIR}/config"
run_bundle
check "repository outside the mount: fails" failed
check "repository outside the mount: does not call restic" no_restic_calls

setup
touch "${STUB_DIR}/disk-full"
run_bundle STUB_PRUNE_FREES=true
check "low space that a prune fixes: passes" passed
check "low space that a prune fixes: copies" logged "copy .*--tag home"

setup
touch "${STUB_DIR}/disk-full"
run_bundle
check "low space: fails" failed
check "low space: tries a prune" logged "forget"
check "low space: does not copy" not_logged "copy "
check "low space: mail is about the bundle" mailed "offsite-bundle"

setup
rm -rf "${STUB_DIR}/kopia"
run_bundle
check "missing Kopia path: fails" failed
check "missing Kopia path: does not prune" not_logged "forget"

setup
run_bundle STUB_EMPTY_TAG=ad
check "tag with no snapshots: fails" failed
check "tag with no snapshots: does not prune" not_logged "forget"
check "tag with no snapshots: still copies the other tag" logged "copy .*--tag home"

setup
run_bundle
check "a new disk gets a repository" logged "init"

setup
mkdir -p "${STUB_DIR}/mount/restic"
touch "${STUB_DIR}/mount/restic/config"
run_bundle
check "a run removes stale locks from the source" logged "${STUB_DIR}/source-repo .*unlock"
check "a run removes stale locks from the bundle" logged "${STUB_DIR}/mount/restic .*unlock"
check "an existing repository is not initialized again" not_logged "init"

setup
run_bundle STUB_TERM_ON_COPY=true
check "stopped run: fails" failed
check "stopped run: unlocks after the copy" logged_after "copy " "source-repo .*unlock"
check "stopped run: sends mail" mailed "STOPPED"

setup
run_bundle STUB_FILL_ON_COPY=true
check "disk fills during a run: fails" failed
check "disk fills during a run: stops before the next tag" not_logged "copy .*--tag ad"
check "disk fills during a run: does not back up Kopia" not_logged "backup ${STUB_DIR}/kopia"

setup
mkdir -p "${STUB_DIR}/mount/restic"
touch "${STUB_DIR}/mount/restic/config"
run_bundle STUB_CAT_FAILS=true
check "unreadable repository: fails" failed
check "unreadable repository: does not run init" not_logged "init"
check "unreadable repository: mail shows the restic error" mailed "already locked"

if [ "$failures" -gt 0 ]; then
  echo "${failures} check(s) failed" >&2
  exit 1
fi
echo "test-backup-offsite-bundle.sh passed"
