#!/bin/sh
# Runs inside the n8n container, once. Adds Phase 2 (the AI step) without touching your sheet choice in workflow 3.
set -e
DONE="${N8N_USER_FOLDER:-/home/node}/.n8n/frontdesk-phase2-done"; HERE="${1:-/frontdesk}"
if [ -f "$DONE" ]; then echo "Phase 2 is already added. Nothing was changed."; exit 0; fi
n8n import:credentials --input="$HERE/credential-slots/phase2-slots.json"
n8n import:workflow --input="$HERE/workflows/fdBrain0000001.json"
n8n import:workflow --input="$HERE/workflows/fdWebForm0000001.json"
n8n import:workflow --input="$HERE/workflows/fdGmailIn0000001.json"
n8n publish:workflow --id=fdBrain0000001
n8n publish:workflow --id=fdWebForm0000001
n8n publish:workflow --id=fdGmailIn0000001
touch "$DONE"
echo "Phase 2 added."
