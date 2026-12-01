#!/usr/bin/env bash
set -euo pipefail

# Optional two-phase execution for release.yml so archiving runs in parallel
# with desktop builds and App Store Connect upload waits for the Quality gate:
#   upload-testflight-internal.sh                       (default: archive + upload)
#   upload-testflight-internal.sh --archive-only        (archive + verify NSE, write archive_path)
#   upload-testflight-internal.sh --upload-archive PATH (export/upload an existing .xcarchive)
MODE="both"
EXISTING_ARCHIVE_PATH=""
while (( $# > 0 )); do
  case "$1" in
    --archive-only)
      MODE="archive"
      shift
      ;;
    --upload-archive)
      if (( $# < 2 )) || [[ -z "$2" ]]; then
        echo "--upload-archive requires a path to an .xcarchive." >&2
        exit 2
      fi
      MODE="upload"
      EXISTING_ARCHIVE_PATH="$2"
      shift 2
      ;;
    *)
      echo "Unexpected argument: $1" >&2
      exit 2
      ;;
  esac
done

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PROJECT_DIR="$(cd "$SCRIPT_DIR/.." && pwd)"

SCHEME="${SYNARA_IOS_SCHEME:-Synara}"
CONFIGURATION="${SYNARA_IOS_CONFIGURATION:-Release}"
TEAM_ID="${SYNARA_IOS_TEAM_ID:-}"
BUNDLE_ID="${SYNARA_IOS_BUNDLE_ID:-com.whylandcreative.synara}"
PROVISIONING_PROFILE="${SYNARA_IOS_PROVISIONING_PROFILE:-}"
NOTIFICATION_SERVICE_BUNDLE_ID="${SYNARA_IOS_NOTIFICATION_SERVICE_BUNDLE_ID:-${BUNDLE_ID}.NotificationService}"
NOTIFICATION_SERVICE_PROVISIONING_PROFILE="${SYNARA_IOS_NOTIFICATION_SERVICE_PROVISIONING_PROFILE:-}"
PUSH_GATEWAY_URL="${SYNARA_PUSH_GATEWAY_URL:-}"
ARCHIVE_ROOT="${SYNARA_IOS_ARCHIVE_ROOT:-/tmp}"
DIAGNOSTICS_DIR="${SYNARA_IOS_DIAGNOSTICS_DIR:-${RUNNER_TEMP:-$ARCHIVE_ROOT}/synara-ios-testflight-diagnostics}"
source "$SCRIPT_DIR/lib/xcode-cache.sh"
source "$SCRIPT_DIR/lib/klipy-api-key.sh"
NOTIFICATION_SERVICE_ARCHIVE_CHECKER="${SYNARA_IOS_NOTIFICATION_ARCHIVE_CHECKER:-$SCRIPT_DIR/check-notification-service-archive.sh}"

require_env() {
  local name="$1"
  local value="$2"
  if [[ -z "$value" ]]; then
    echo "Set ${name} before running the TestFlight upload script." >&2
    exit 1
  fi
}

require_env "SYNARA_IOS_TEAM_ID" "$TEAM_ID"
require_env "SYNARA_IOS_PROVISIONING_PROFILE" "$PROVISIONING_PROFILE"
require_env \
  "SYNARA_IOS_NOTIFICATION_SERVICE_PROVISIONING_PROFILE" \
  "$NOTIFICATION_SERVICE_PROVISIONING_PROFILE"
require_env "SYNARA_PUSH_GATEWAY_URL" "$PUSH_GATEWAY_URL"

# The Klipy key reaches the archive through an ignored xcconfig include, never
# a command-line build setting, so it stays out of the archive log artifact.
if [[ "$MODE" != "upload" ]]; then
  if ! synara_write_klipy_api_key "$PROJECT_DIR" replace; then
    echo "Set SYNARA_KLIPY_API_KEY to the Klipy API key, or leave it unset to build without GIF search." >&2
    exit 1
  fi
  trap 'synara_remove_klipy_api_key "$PROJECT_DIR"' EXIT
  if [[ -z "$(synara_validated_klipy_api_key)" ]]; then
    echo "::warning::SYNARA_KLIPY_API_KEY is not set; this build will not offer GIF search."
  fi
fi

TESTFLIGHT_INTERNAL_ONLY="${SYNARA_TESTFLIGHT_INTERNAL_ONLY:-true}"
if [[ "$TESTFLIGHT_INTERNAL_ONLY" != "true" && "$TESTFLIGHT_INTERNAL_ONLY" != "false" ]]; then
  echo "SYNARA_TESTFLIGHT_INTERNAL_ONLY must be 'true' or 'false'." >&2
  exit 1
fi

is_nonneg_int() {
  [[ "$1" =~ ^[0-9]+$ ]]
}

# Extra export attempts after the first failure. Archive is never retried.
EXPORT_RETRIES="${SYNARA_TESTFLIGHT_EXPORT_RETRIES:-2}"
EXPORT_RETRY_SECONDS="${SYNARA_TESTFLIGHT_EXPORT_RETRY_SECONDS:-15}"
if ! is_nonneg_int "$EXPORT_RETRIES"; then
  echo "SYNARA_TESTFLIGHT_EXPORT_RETRIES must be a non-negative integer." >&2
  exit 1
fi
if ! is_nonneg_int "$EXPORT_RETRY_SECONDS"; then
  echo "SYNARA_TESTFLIGHT_EXPORT_RETRY_SECONDS must be a non-negative integer." >&2
  exit 1
fi
EXPORT_MAX_ATTEMPTS=$((EXPORT_RETRIES + 1))
synara_configure_xcode_cache "$PROJECT_DIR"
PACKAGE_CACHE_PATH="${SYNARA_IOS_PACKAGE_CACHE_PATH:-$PACKAGE_CACHE_PATH}"
CLONED_SOURCE_PACKAGES_DIR_PATH="${SYNARA_IOS_CLONED_SOURCE_PACKAGES_DIR_PATH:-$CLONED_SOURCE_PACKAGES_DIR_PATH}"
DERIVED_DATA_PATH="${SYNARA_IOS_DERIVED_DATA_PATH:-$SYNARA_XCODE_DERIVED_DATA_ROOT/signed-release}"
synara_xcode_package_args "$PROJECT_DIR"
xcode_auth_args=()
has_xcode_auth_args=0
if [[ -n "${SYNARA_ASC_KEY_PATH:-}" || -n "${SYNARA_ASC_KEY_ID:-}" || -n "${SYNARA_ASC_ISSUER_ID:-}" ]]; then
  if [[ -z "${SYNARA_ASC_KEY_PATH:-}" || -z "${SYNARA_ASC_KEY_ID:-}" || -z "${SYNARA_ASC_ISSUER_ID:-}" ]]; then
    echo "Set SYNARA_ASC_KEY_PATH, SYNARA_ASC_KEY_ID, and SYNARA_ASC_ISSUER_ID together." >&2
    exit 1
  fi
  xcode_auth_args=(
    -authenticationKeyPath "$SYNARA_ASC_KEY_PATH"
    -authenticationKeyID "$SYNARA_ASC_KEY_ID"
    -authenticationKeyIssuerID "$SYNARA_ASC_ISSUER_ID"
  )
  has_xcode_auth_args=1
fi

run_xcodebuild() {
  if [[ "$has_xcode_auth_args" == "1" ]]; then
    xcodebuild "$@" "${xcode_auth_args[@]}"
    return
  fi
  xcodebuild "$@"
}

run_project_xcodebuild() {
  run_xcodebuild "$@" -derivedDataPath "$DERIVED_DATA_PATH" \
    "${SYNARA_XCODE_PACKAGE_ARGS[@]}" ${SYNARA_XCODE_COMPILATION_ARGS[@]+"${SYNARA_XCODE_COMPILATION_ARGS[@]}"}
}

read_build_setting() {
  local key="$1"
  awk -F '= ' -v setting="$key" '$1 ~ setting"[[:space:]]*$" { print $2; exit }'
}

is_transient_export_failure() {
  local log_file="$1"
  grep -Eqi \
    'Account credentials have expired|reauthenticationNotSupported|NOT_AUTHORIZED|Authentication credentials are missing or invalid|Provide a properly configured and signed bearer token' \
    "$log_file"
}

is_duplicate_build_accepted() {
  local log_file="$1"
  grep -Eqi \
    'Redundant Binary Upload|already exists a binary|already been uploaded|ITMS-4230' \
    "$log_file"
}

copy_export_distribution_logs() {
  local log_file="$1"
  local distribution_log_path
  distribution_log_path="$(
    sed -nE 's/.*Created bundle at path "([^"]+\.xcdistributionlogs)".*/\1/p' \
      "$log_file" | tail -n 1
  )"
  if [[ -n "$distribution_log_path" && -d "$distribution_log_path" ]]; then
    cp -R "$distribution_log_path" "$DIAGNOSTICS_DIR/$(basename "$distribution_log_path")"
  fi
}

