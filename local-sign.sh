#!/bin/bash
set -euo pipefail
umask 077
store="$(cd "$(dirname "$0")" && pwd)/../talpo-signing"
mkdir -p "$store"
kc="$store/talpo.keychain-db"
if [[ ! -e "$kc" ]]; then
  /usr/bin/openssl rand -hex 32 > "$store/.unlock"
  scratch="$(mktemp -d "$store/build.XXXXXXXX")"
  trap 'rm -rf "$scratch"' EXIT
  cat >"$scratch/cert.cfg" <<'CONFIG'
[req]
distinguished_name=name
prompt=no
x509_extensions=sign
[name]
CN=talpo Local Build
[sign]
basicConstraints=critical,CA:FALSE
keyUsage=critical,digitalSignature
extendedKeyUsage=critical,codeSigning
subjectKeyIdentifier=hash
CONFIG
  /usr/bin/openssl req -new -newkey rsa:3072 -nodes -x509 -sha256 -days 3650 -config "$scratch/cert.cfg" -keyout "$scratch/temp.pem" -out "$store/public.crt" 2>/dev/null
  /usr/bin/openssl pkcs12 -export -name 'talpo Local Build' -inkey "$scratch/temp.pem" -in "$store/public.crt" -out "$scratch/key.p12" -passout file:"$store/.unlock"
  /usr/bin/security create-keychain -p "$(cat "$store/.unlock")" "$kc"
  /usr/bin/security import "$scratch/key.p12" -k "$kc" -P "$(cat "$store/.unlock")" -x -T /usr/bin/codesign
  /usr/bin/security set-key-partition-list -S apple-tool:,apple: -s -k "$(cat "$store/.unlock")" "$kc" >/dev/null
fi
# Only codesign needs to discover this private build keychain. Undo the temporary search entry.
existing=()
while IFS= read -r entry; do
  entry="${entry#*\"}"; entry="${entry%\"*}"
  [[ -z "$entry" || "$entry" == "$kc" ]] || existing+=("$entry")
done < <(/usr/bin/security list-keychains -d user)
restore_search() {
  /usr/bin/security lock-keychain "$kc" || true
  if [[ -n "${scratch:-}" ]]; then rm -rf "$scratch"; fi
  /usr/bin/security list-keychains -d user -s "${existing[@]}"
}
trap restore_search EXIT
/usr/bin/security list-keychains -d user -s "${existing[@]}" "$kc"
/usr/bin/security unlock-keychain -p "$(cat "$store/.unlock")" "$kc"
fp=$(/usr/bin/openssl x509 -in "$store/public.crt" -noout -fingerprint -sha1 | cut -d= -f2 | tr -d :)
/usr/bin/codesign --force --keychain "$kc" -s "$fp" --timestamp=none --identifier local.talpo.mac "$1"
/usr/bin/codesign -d -r- "$1"
/usr/bin/codesign --verify --strict "$1"
/usr/bin/security lock-keychain "$kc"
