#!/usr/bin/env bash
# Signs the index at the checked-out commit: checks every index in sources.json, writes the
# pin record index-pin.json and its signature envelope index-pin.json.sig into OUT, and
# verifies them against the CI public keys in keys/. Format: docs/signing.md.
#
# Environment:
#   INDEX_SIGNING_KEY  the CI private key, PEM (SLH-DSA-SHA2-128s); kept in memory only
#   COMMIT             the commit the record names (default: HEAD)
#   OUT                output folder (default: ./out)
#   KEYS               public key folder (default: ./keys)
# Run from the repository root.

set -euo pipefail

: "${INDEX_SIGNING_KEY:?INDEX_SIGNING_KEY is not set}"
COMMIT=${COMMIT:-$(git rev-parse HEAD)}
OUT=${OUT:-out}
KEYS=${KEYS:-keys}
REPO=storytold/craft-font-index
ALG=slh-dsa-sha2-128s
here=$(dirname "$0")

fail() { echo "sign-index: $*" >&2; exit 1; }

[[ $COMMIT =~ ^[0-9a-f]{40}$ ]] || fail "COMMIT is not a 40-hex commit: $COMMIT"
[ -f sources.json ] || fail "no sources.json; run from the repository root"

# Every index and gzipped index must match its size and sha256 in sources.json.
while IFS=$'\t' read -r path size sha; do
  [ -f "$path" ] || fail "$path is listed in sources.json but missing"
  actual_size=$(stat -c %s "$path")
  actual_sha=$(sha256sum "$path" | cut -d' ' -f1)
  [ "$actual_size" = "$size" ] || fail "$path: size $actual_size, sources.json says $size"
  [ "$actual_sha" = "$sha" ] || fail "$path: sha256 $actual_sha, sources.json says $sha"
done < <(jq -r '.indexes[] | ([.path, .size, .sha256], [.gz_path, .gz_size, .gz_sha256]) | @tsv' sources.json)

# reader: the highest format version among sources.json and its indexes.
reader=$({ jq -r .version sources.json
           jq -r '.indexes[].path' sources.json | while read -r p; do jq -r .version "$p"; done
         } | sort -V | tail -n 1)
[[ $reader =~ ^[0-9]+\.[0-9]+$ ]] || fail "bad format version: $reader"

mkdir -p "$OUT"
record="$OUT/index-pin.json"
jq -nc --arg repo "$REPO" --arg commit "$COMMIT" \
       --arg sources "$(sha256sum sources.json | cut -d' ' -f1)" \
       --argjson issued "$(date +%s)" --arg reader "$reader" \
  '{format: 1, repo: $repo, commit: $commit, sources_sha256: $sources, issued: $issued, reader: $reader}' \
  > "$record"

key_id=$(printf '%s\n' "$INDEX_SIGNING_KEY" | openssl pkey -in /dev/stdin -pubout -outform DER \
  | sha256sum | cut -d' ' -f1)
sig=$(printf '%s\n' "$INDEX_SIGNING_KEY" \
  | openssl pkeyutl -sign -rawin -inkey /dev/stdin -in "$record" | base64 -w 0)
jq -nc --arg alg "$ALG" --arg key "$key_id" --arg sig "$sig" \
  '{format: 1, signatures: [{alg: $alg, key: $key, sig: $sig}]}' > "$record.sig"

# Verified the way a reader does it: from the envelope, against the CI keys in keys/.
"$here/verify-envelope.sh" "$record" "$KEYS"/ci-*.pub.pem \
  || fail "the signing key ($key_id) is not a CI key in $KEYS/"

echo "Signed $record: commit $COMMIT, reader $reader, key $key_id"
