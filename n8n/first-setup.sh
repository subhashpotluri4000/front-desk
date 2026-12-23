#!/bin/sh
# Runs inside the n8n container, once. A second run would wipe the logins you filled in, so it stops.
set -e
DONE="${N8N_USER_FOLDER:-/home/node}/.n8n/frontdesk-setup-done"; HERE="${1:-/frontdesk}"
if [ -f "$DONE" ]; then echo "Already set up. Nothing was changed."; exit 0; fi
n8n import:credentials --input="$HERE/credential-slots/empty-slots.json"
n8n import:workflow --separate --input="$HERE/workflows"
n8n publish:workflow --id=fdCrmSheet000001
n8n publish:workflow --id=fdWebForm0000001
touch "$DONE"
echo "Setup finished."
