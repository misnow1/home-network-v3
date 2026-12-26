#!/usr/bin/env bash
# Managed by Ansible (roles/backup). Do not edit on the host.
# Copy the restic snapshots of the most important data (home, Docker, AD, Compose) and the
# Kopia trees to a USB or removable disk. The script stops if the mount path has
# no such disk, so that it cannot write a false offsite copy.
# Usage: backup-offsite-bundle.sh
set -uo pipefail

CONFIG="${BACKUP_OFFSITE_BUNDLE_CONFIG:-/etc/default/backup-offsite-bundle}"
if [ ! -r "$CONFIG" ]; then
  echo "ERROR: missing config $CONFIG" >&2
  exit 1
fi
# shellcheck disable=SC1090
. "$CONFIG"

COMMON="${BACKUP_COMMON_SCRIPT:-/usr/local/lib/backup-common.sh}"
if [ ! -r "$COMMON" ]; then
  echo "ERROR: shared backup environment missing: $COMMON" >&2
  exit 1
fi
# shellcheck disable=SC1090
. "$COMMON"

: "${BUNDLE_MOUNT:?BUNDLE_MOUNT not set in $CONFIG}"
: "${BUNDLE_REPO:?BUNDLE_REPO not set in $CONFIG}"
: "${SOURCE_REPO:?SOURCE_REPO not set in $CONFIG}"
: "${BUNDLE_COPY_TAGS:?BUNDLE_COPY_TAGS not set in $CONFIG}"

export RESTIC_REPOSITORY="$BUNDLE_REPO"

mail_abort() {
  local reason="$1"
  local guidance="$2"
  backup_mail \
    "[ansible-backup-offsite-bundle] ABORTED on $(hostname -s)" \
    "Offsite bundle aborted on $(hostname -s) at $(date -Iseconds).

Reason: ${reason}

${guidance}

Nothing was written to the offsite bundle. Correct the cause, then run:

  ${0}

See docs/backup-runbook.md (offsite bundle)."
  echo "$reason" >&2
}

LOCK_FILE="${BACKUP_LOCK_FILE:-/run/ansible-backup.lock}"
exec 9>"$LOCK_FILE"
if ! flock -n 9; then
  mail_abort \
    "another ansible-backup run holds ${LOCK_FILE}" \
    "Wait for ansible-backup.service to finish, then run the script again."
  exit 1
fi

if [ ! -d "$BUNDLE_MOUNT" ]; then
  mail_abort \
    "mount directory missing: $BUNDLE_MOUNT" \
    "Create the mountpoint (Ansible does this) and attach the USB disk."
  exit 1
fi

if ! mountpoint -q "$BUNDLE_MOUNT"; then
  mail_abort \
    "$BUNDLE_MOUNT is not a mountpoint (disk not plugged in, or mounted elsewhere)." \
    "Find the device (lsblk), then: mount /dev/sdX1 ${BUNDLE_MOUNT}"
  exit 1
fi

# True only if every physical disk below the mount is USB or removable. A RAID or
# internal volume on this host is not an offsite copy.
on_removable_disk() {
  local source line disks=0
  source="$(findmnt -n -o SOURCE --target "$BUNDLE_MOUNT")" || return 1
  # findmnt adds the subdirectory of a bind mount in brackets.
  source="${source%%\[*}"
  while IFS= read -r line; do
    case "$line" in
      *'TYPE="disk"'*) ;;
      *) continue ;;
    esac
    case "$line" in
      *'TRAN="usb"'* | *'RM="1"'*) disks=$((disks + 1)) ;;
      *) return 1 ;;
    esac
  done < <(lsblk -s -n -P -o TYPE,TRAN,RM "$source")
  [ "$disks" -gt 0 ]
}

if ! on_removable_disk; then
  mail_abort \
    "$BUNDLE_MOUNT is not on a USB or removable disk." \
    "Mount the offsite disk at ${BUNDLE_MOUNT}. Do not use a volume on an internal disk."
  exit 1
fi

