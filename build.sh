#!/bin/sh
#
# Build script to generate Magisk / KernelSU / APatch installable ZIP
#

VERSION=$(grep '^version=' module.prop | cut -d= -f2)
OUTPUT_NAME="Xiaomi-Surge-MCA-Bypass-${VERSION}.zip"

rm -f "$OUTPUT_NAME"

zip -r9 "$OUTPUT_NAME" \
    module.prop \
    customize.sh \
    service.sh \
    config \
    scripts \
    system \
    webroot \
    -x "*.git*" "*build.sh*" "*.DS_Store*"

echo "[✓] Built package: $OUTPUT_NAME"
ls -lh "$OUTPUT_NAME"
