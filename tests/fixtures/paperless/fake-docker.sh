#!/usr/bin/env bash
# Stands in for docker in scripts/test-paperless-drain.sh.
echo "$*" >>"${CALLS}"
case "$*" in
  *"llen celery"*) echo "${QUEUE}" ;;
  *"hlen unacked"*) echo 0 ;;
  *"inspect active"*) echo "- empty -" ;;
  *"-d /run/service/svc-worker"*) [[ "${FAIL_STOP}" != worker ]] ;;
esac
