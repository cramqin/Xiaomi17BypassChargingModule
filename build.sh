#!/bin/sh
#
# Build script to generate Magisk / KernelSU / APatch installable ZIP
#

OUTPUT_NAME="Xiaomi-Surge-MCA-Bypass-v1.2.0.zip"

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
