#!/usr/bin/env zsh
set -euo pipefail

PROJECT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
APP_NAME="DefaultAppsManager"
SOURCE_APP="$PROJECT_DIR/dist/${APP_NAME}.app"
TARGET_DIR="/Applications"

while [[ $# -gt 0 ]]; do
  case "$1" in
    --source)
      SOURCE_APP="$2"
      shift 2
      ;;
    --target-dir)
      TARGET_DIR="$2"
      shift 2
      ;;
    -h|--help)
      echo "Usage: ./scripts/install_app.sh [--source <path/to/app>] [--target-dir <dir>]"
      echo "Validates the new .app bundle before safely replacing the installed copy with automatic rollback on failure."
      exit 0
      ;;
    *)
      echo "Unknown option: $1" >&2
      exit 1
      ;;
  esac
done

validate_bundle() {
  local bundle_path="$1"
  if [[ ! -d "$bundle_path" ]]; then
    echo "Validation failed: bundle directory missing at $bundle_path" >&2
    return 1
  fi
  if [[ ! -x "$bundle_path/Contents/MacOS/${APP_NAME}" ]]; then
    echo "Validation failed: executable missing at $bundle_path/Contents/MacOS/${APP_NAME}" >&2
    return 1
  fi
  if [[ ! -f "$bundle_path/Contents/Info.plist" ]]; then
    echo "Validation failed: Info.plist missing at $bundle_path" >&2
    return 1
  fi
  plutil -lint "$bundle_path/Contents/Info.plist" >/dev/null
  codesign --verify --deep --strict "$bundle_path"
}

echo "==> Pre-install validation of ${SOURCE_APP}..."
validate_bundle "$SOURCE_APP"

mkdir -p "$TARGET_DIR"
INSTALL_APP_DIR="${TARGET_DIR}/${APP_NAME}.app"
STAGING_APP_DIR="${TARGET_DIR}/.${APP_NAME}.staging.$$.app"
BACKUP_APP_DIR="${TARGET_DIR}/.${APP_NAME}.backup.$$.app"
HAD_EXISTING=0
REPLACED=0

cleanup_on_failure() {
  local exit_code=$?
  if [[ $exit_code -ne 0 ]]; then
    echo "==> Installation failed (exit $exit_code); rolling back..." >&2
    rm -rf "$STAGING_APP_DIR"
    if [[ "$REPLACED" -eq 1 ]]; then
      rm -rf "$INSTALL_APP_DIR"
      if [[ "$HAD_EXISTING" -eq 1 && -d "$BACKUP_APP_DIR" ]]; then
        mv "$BACKUP_APP_DIR" "$INSTALL_APP_DIR"
        echo "==> Restored previous version at ${INSTALL_APP_DIR}" >&2
      fi
    elif [[ "$HAD_EXISTING" -eq 1 && -d "$BACKUP_APP_DIR" && ! -d "$INSTALL_APP_DIR" ]]; then
      mv "$BACKUP_APP_DIR" "$INSTALL_APP_DIR"
      echo "==> Restored previous version at ${INSTALL_APP_DIR}" >&2
    fi
  else
    rm -rf "$STAGING_APP_DIR" "$BACKUP_APP_DIR"
  fi
}
trap cleanup_on_failure EXIT

# Only quit running installed app when explicitly installing to /Applications
if [[ "$TARGET_DIR" == "/Applications" ]]; then
  osascript -e 'tell application "DefaultAppsManager" to quit' >/dev/null 2>&1 || true
  sleep 0.3
fi

echo "==> Staging new bundle..."
if [[ "${SIMULATE_INSTALL_COPY_FAILURE:-0}" == "1" ]]; then
  echo "Simulated copy failure!" >&2
  exit 1
fi
ditto "$SOURCE_APP" "$STAGING_APP_DIR"
xattr -cr "$STAGING_APP_DIR" >/dev/null 2>&1 || true

echo "==> Validating staged bundle..."
if [[ "${SIMULATE_INSTALL_VERIFY_FAILURE:-0}" == "1" ]]; then
  echo "Simulated post-copy verification failure!" >&2
  exit 1
fi
validate_bundle "$STAGING_APP_DIR"

echo "==> Replacing ${INSTALL_APP_DIR}..."
if [[ -d "$INSTALL_APP_DIR" ]]; then
  HAD_EXISTING=1
  mv "$INSTALL_APP_DIR" "$BACKUP_APP_DIR"
fi

if [[ "${SIMULATE_INSTALL_SWAP_FAILURE:-0}" == "1" ]]; then
  echo "Simulated swap failure!" >&2
  exit 1
fi

mv "$STAGING_APP_DIR" "$INSTALL_APP_DIR"
REPLACED=1

echo "==> Post-install verification..."
if [[ "${SIMULATE_INSTALL_POST_VERIFY_FAILURE:-0}" == "1" ]]; then
  echo "Simulated post-install verification failure!" >&2
  exit 1
fi
validate_bundle "$INSTALL_APP_DIR"

touch "$INSTALL_APP_DIR"
if [[ "$TARGET_DIR" == "/Applications" ]]; then
  /System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister -f "$INSTALL_APP_DIR" >/dev/null 2>&1 || true
fi

echo "Done! Safely installed to ${INSTALL_APP_DIR}"
