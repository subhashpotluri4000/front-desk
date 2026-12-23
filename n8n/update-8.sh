#!/bin/sh
# Test runner and monitoring page. Safe to run twice.
set -e
HERE="${1:-/frontdesk}"; T=$(mktemp -d)
n8n export:workflow --id=fdBrain0000001 --output="$T/brain.json"
node "$HERE/make-eval.cjs" "$T/brain.json" "$HERE/evals/cases.json" "$T/eval.json"
n8n import:workflow --input="$T/eval.json"
n8n import:workflow --input="$HERE/workflows/fdMonitor0000001.json"
n8n publish:workflow --id=fdMonitor0000001
rm -rf "$T"
echo "Monitoring added."
