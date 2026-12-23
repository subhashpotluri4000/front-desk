#!/bin/sh
# Booking check. Keeps the sheet you chose. Safe to run twice.
set -e
HERE="${1:-/frontdesk}"; T=$(mktemp -d)
n8n export:workflow --id=fdCrmSheet000001 --output="$T/crm.json"
node "$HERE/patch-inbox.cjs" "$T/crm.json" "$HERE/workflows/fdInbox000000001.json" "$T/inbox.json"
n8n import:workflow --input="$T/inbox.json"
n8n import:workflow --input="$HERE/workflows/fdBrain0000001.json"
n8n publish:workflow --id=fdInbox000000001
n8n publish:workflow --id=fdBrain0000001
sh "$HERE/export.sh" "$HERE"
rm -rf "$T"
echo "Booking check added."
