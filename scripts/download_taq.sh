#!/usr/bin/env bash
set -euo pipefail

OUT_DIR="./data"
BASE_URL="https://ftp.nyse.com/Historical%20Data%20Samples/DAILY%20TAQ"

TRADE_FILE="EQY_US_ALL_TRADE_20260702.gz"
QUOTE_FILE="EQY_US_ALL_NBBO_20260702.gz"

mkdir -p "$OUT_DIR"

for FILE in "$TRADE_FILE" "$QUOTE_FILE"; do
  DEST="${OUT_DIR}/${FILE}"
  echo "Downloading ${FILE}..."
  curl -fL --progress-bar "${BASE_URL}/${FILE}" -o "$DEST"
  echo "Verifying ${FILE}..."
  gzip -t "$DEST"
  echo "First 3 lines of ${FILE}:"
  zcat "$DEST" | head -n 3
  echo "----------------------------------------"
done
