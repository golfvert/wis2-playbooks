#!/usr/bin/env bash
# ./deploy.sh <host|group> [service...]   e.g. ./deploy.sh test-node-3 emqx traefik
set -euo pipefail
[ $# -ge 1 ] || { echo "usage: $0 <host|group> [service...]" >&2; exit 1; }
target=$1; shift
args=(--limit "$target")
if [ $# -gt 0 ]; then args+=(--tags "$(IFS=,; echo "$*")"); fi
exec ansible-playbook "$(dirname "$0")/site.yml" "${args[@]}"
