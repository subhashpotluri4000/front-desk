#!/bin/sh
set -e
HERE="${1:-/frontdesk}"; T=$(mktemp -d)
n8n export:workflow --all --separate --output="$T"
node "$HERE/clean-export.cjs" "$T" "$HERE/workflows"
rm -rf "$T"
