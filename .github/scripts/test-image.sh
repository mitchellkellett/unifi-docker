#!/usr/bin/env bash
# Usage: test-image.sh <new image> <old image>
# Starts the new image on an empty volume, then on a volume created by the old image.
set -euo pipefail
NEW=$1
OLD=$2

cleanup() { docker rm -f unifitest >/dev/null 2>&1 || true; docker volume rm -f unifitest >/dev/null 2>&1 || true; }
trap cleanup EXIT

start() {
    echo "::group::$2"
    docker run -d --name unifitest -v unifitest:/unifi "$1"
    for _ in $(seq 1 60); do
        status=$(docker inspect --format='{{.State.Status}}/{{.State.Health.Status}}' unifitest)
        [ "$status" = running/healthy ] && break
        [ "${status%%/*}" = exited ] && break
        sleep 10
    done
    echo "status: $status"
    if [ "$status" != running/healthy ]; then
        docker logs unifitest 2>&1 | tail -50
        docker cp unifitest:/unifi/log/. ./unifi-log && tail -n 80 ./unifi-log/*.log
        exit 1
    fi
    # The web port answers before the application is ready, so wait for "up":true
    up=false
    for _ in $(seq 1 60); do
        reply=$(docker exec unifitest curl -sk --max-time 5 https://localhost:8443/status || true)
        case "$reply" in *'"up":true'*) up=true; break ;; esac
        sleep 5
    done
    echo "$reply"
    if [ "$up" != true ]; then
        docker cp unifitest:/unifi/log/. ./unifi-log && tail -n 80 ./unifi-log/*.log
        exit 1
    fi
    docker exec unifitest bash -c 'java -version 2>&1 | head -1; mongod --version | head -1; dpkg-query -W unifi; uname -m'
    echo "::endgroup::"
}
stop() { docker stop -t 60 unifitest >/dev/null; docker rm unifitest >/dev/null; }

cleanup
start "$NEW" "New install"
stop; docker volume rm unifitest >/dev/null
start "$OLD" "Existing install on old image"
stop
start "$NEW" "Upgrade of that install"
stop
