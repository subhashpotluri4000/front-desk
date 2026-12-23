#!/bin/sh
# Creates the empty "Clinic calendar" login once. It never overwrites your sign-in.
set -e
HERE="${1:-/frontdesk}"; DONE="${N8N_USER_FOLDER:-/home/node}/.n8n/frontdesk-calendar-slot"
if [ ! -f "$DONE" ]; then n8n import:credentials --input="$HERE/credential-slots/calendar-slot.json"; touch "$DONE"; fi
echo "Calendar slot ready."
