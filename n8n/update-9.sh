#!/bin/sh
# WhatsApp replies. Keeps your sheet choice, never overwrites your token. Safe to run twice.
set -e
HERE="${1:-/frontdesk}"; T=$(mktemp -d); DONE="${N8N_USER_FOLDER:-/home/node}/.n8n/frontdesk-whatsapp-slot"
if [ ! -f "$DONE" ]; then n8n import:credentials --input="$HERE/credential-slots/whatsapp-slot.json"; touch "$DONE"; fi
n8n export:workflow --id=fdInbox000000001 --output="$T/inbox.json"
node "$HERE/patch-whatsapp.cjs" "$T/inbox.json" "$T/patched.json"
n8n import:workflow --input="$T/patched.json"
n8n import:workflow --input="$HERE/workflows/fdWhatsApp000001.json"
n8n publish:workflow --id=fdInbox000000001
n8n publish:workflow --id=fdWhatsApp000001
n8n export:workflow --id=fdGmailIn0000001 --output="$T/gmail.json"
node "$HERE/patch-batch.cjs" "$T/gmail.json" "$T/gmail-patched.json"
n8n import:workflow --input="$T/gmail-patched.json"
n8n publish:workflow --id=fdGmailIn0000001
rm -rf "$T"
echo "WhatsApp added."
