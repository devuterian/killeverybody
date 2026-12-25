#!/bin/sh
# SPM Sparkle을 앱 번들 Contents/Frameworks에 둔다.
set -euo pipefail

APP="${TARGET_BUILD_DIR}/${WRAPPER_NAME}"

if [ ! -d "${APP}" ]; then
  echo "::error::앱 번들이 아직 없습니다: ${APP}" >&2
  exit 1
fi

DEST="${APP}/Contents/Frameworks"

mkdir -p "${DEST}"

# Use only the active configuration, never another app's embedded copy.
SRC=""
for base in "${BUILT_PRODUCTS_DIR}" "${CONFIGURATION_BUILD_DIR}" "${TARGET_BUILD_DIR}"; do
  for d in "${base}/PackageFrameworks/Sparkle.framework" "${base}/Sparkle.framework" "${base}/PackageFrameworks/"Sparkle_*.framework; do
    if [ -f "${d}/Sparkle" ]; then
      SRC="${d}"
      break 2
    fi
  done
done

if [ -z "${SRC}" ]; then
  echo "::error::Sparkle.framework를 찾지 못했습니다." >&2
  echo "BUILD_DIR=${BUILD_DIR:-}" >&2
  echo "BUILT_PRODUCTS_DIR=${BUILT_PRODUCTS_DIR}" >&2
  echo "TARGET_BUILD_DIR=${TARGET_BUILD_DIR:-}" >&2
  echo "CONFIGURATION=${CONFIGURATION:-}" >&2
  for base in "${BUILT_PRODUCTS_DIR}" "${CONFIGURATION_BUILD_DIR}"; do
    echo "--- ls ${base} ---" >&2
    ls -la "${base}" 2>&1 >&2 || true
    echo "--- ls ${base}/PackageFrameworks ---" >&2
    ls -la "${base}/PackageFrameworks" 2>&1 >&2 || true
  done
  exit 1
fi

# Check content even if an incremental build preserves sizes and timestamps.
/usr/bin/rsync -a --checksum --delete "${SRC}/" "${DEST}/Sparkle.framework/"

if [ "${CODE_SIGNING_ALLOWED:-YES}" != "NO" ] && [ -n "${EXPANDED_CODE_SIGN_IDENTITY:-}" ]; then
  /usr/bin/codesign --force --sign "${EXPANDED_CODE_SIGN_IDENTITY}" "${DEST}/Sparkle.framework"
fi

echo "Embedded Sparkle.framework from ${SRC}"
