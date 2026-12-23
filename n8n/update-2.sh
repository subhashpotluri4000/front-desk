#!/bin/sh
# Backup AI model + one CRM row per person. Safe to run twice.
set -e
HERE="${1:-/frontdesk}"; T=$(mktemp -d)
n8n export:workflow --id=fdCrmSheet000001 --output="$T/current.json"
node "$HERE/patch-crm.cjs" "$T/current.json" "$T/crm.json"
n8n import:workflow --input="$T/crm.json"
n8n import:workflow --input="$HERE/workflows/fdBrain0000001.json"
for id in fdCrmSheet000001 fdBrain0000001 fdWebForm0000001 fdGmailIn0000001; do n8n publish:workflow --id=$id; done
sh "$HERE/export.sh" "$HERE"
rm -rf "$T"
echo "Update added and workflows saved to the folder."
