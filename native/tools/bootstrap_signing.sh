#!/usr/bin/env bash
# Owner-operated setup. Never run in shared terminals or public CI.
set +x
set -euo pipefail
umask 077
repo='AMANMISHRA1511/vendora'
environment='production'
backup_dir="$HOME/.vedora-signing"
store="$backup_dir/vedora-release.jks"
password="$backup_dir/store-password"
certificate="$backup_dir/sha256"
alias='vedora-release'

die() { printf '%s\n' "$1" >&2; exit 1; }
[[ -z "${CI:-}" && -z "${GITHUB_ACTIONS:-}" ]] || die 'Use a private owner-controlled terminal, not CI.'
for command in gh keytool openssl python3 base64; do
  command -v "$command" >/dev/null || die "Required command is missing: $command"
done
gh auth status --hostname github.com >/dev/null 2>&1 || die 'Authenticate the GitHub CLI through its official login first.'
origin="$(gh variable get VEDORA_PRODUCTION_ORIGIN --repo "$repo" --env "$environment" 2>/dev/null)" || die 'Cannot verify production API origin.'
[[ "$origin" == 'https://vedora-production.onrender.com' ]] || die 'Production origin mismatch.'
existing="$(gh secret list --repo "$repo" --env "$environment" --json name --jq '.[].name')" || die 'Cannot inspect secret names.'
if grep -Eq '^VEDORA_SIGNING_(KEYSTORE_BASE64|STORE_PASSWORD|KEY_PASSWORD|KEY_ALIAS|CERT_SHA256)$' <<<"$existing"; then
  die 'Existing signing secret(s) found. Do not replace them; recover missing entries from the original owner backup.'
fi

[[ ! -L "$backup_dir" ]] || die 'Unexpected backup directory symlink.'
mkdir -m 700 -p "$backup_dir"
chmod 700 "$backup_dir"
if [[ -e "$store" || -e "$password" || -e "$certificate" ]]; then
  [[ -f "$store" && -f "$password" && -f "$certificate" && ! -L "$store" && ! -L "$password" && ! -L "$certificate" ]] || die 'Incomplete existing backup. Do not overwrite or regenerate.'
else
  openssl rand -hex 32 | tr -d '\n' > "$password"
  export VEDORA_PRIVATE_PASSWORD="$(cat "$password")"
  if ! keytool -genkeypair -noprompt -keystore "$store" -storetype JKS \
    -storepass:env VEDORA_PRIVATE_PASSWORD -keypass:env VEDORA_PRIVATE_PASSWORD \
    -alias "$alias" -keyalg RSA -keysize 4096 -sigalg SHA256withRSA \
    -validity 10000 -dname 'CN=Vedora Release,O=Vedora' >/dev/null 2>&1; then
    unset VEDORA_PRIVATE_PASSWORD
    die 'Key generation failed. Preserve the protected backup directory.'
  fi
  keytool -exportcert -alias "$alias" -keystore "$store" -storepass:env VEDORA_PRIVATE_PASSWORD 2>/dev/null |
    openssl dgst -sha256 -r | awk '{print $1}' | tr -d '\n' > "$certificate"
  unset VEDORA_PRIVATE_PASSWORD
fi
chmod 600 "$store" "$password" "$certificate"
fingerprint="$(cat "$certificate")"
[[ "$fingerprint" =~ ^[a-fA-F0-9]{64}$ ]] || die 'Invalid saved certificate fingerprint.'
export VEDORA_PRIVATE_PASSWORD="$(cat "$password")"
actual="$(keytool -exportcert -alias "$alias" -keystore "$store" -storepass:env VEDORA_PRIVATE_PASSWORD 2>/dev/null | openssl dgst -sha256 -r | awk '{print $1}')"
unset VEDORA_PRIVATE_PASSWORD
[[ "$actual" == "$fingerprint" ]] || die 'Backup certificate mismatch.'

# The GitHub CLI encrypts secrets before uploading them. Private material is
# passed only through stdin; never write it to Git or logs.
base64 -w 0 "$store" | gh secret set VEDORA_SIGNING_KEYSTORE_BASE64 --repo "$repo" --env "$environment" >/dev/null
gh secret set VEDORA_SIGNING_STORE_PASSWORD --repo "$repo" --env "$environment" < "$password" >/dev/null
gh secret set VEDORA_SIGNING_KEY_PASSWORD --repo "$repo" --env "$environment" < "$password" >/dev/null
printf '%s' "$alias" | gh secret set VEDORA_SIGNING_KEY_ALIAS --repo "$repo" --env "$environment" >/dev/null
printf '%s' "$fingerprint" | gh secret set VEDORA_SIGNING_CERT_SHA256 --repo "$repo" --env "$environment" >/dev/null
after="$(gh secret list --repo "$repo" --env "$environment" --json name --jq '.[].name')"
for name in VEDORA_SIGNING_KEYSTORE_BASE64 VEDORA_SIGNING_STORE_PASSWORD VEDORA_SIGNING_KEY_PASSWORD VEDORA_SIGNING_KEY_ALIAS VEDORA_SIGNING_CERT_SHA256; do
  grep -Fxq "$name" <<<"$after" || die 'Secret installation incomplete. Preserve the private backup.'
done
printf 'Signing configuration installed; public SHA-256 certificate: %s\n' "$fingerprint"
printf 'Private backup: %s (owner-only permissions). Keep an independent encrypted offline copy.\n' "$backup_dir"