if [[ "$MODE" == "upload" ]]; then
  archive_path="$EXISTING_ARCHIVE_PATH"
  if [[ ! -d "$archive_path" ]]; then
    echo "Archive not found at ${archive_path}." >&2
    exit 1
  fi
  marketing_version="${SYNARA_IOS_MARKETING_VERSION:-}"
  build_number="${SYNARA_IOS_BUILD_NUMBER:-}"
  if [[ -z "$marketing_version" || -z "$build_number" ]]; then
    build_settings="$(
      run_project_xcodebuild \
        -project "$PROJECT_DIR/Synara.xcodeproj" \
        -scheme "$SCHEME" \
        -configuration "$CONFIGURATION" \
        -destination "generic/platform=iOS" \
        DEVELOPMENT_TEAM="$TEAM_ID" \
        SYNARA_IOS_PROVISIONING_PROFILE="$PROVISIONING_PROFILE" \
        SYNARA_IOS_NOTIFICATION_SERVICE_PROVISIONING_PROFILE="$NOTIFICATION_SERVICE_PROVISIONING_PROFILE" \
        SYNARA_PUSH_GATEWAY_URL="$PUSH_GATEWAY_URL" \
        -showBuildSettings
    )"
    marketing_version="${marketing_version:-$(printf "%s" "$build_settings" | read_build_setting MARKETING_VERSION)}"
    build_number="${build_number:-$(printf "%s" "$build_settings" | read_build_setting CURRENT_PROJECT_VERSION)}"
  fi
