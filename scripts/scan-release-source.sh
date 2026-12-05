#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$ROOT_DIR"

failures=0

check_absent() {
  local label="$1"
  local pattern="$2"
  shift 2
  local matches
  matches="$(grep -rnE --exclude-dir=.git --exclude-dir=.build --exclude-dir=build --exclude-dir=DerivedData --exclude="scan-release-source.sh" "$pattern" "$@" 2>/dev/null || true)"
  if [ -n "$matches" ]; then
    echo "[FAIL] $label:"
    echo "$matches"
    failures=$((failures + 1))
  fi
}

# 1. No private keys, APNs .p8 files, or embedded credentials
if find . -maxdepth 4 \( -name '*.p8' -o -name '*.p12' -o -name '*.mobileprovision' -o -name 'Local.xcconfig' \) -not -path './.git/*' | grep -q .; then
  echo "[FAIL] Forbidden credential or signing artifact found in working tree"
  failures=$((failures + 1))
fi

check_absent "PEM private key material" "BEGIN (EC |RSA |OPENSSH |)PRIVATE KEY" .
check_absent "Raw DingTalk or APNs secret assignment" "(DINGTALK_(IOS|MOBILE)_CLIENT_SECRET|APNS_PRIVATE_KEY|AUTH_SECRET)[[:space:]]*[:=][[:space:]]*[\"']?[A-Za-z0-9+/=_-]{12,}" .
check_absent "Hardcoded Apple Team ID in ExportOptions" "<key>teamID</key>" Config/ExportOptions-TestFlight.plist

# 2. Enforce iOS security & architectural invariants
check_absent "Forbidden Keychain Sharing in Widget Extension" "keychain-access-groups" Widgets/WeShirtWidgets.entitlements
check_absent "Forbidden web/Safari fallback in DingTalk auth" "ASWebAuthenticationSession|SFSafariViewController|WKWebView" App/Platform/DingTalk

# 3. Verify ITSAppUsesNonExemptEncryption = false in App/Info.plist
if ! plutil -extract ITSAppUsesNonExemptEncryption raw App/Info.plist 2>/dev/null | grep -qx "false"; then
  echo "[FAIL] App/Info.plist must declare ITSAppUsesNonExemptEncryption = false"
  failures=$((failures + 1))
fi

if [ "$failures" -gt 0 ]; then
  echo "SECRET SCAN FAILED ($failures issue(s))"
  exit 1
fi

echo "SECRET SCAN PASSED"
