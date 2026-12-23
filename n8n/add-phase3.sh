#!/bin/sh
# Adds the approval inbox. Safe to run twice: your passcode is created empty once and never overwritten.
set -e
HERE="${1:-/frontdesk}"; DONE="${N8N_USER_FOLDER:-/home/node}/.n8n/frontdesk-phase3-slot"
if [ ! -f "$DONE" ]; then n8n import:credentials --input="$HERE/credential-slots/phase3-slots.json"; touch "$DONE"; fi
n8n import:workflow --input="$HERE/workflows/fdInbox000000001.json"
n8n import:workflow --input="$HERE/workflows/fdGmailIn0000001.json"
n8n publish:workflow --id=fdInbox000000001
n8n publish:workflow --id=fdGmailIn0000001
sh "$HERE/export.sh" "$HERE"
echo "Approval inbox added."
