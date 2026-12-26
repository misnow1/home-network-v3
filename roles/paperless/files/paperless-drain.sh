#!/usr/bin/env bash
# Stop Paperless from taking new work, finish the task queue, then stop the worker.
# On any failure the services start again, and no data has changed.
# Usage: paperless-drain.sh <compose project directory>
set -euo pipefail

cd "$1"

IDLE_SECONDS="${IDLE_SECONDS:-2100}"
drained=0

service() {
  local name="$1"
  shift
  docker compose exec -T webserver /command/s6-svc "$@" "/run/service/svc-${name}"
}

cache() {
  docker compose exec -T broker redis-cli "$@"
}

idle() {
  local queued unacked active
  queued="$(cache llen celery)"
  unacked="$(cache hlen unacked)"
  [[ "${queued}" == 0 && "${unacked}" == 0 ]] || return 1
  active="$(docker compose exec -T --workdir /usr/src/paperless/src webserver \
    celery --app paperless inspect active)"
  grep -q -- '- empty -' <<<"${active}"
}

resume() {
  local name
  [[ "${drained}" -eq 1 ]] && return
  echo "Drain failed. Starting the services again." >&2
  for name in worker consumer scheduler webserver; do
    service "${name}" -u || echo "Could not start svc-${name}" >&2
  done
}

main() {
  local name deadline
  trap resume EXIT
  for name in consumer scheduler webserver; do
    service "${name}" -wD -T 120000 -d
  done

  deadline=$((SECONDS + IDLE_SECONDS))
  until idle; do
    ((SECONDS < deadline)) || {
      echo "Tasks still run after ${IDLE_SECONDS} seconds" >&2
      exit 1
    }
    sleep 10
  done

  # SIGTERM makes Celery finish its current task before it exits.
  service worker -wD -T $((IDLE_SECONDS * 1000)) -d
  [[ "$(cache llen celery)" == 0 ]] || {
    echo "A task arrived while the worker stopped" >&2
    exit 1
  }
  drained=1
}

main
