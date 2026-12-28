set -eu
export LABRIG_ALLOW_UNSUPPORTED='@ALLOW@'
if [ "${LABRIG_ALLOW_UNSUPPORTED:-0}" != "1" ]; then
  if [ -f /etc/alpine-release ]; then
    printf '[labrig] Unsupported distro detected: Alpine Linux (musl libc).\n' >&2
    printf '[labrig] Prebuilt mise tool binaries target glibc Linux. Use apk inside Alpine or set LABRIG_ALLOW_UNSUPPORTED=1.\n' >&2
    exit 2
  fi
  if [ -f /etc/NIXOS ]; then
    printf '[labrig] Unsupported distro detected: NixOS.\n' >&2
    printf '[labrig] Use nix-shell / nix profile on NixOS or set LABRIG_ALLOW_UNSUPPORTED=1.\n' >&2
    exit 2
  fi
fi
if ! command -v bash >/dev/null 2>&1; then
  printf '[labrig] ERROR: bash is required on the target playground to run labrig bootstrap.\n' >&2
  exit 1
fi
if ! command -v base64 >/dev/null 2>&1; then
  printf '[labrig] ERROR: base64 is required on the target playground to run labrig bootstrap.\n' >&2
  exit 1
fi
export LABRIG_FORCE='@FORCE@'
export LABRIG_TOOL_SPECS_B64='@SPECS@'
export LABRIG_ALIASES_B64='@ALIASES@'
_labrig_boot="$(printf '%s' '@BOOTSTRAP@' | base64 -d)" || exit 1
if [ -z "$_labrig_boot" ]; then
  printf '[labrig] ERROR: decoded labrig bootstrap script is empty.\n' >&2
  exit 1
fi
printf '%s\n' "$_labrig_boot" | bash -s