else
  build_settings="$(
    run_project_xcodebuild \
      -project "$PROJECT_DIR/Synara.xcodeproj" \
      -scheme "$SCHEME" \
      -configuration "$CONFIGURATION" \
      -destination "generic/platform=iOS" \
      DEVELOPMENT_TEAM="$TEAM_ID" \
      SYNARA_IOS_PROVISIONING_PROFILE="$PROVISIONING_PROFILE" \
      SYNARA_IOS_NOTIFICATION_SERVICE_PROVISIONING_PROFILE="$NOTIFICATION_SERVICE_PROVISIONING_PROFILE" \
      SYNARA_PUSH_GATEWAY_URL="$PUSH_GATEWAY_URL" \
      -showBuildSettings
  )"
  marketing_version="$(printf "%s" "$build_settings" | read_build_setting MARKETING_VERSION)"
  build_number="$(printf "%s" "$build_settings" | read_build_setting CURRENT_PROJECT_VERSION)"
  archive_path="$ARCHIVE_ROOT/Synara-${marketing_version}-${build_number}.xcarchive"
fi

if [[ -z "$marketing_version" || -z "$build_number" ]]; then
  echo "Unable to resolve MARKETING_VERSION or CURRENT_PROJECT_VERSION from Xcode build settings." >&2
  exit 1
fi

export_path="$ARCHIVE_ROOT/Synara-${marketing_version}-${build_number}-export"
export_options="$(mktemp "${TMPDIR:-/tmp}/synara-export-options.XXXXXX.plist")"
notification_service_profile_entry=""
mkdir -p "$DIAGNOSTICS_DIR"

if [[ -n "${GITHUB_OUTPUT:-}" && "$MODE" != "upload" ]]; then
  printf 'marketing_version=%s\n' "$marketing_version" >> "$GITHUB_OUTPUT"
  printf 'build_number=%s\n' "$build_number" >> "$GITHUB_OUTPUT"
  printf 'archive_path=%s\n' "$archive_path" >> "$GITHUB_OUTPUT"
fi

if [[ -n "$NOTIFICATION_SERVICE_PROVISIONING_PROFILE" ]]; then
  notification_service_profile_entry="
		<key>${NOTIFICATION_SERVICE_BUNDLE_ID}</key>
		<string>${NOTIFICATION_SERVICE_PROVISIONING_PROFILE}</string>"
