#!/bin/sh
# Follow-ups, retries and invoice reading. Keeps the sheet you chose. Safe to run twice.
set -e
HERE="${1:-/frontdesk}"; T=$(mktemp -d)
n8n export:workflow --id=fdCrmSheet000001 --output="$T/crm.json"
node "$HERE/patch-invoice.cjs" "$T/crm.json" "$HERE/workflows/fdInvoice0000001.json" "$T/invoice.json"
n8n import:workflow --input="$T/invoice.json"
n8n publish:workflow --id=fdInvoice0000001
n8n import:workflow --input="$HERE/workflows/fdRetry000000001.json"
n8n import:workflow --input="$HERE/workflows/fdGmailIn0000001.json"
n8n publish:workflow --id=fdRetry000000001
n8n publish:workflow --id=fdGmailIn0000001
rm -rf "$T"
echo "Phase 3 finished."