case "$BUNDLE_REPO" in
  "${BUNDLE_MOUNT%/}"/*) ;;
  *)
    mail_abort \
      "$BUNDLE_REPO is not below ${BUNDLE_MOUNT}." \
      "Correct backup_offsite_bundle_repository in the inventory."
    exit 1
    ;;
esac

mkdir -p "$BUNDLE_REPO"
chmod 0700 "$BUNDLE_REPO"

# restic cat config exits 10 when the repo is uninitialized.
if ! restic cat config >/dev/null 2>&1; then
  echo "$(date -Iseconds) | bundle | initializing restic repository $BUNDLE_REPO"
  if ! restic init; then
    mail_abort \
      "restic init failed at $BUNDLE_REPO" \
      "Check disk health, LUKS unlock, and ${RESTIC_PASSWORD_FILE}."
    exit 1
  fi
fi

prune_bundle() {
  [ "${BUNDLE_PRUNE_ENABLED:-false}" = "true" ] || return 0
  echo "$(date -Iseconds) | bundle | prune"
  restic forget \
    --keep-daily "${BUNDLE_KEEP_DAILY:-7}" \
    --keep-weekly "${BUNDLE_KEEP_WEEKLY:-4}" \
    --keep-monthly "${BUNDLE_KEEP_MONTHLY:-6}" \
    --prune
}

# A prune is the only way to get space back, so try it before the script stops.
if ! backup_repo_space_ok; then
  prune_bundle || true
  if ! backup_repo_space_ok; then
    mail_abort \
      "the offsite disk is too full, even after a prune." \
      "Use a larger disk, or lower the backup_offsite_bundle_keep_* values."
    exit 1
  fi
fi

status=0
for tag in $BUNDLE_COPY_TAGS; do
  # restic copy succeeds when no snapshot matches, so check the source first.
  # Keep the output in a variable: "grep -q" in a pipe can fail under pipefail.
  snapshots="$(restic -r "$SOURCE_REPO" --password-file "$RESTIC_PASSWORD_FILE" \
    snapshots --tag "$tag" --json)" || snapshots=""
  if [[ "$snapshots" != *'"id"'* ]]; then
    echo "$(date -Iseconds) | bundle | ERROR: no readable snapshot with tag ${tag} in ${SOURCE_REPO}" >&2
    status=1
    continue
  fi
  echo "$(date -Iseconds) | bundle | restic copy --tag ${tag}"
  if ! restic -r "$BUNDLE_REPO" --password-file "$RESTIC_PASSWORD_FILE" \
    copy --from-repo "$SOURCE_REPO" --from-password-file "$RESTIC_PASSWORD_FILE" \
    --tag "$tag"; then
    echo "$(date -Iseconds) | bundle | ERROR: copy failed for tag ${tag}" >&2
    status=1
  fi
done

KOPIA_LIST="${BUNDLE_KOPIA_LIST:-/etc/ansible-managed/backup-offsite-kopia.paths}"
if [ -f "$KOPIA_LIST" ]; then
  while IFS= read -r kpath || [ -n "$kpath" ]; do
    case "$kpath" in
      ''|\#*) continue ;;
    esac
    if [ ! -d "$kpath" ]; then
      echo "$(date -Iseconds) | bundle | ERROR: kopia path missing: $kpath" >&2
      status=1
      continue
    fi
    echo "$(date -Iseconds) | bundle | restic backup ${kpath} (kopia)"
    if ! restic backup "$kpath" --tag kopia --tag offsite-bundle --verbose; then
      echo "$(date -Iseconds) | bundle | ERROR: kopia backup failed: $kpath" >&2
      status=1
    fi
  done < "$KOPIA_LIST"
fi

if [ "$status" -eq 0 ]; then
  prune_bundle || status=1
else
  echo "$(date -Iseconds) | bundle | prune skipped because copy/backup failed" >&2
fi

if [ "$status" -ne 0 ]; then
  backup_mail \
    "[ansible-backup-offsite-bundle] FAILED on $(hostname -s)" \
    "Offsite bundle failed on $(hostname -s) at $(date -Iseconds).
Check: journalctl -u ansible-backup-offsite-bundle.service -n 80
Bundle: $BUNDLE_REPO
Source: $SOURCE_REPO"
  exit 1
fi

echo "$(date -Iseconds) | bundle | complete at $BUNDLE_REPO"
exit 0
