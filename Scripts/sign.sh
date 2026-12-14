#!/bin/bash
# For this single executable without special capabilities. No extensions.
set -euo pipefail
umask 077
dir=$(mktemp -d)
kc="$dir/sign.keychain-db"
trap 'security delete-keychain "$kc" 2>/dev/null || true; rm -rf "$dir"' EXIT
cd dist
bundle=Payload/ZMFAfterFX.app
name=ZMFAfterFX-V0.1.0.ipa
shasum -a 256 -c "$name.sha256"
unzip -q "$name"
printf '%s' "${IOS_P12_BASE64:?}" | base64 -D > "$dir/id.p12"
printf '%s' "${IOS_PROFILE_BASE64:?}" | base64 -D > "$bundle/embedded.mobileprovision"
security cms -D -i "$bundle/embedded.mobileprovision" > "$dir/profile"
pw=$(openssl rand -hex 24)
security create-keychain -p "$pw" "$kc"
security unlock-keychain -p "$pw" "$kc"
security import "$dir/id.p12" -P "${IOS_P12_PASSWORD:?}" -k "$kc" -T /usr/bin/codesign
security set-key-partition-list -S apple-tool:,apple:,codesign: -s -k "$pw" "$kc" >/dev/null
security find-identity -v -p codesigning "$kc" > "$dir/identities"
identity=$(python3 - "$dir" <<'PY'
import sys, plistlib, datetime, hashlib
from pathlib import Path
d = Path(sys.argv[1])
p = plistlib.loads((d/'profile').read_bytes())
assert p['ExpirationDate'] > datetime.datetime.now(datetime.timezone.utc).replace(tzinfo=None), 'Expired profile'
assert p.get('ProvisionedDevices') and 'iOS' in p['Platform'], 'Supply a registered-device iOS profile'
e = p['Entitlements']
assert e['application-identifier'] == p['ApplicationIdentifierPrefix'][0] + '.com.zmftech.afterfx', 'Wrong App ID'
ent = {k:e[k] for k in ('application-identifier','com.apple.developer.team-identifier','get-task-allow')}
(d/'ent.plist').write_bytes(plistlib.dumps(ent))
for cert in p['DeveloperCertificates']:
    fingerprint=hashlib.sha1(cert).hexdigest().upper()
    if fingerprint in (d/'identities').read_text():
        print(fingerprint)
        break
else:
    sys.exit('No valid signing identity matching the profile')
PY
)
for item in "$bundle"/Frameworks/*; do
    [[ -e "$item" ]] || continue
    codesign --force --sign "$identity" --keychain "$kc" "$item"
done
codesign --force --sign "$identity" --keychain "$kc" --generate-entitlement-der --entitlements "$dir/ent.plist" "$bundle"
codesign --verify --deep --strict "$bundle"
mkdir signed
zip -qry "signed/$name" Payload
cd signed
unzip -tq "$name"
shasum -a 256 "$name" > "$name.sha256"
