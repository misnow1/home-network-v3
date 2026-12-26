#!/usr/bin/env bash
# Stands in for docker in scripts/test-paperless-drain.sh.
echo "$*" >>"${CALLS}"
case "$*" in
  *"llen celery"*) echo "${QUEUE}" ;;
  *"hlen unacked"*)
    # UNACKED_AFTER_STOP models a task that the worker did not acknowledge.
    if grep -q -- '-d /run/service/svc-worker' "${CALLS}"; then
      echo "${UNACKED_AFTER_STOP:-0}"
    else
      echo 0
    fi
    ;;
  *"inspect active"*) echo "- empty -" ;;
  *"-d /run/service/svc-worker"*) [[ "${FAIL_STOP}" != worker ]] ;;
esac
