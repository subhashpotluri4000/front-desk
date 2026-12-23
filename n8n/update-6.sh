#!/bin/sh
# Daily summary. Safe to run twice.
set -e
HERE="${1:-/frontdesk}"
n8n import:workflow --input="$HERE/workflows/fdSummary0000001.json"
n8n import:workflow --input="$HERE/workflows/fdGmailIn0000001.json"
n8n publish:workflow --id=fdSummary0000001
n8n publish:workflow --id=fdGmailIn0000001
echo "Daily summary added."
