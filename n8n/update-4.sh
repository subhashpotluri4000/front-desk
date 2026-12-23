#!/bin/sh
# The front desk ignores its own replies when they land back in the inbox. Safe to run twice.
set -e
HERE="${1:-/frontdesk}"
n8n import:workflow --input="$HERE/workflows/fdGmailIn0000001.json"
n8n publish:workflow --id=fdGmailIn0000001
echo "Update added."
