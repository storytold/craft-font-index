#!/usr/bin/env bash
# Signs the index at the checked-out commit, which must be main's head: checks every index in
# sources.json, writes the pin record index-pin.json and its signature envelope
# index-pin.json.sig into OUT, and verifies them against the CI public keys in keys/.
# Format: docs/signing.md.
#
# Environment:
#   INDEX_SIGNING_KEY  the CI private key, PEM (SLH-DSA-SHA2-128s); read into memory and
#                      removed from the environment before any other program runs
#   OUT                output folder (default: ./out)
#   KEYS               public key folder (default: ./keys)
# For tests only:
#   MAIN_REMOTE        where main's head is read (default: the GitHub repository)
#   LATEST_PIN_URL     the latest release's index-pin.json (default: on GitHub)
#   ROOT_KEY_ID        the root key id the key list must be signed by
# Run from the repository root.

set -euo pipefail
shopt -s inherit_errexit

# The key stays in a shell variable that no child process inherits; openssl gets it on stdin.
signing_key=${INDEX_SIGNING_KEY:?INDEX_SIGNING_KEY is not set}
unset INDEX_SIGNING_KEY

REPO=storytold/craft-font-index
ALG=slh-dsa-sha2-128s
COMMIT=$(git rev-parse HEAD)
OUT=${OUT:-out}
KEYS=${KEYS:-keys}
MAIN_REMOTE=${MAIN_REMOTE:-https://github.com/$REPO}
LATEST_PIN_URL=${LATEST_PIN_URL:-https://github.com/$REPO/releases/latest/download/index-pin.json}
ROOT_KEY_ID=${ROOT_KEY_ID:-804e41f43029e6958125d4fe61f4f43d1d631ed4bddbc5bdeae28d7a4093b3c0}
here=$(dirname "$0")

fail() { echo "sign-index: $*" >&2; exit 1; }
key_id() { openssl pkey -pubin -in "$1" -outform DER | sha256sum | cut -d' ' -f1; }

[[ $COMMIT =~ ^[0-9a-f]{40}$ ]] || fail "COMMIT is not a 40-hex commit: $COMMIT"
[ -f sources.json ] || fail "no sources.json; run from the repository root"

# Only main's head is signed, so a re-run of an old run can't publish an older index as latest.
main_head=$(git ls-remote "$MAIN_REMOTE" refs/heads/main | cut -f1)
[ -n "$main_head" ] || fail "could not read main's head from $MAIN_REMOTE"
[ "$COMMIT" = "$main_head" ] || fail "commit $COMMIT is not main's head ($main_head)"

# Every index and gzipped index must match its size and sha256 in sources.json.
count=$(jq '.indexes | length' sources.json)
[ "$count" -gt 0 ] || fail "sources.json lists no indexes"
rows=$(jq -r '.indexes[] | ([.path, .size, .sha256], [.gz_path, .gz_size, .gz_sha256]) | @tsv' sources.json)
[ "$(wc -l <<< "$rows")" -eq $((2 * count)) ] || fail "sources.json: expected $((2 * count)) files"
while IFS=$'\t' read -r path size sha; do
  [ -f "$path" ] || fail "$path is listed in sources.json but missing"
  actual_size=$(stat -c %s "$path")
  actual_sha=$(sha256sum "$path" | cut -d' ' -f1)
  [ "$actual_size" = "$size" ] || fail "$path: size $actual_size, sources.json says $size"
  [ "$actual_sha" = "$sha" ] || fail "$path: sha256 $actual_sha, sources.json says $sha"
done <<< "$rows"

# reader: the highest format version among sources.json and its indexes.
versions=$(jq -r .version sources.json)
mapfile -t paths < <(jq -r '.indexes[].path' sources.json)
for p in "${paths[@]}"; do
  versions+=$'\n'$(jq -r .version "$p")
done
reader=$(sort -V <<< "$versions" | tail -n 1)
[[ $reader =~ ^[0-9]+\.[0-9]+$ ]] || fail "bad format version: $reader"

# The signing key, as a key id and as the raw public key the key list names.
pub_der=$(printf '%s\n' "$signing_key" | openssl pkey -in /dev/stdin -pubout -outform DER | base64 -w 0)
signer_id=$(base64 -d <<< "$pub_der" | sha256sum | cut -d' ' -f1)
signer_raw=$(base64 -d <<< "$pub_der" | tail -c 32 | base64 -w 0)

# A key list must be signed by the root key pinned above and must name the signing key as a
# CI signer; updated clients would refuse the record otherwise.
if [ -f "$KEYS/index-keys.json" ]; then
  root_pub=
  for pub in "$KEYS"/root-*.pub.pem; do
    if [ -f "$pub" ] && [ "$(key_id "$pub")" = "$ROOT_KEY_ID" ]; then root_pub=$pub; fi
  done
  [ -n "$root_pub" ] || fail "no root key with id $ROOT_KEY_ID in $KEYS/"
  "$here/verify-envelope.sh" "$KEYS/index-keys.json" "$root_pub" \
    || fail "$KEYS/index-keys.json is not signed by the root key"
  jq -e --arg alg "$ALG" --arg key "$signer_raw" \
      'any(.ci_signers[]; length == 1 and .[0].alg == $alg and .[0].key == $key)' \
      "$KEYS/index-keys.json" > /dev/null \
    || fail "the signing key ($signer_id) is not a CI signer in $KEYS/index-keys.json"
fi

# issued: the current time, but always above the latest release's and above the key list's
# pin_floor (readers refuse a record at or below the floor), so it rises even when the clock
# doesn't.
now=$(date +%s)
issued=$now
if [ -f "$KEYS/index-keys.json" ]; then
  floor=$(jq -r .pin_floor "$KEYS/index-keys.json")
  [[ $floor =~ ^[0-9]+$ ]] || fail "pin_floor in $KEYS/index-keys.json is not a number: $floor"
  if (( floor + 1 > issued )); then issued=$((floor + 1)); fi
fi
prev="$(mktemp -d)/index-pin.json"
status=$(curl -sSL --retry 3 --max-time 60 -o "$prev" -w '%{http_code}' "$LATEST_PIN_URL")
case $status in
  200)
    last=$(jq -r .issued "$prev")
    [[ $last =~ ^[0-9]+$ ]] || fail "the latest release's issued is not a number: $last"
    if (( last + 1 > issued )); then issued=$((last + 1)); fi
    ;;
  404) echo "No earlier release; issued is the current time." ;;
  *) fail "reading the latest release's record: HTTP $status" ;;
