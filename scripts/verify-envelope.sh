#!/usr/bin/env bash
# Verifies FILE against its signature envelope FILE.sig (format: docs/signing.md).
# Succeeds when the envelope holds a valid slh-dsa-sha2-128s signature over FILE's exact bytes
# by one of the given public keys. Each signer is one key today.
#
# Usage: verify-envelope.sh FILE PUBLIC_KEY.pem...

set -euo pipefail

file=${1:?usage: verify-envelope.sh FILE PUBLIC_KEY.pem...}
shift
envelope="$file.sig"
ALG=slh-dsa-sha2-128s

[ -f "$file" ] && [ -f "$envelope" ] || { echo "$file: file or $envelope missing" >&2; exit 1; }
[ "$(stat -c %s "$envelope")" -le 65536 ] || { echo "$envelope: over 64 KiB" >&2; exit 1; }
jq -e '.format == 1 and (.signatures | type == "array")' "$envelope" > /dev/null \
  || { echo "$envelope: not a format 1 envelope" >&2; exit 1; }

for pub in "$@"; do
  [ -f "$pub" ] || continue
  id=$(openssl pkey -pubin -in "$pub" -outform DER | sha256sum | cut -d' ' -f1)
  while read -r sig; do
    if openssl pkeyutl -verify -rawin -pubin -inkey "$pub" -in "$file" \
        -sigfile <(printf '%s' "$sig" | base64 -d) > /dev/null 2>&1; then
      echo "$file: verified with $pub (key $id)"
      exit 0
    fi
  done < <(jq -r --arg alg "$ALG" --arg id "$id" \
             '.signatures[] | select(.alg == $alg and .key == $id) | .sig' "$envelope")
done

echo "$file: no valid signature by the given keys" >&2
exit 1