fi

cleanup() {
  rm -f "$export_options"
  if [[ "$MODE" != "upload" ]]; then
    synara_remove_klipy_api_key "$PROJECT_DIR"
  fi
}
trap cleanup EXIT

if [[ "$MODE" != "upload" ]]; then
  echo "Archiving Synara ${marketing_version} (${build_number}) to ${archive_path}"
  set +e
  run_project_xcodebuild \
    -project "$PROJECT_DIR/Synara.xcodeproj" \
    -scheme "$SCHEME" \
    -configuration "$CONFIGURATION" \
    -destination "generic/platform=iOS" \
    -archivePath "$archive_path" \
    -showBuildTimingSummary \
    DEVELOPMENT_TEAM="$TEAM_ID" \
    SYNARA_IOS_PROVISIONING_PROFILE="$PROVISIONING_PROFILE" \
    SYNARA_IOS_NOTIFICATION_SERVICE_PROVISIONING_PROFILE="$NOTIFICATION_SERVICE_PROVISIONING_PROFILE" \
    SYNARA_PUSH_GATEWAY_URL="$PUSH_GATEWAY_URL" \
    archive \
    -allowProvisioningUpdates \
    2>&1 | tee "$DIAGNOSTICS_DIR/xcodebuild-archive.log"
  archive_status="${PIPESTATUS[0]}"
  set -e
  if [[ "$archive_status" -ne 0 ]]; then
    exit "$archive_status"
  fi

  "$NOTIFICATION_SERVICE_ARCHIVE_CHECKER" \
    "$archive_path" \
    "$DIAGNOSTICS_DIR"

  if [[ "$MODE" == "archive" ]]; then
    echo "Archive verified at ${archive_path}; skipping upload (--archive-only)."
    exit 0
  fi
fi

cat > "$export_options" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
	<key>destination</key>
	<string>upload</string>
	<key>manageAppVersionAndBuildNumber</key>
	<false/>
	<key>method</key>
	<string>app-store-connect</string>
	<key>provisioningProfiles</key>
	<dict>
		<key>${BUNDLE_ID}</key>
		<string>${PROVISIONING_PROFILE}</string>${notification_service_profile_entry}
	</dict>
	<key>signingStyle</key>
	<string>manual</string>
	<key>teamID</key>
	<string>${TEAM_ID}</string>
	<key>testFlightInternalTestingOnly</key>
	<${TESTFLIGHT_INTERNAL_ONLY}/>
	<key>uploadSymbols</key>
	<true/>
</dict>
</plist>
PLIST

export_status=1
export_attempt=1
while (( export_attempt <= EXPORT_MAX_ATTEMPTS )); do
  attempt_log="$DIAGNOSTICS_DIR/xcodebuild-export.log"
  if (( export_attempt > 1 )); then
    attempt_log="$DIAGNOSTICS_DIR/xcodebuild-export-attempt-${export_attempt}.log"
    echo "Retrying App Store Connect export (attempt ${export_attempt}/${EXPORT_MAX_ATTEMPTS}) after transient auth failure."
    sleep "$EXPORT_RETRY_SECONDS"
  else
    echo "Uploading Synara ${marketing_version} (${build_number}) to App Store Connect"
  fi

  set +e
  run_xcodebuild \
    -exportArchive \
    -archivePath "$archive_path" \
    -exportOptionsPlist "$export_options" \
    -exportPath "$export_path" \
    -allowProvisioningUpdates \
    2>&1 | tee "$attempt_log"
  export_status="${PIPESTATUS[0]}"
  set -e

  if (( export_attempt > 1 )); then
    cp "$attempt_log" "$DIAGNOSTICS_DIR/xcodebuild-export.log"
  fi
  copy_export_distribution_logs "$attempt_log"

  if [[ "$export_status" -eq 0 ]]; then
    break
  fi
  if is_duplicate_build_accepted "$attempt_log"; then
    echo "App Store Connect already has this build; treating export as success."
    export_status=0
    break
  fi
  if (( export_attempt < EXPORT_MAX_ATTEMPTS )) && is_transient_export_failure "$attempt_log"; then
    export_attempt=$((export_attempt + 1))
    continue
  fi
  exit "$export_status"
done

echo "Upload transport complete. App Store Connect processing must still be verified."