esac
# Readers refuse a record more than a day ahead of their clock.
(( issued <= now + 86400 )) || fail "issued $issued would be more than a day ahead of the clock"

mkdir -p "$OUT"
record="$OUT/index-pin.json"
jq -nc --arg repo "$REPO" --arg commit "$COMMIT" \
       --arg sources "$(sha256sum sources.json | cut -d' ' -f1)" \
       --argjson issued "$issued" --arg reader "$reader" \
  '{format: 1, repo: $repo, commit: $commit, sources_sha256: $sources, issued: $issued, reader: $reader}' \
  > "$record"

sig=$(printf '%s\n' "$signing_key" \
  | openssl pkeyutl -sign -rawin -inkey /dev/stdin -in "$record" | base64 -w 0)
jq -nc --arg alg "$ALG" --arg key "$signer_id" --arg sig "$sig" \
  '{format: 1, signatures: [{alg: $alg, key: $key, sig: $sig}]}' > "$record.sig"

# Verified the way a reader does it: from the envelope, against the CI keys in keys/.
"$here/verify-envelope.sh" "$record" "$KEYS"/ci-*.pub.pem \
  || fail "the signing key ($signer_id) is not a CI key in $KEYS/"

echo "Signed $record: commit $COMMIT, issued $issued, reader $reader, key $signer_id"
