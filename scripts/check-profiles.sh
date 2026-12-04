#!/usr/bin/env bash
# check-profiles.sh - on the Mac: does each installed "ANetHi Dev <bundle id>" development profile carry what project.yml asks for?
# Read-only: decodes the profiles and prints the entitlements that matter for push (design 18 section 10.4). Prints no secret
# (a profile holds certificates' public parts, device UDIDs are not printed).
#   scripts/mac.sh sh 'bash scripts/check-profiles.sh'
set -uo pipefail
DIR="$HOME/Library/Developer/Xcode/UserData/Provisioning Profiles"
TEAM=JDE8LX3UR4
rc=0
for id in chat.anet.hi chat.anet.hi.widgets chat.anet.hi.share chat.anet.hi.notify; do
  name="ANetHi Dev $id"
  f=""; newest=""; count=0
  for p in "$DIR"/*.mobileprovision; do
    [ -f "$p" ] || continue
    x="$(security cms -D -i "$p" 2>/dev/null)"
    n="$(printf '%s' "$x" | plutil -extract Name raw -o - - 2>/dev/null)"
    [ "$n" = "$name" ] || continue
    count=$((count + 1))
    c="$(printf '%s' "$x" | plutil -extract CreationDate raw -o - - 2>/dev/null)"
    if [[ "$c" > "$newest" ]]; then newest="$c"; f="$p"; fi
  done
  if [ -z "$f" ]; then echo "MISSING  $name"; rc=1; continue; fi
  # Xcode resolves PROVISIONING_PROFILE_SPECIFIER by name; with several installed copies it may take a stale one.
  [ "$count" -gt 1 ] && echo "WARN     $name: $count installed copies (checking the newest, $newest); asc_provision.py now removes the stale ones"
  plist="$(security cms -D -i "$f" 2>/dev/null)"
  # json for arrays; a plain string (aps-environment) cannot be written as JSON by plutil, so fall back to raw
  ent() { printf '%s' "$plist" | plutil -extract "Entitlements.$1" json -o - - 2>/dev/null || printf '%s' "$plist" | plutil -extract "Entitlements.$1" raw -o - - 2>/dev/null || echo "-"; }
  exp="$(printf '%s' "$plist" | plutil -extract ExpirationDate raw -o - - 2>/dev/null)"
  devs="$(printf '%s' "$plist" | plutil -extract ProvisionedDevices raw -o - - 2>/dev/null || echo 0)"
  aps="$(ent aps-environment)"; groups="$(ent com\\.apple\\.security\\.application-groups)"; kc="$(ent keychain-access-groups)"
  echo "$name  (expires $exp, devices $devs)"
  echo "   aps-environment     $aps"
  echo "   application-groups  $groups"
  echo "   keychain-groups     $kc"
  case "$id" in
    chat.anet.hi) [[ "$aps" == *development* ]] || { echo "   FAIL: no aps-environment development (Push Notifications not on the App ID when the profile was made)"; rc=1; } ;;
  esac
  [[ "$groups" == *group.chat.anet.hi* ]] || { echo "   FAIL: App Group group.chat.anet.hi not in the profile"; rc=1; }
  if [ "$id" = chat.anet.hi ] || [ "$id" = chat.anet.hi.notify ]; then
    [[ "$kc" == *"$TEAM.*"* ]] || { echo "   FAIL: keychain-access-groups lacks $TEAM.* (needed for $TEAM.chat.anet.hi.shared)"; rc=1; }
  fi
done
[ $rc = 0 ] && echo "profiles: ok" || echo "profiles: NOT ok"
exit $rc
