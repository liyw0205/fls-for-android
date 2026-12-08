#!/usr/bin/env bash
set -euo pipefail

required=${FLS_RELEASE_SIGNING_REQUIRED:-false}
if [[ "$required" != true && "$required" != false ]]; then
  printf 'FLS_RELEASE_SIGNING_REQUIRED must be true or false.\n' >&2
  exit 1
fi

configured=0
for name in ANDROID_KEYSTORE_BASE64 ANDROID_KEYSTORE_PASSWORD ANDROID_KEY_ALIAS ANDROID_KEY_PASSWORD; do
  if [[ -n "${!name:-}" ]]; then
    configured=$((configured + 1))
  fi
done

if [[ "$configured" == 0 && "$required" == false ]]; then
  printf 'enabled=false\n' >> "${GITHUB_OUTPUT:?GITHUB_OUTPUT is required}"
  printf 'Release signing is not configured; building a development APK.\n'
  exit 0
fi
if [[ "$configured" != 4 ]]; then
  printf 'Complete release signing configuration is required.\n' >&2
  exit 1
fi

: "${RUNNER_TEMP:?RUNNER_TEMP is required}"
: "${GITHUB_OUTPUT:?GITHUB_OUTPUT is required}"
if [[ "$RUNNER_TEMP" == *$'\n'* || "$RUNNER_TEMP" == *$'\r'* ]]; then
  printf 'Invalid runner temporary directory.\n' >&2
  exit 1
fi

umask 077
store_file=$(mktemp "$RUNNER_TEMP/fls-release-signing.XXXXXX")
trap 'rm -f -- "$store_file"' ERR
if ! printf '%s' "$ANDROID_KEYSTORE_BASE64" | base64 --decode > "$store_file" 2>/dev/null; then
  rm -f -- "$store_file"
  printf 'Unable to decode the configured signing store.\n' >&2
  exit 1
fi
if [[ ! -s "$store_file" ]]; then
  rm -f -- "$store_file"
  printf 'The configured signing store is empty.\n' >&2
  exit 1
fi
printf 'enabled=true\nstore_file=%s\n' "$store_file" >> "$GITHUB_OUTPUT"
printf 'Release signing material prepared in the runner temporary directory.\n'
