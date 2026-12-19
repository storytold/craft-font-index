# Signed index releases

Every change to `main` that touches `sources.json`, `indexes/` or `keys/` is published as a GitHub release by `.github/workflows/sign.yml`. A release names one commit of this repository and is signed, so a client can move to a newer index without a new build and still check every file.

Release assets:

| Asset | Contents |
|---|---|
| `index-pin.json` | The pin record: the commit and the sha256 of its `sources.json` |
| `index-pin.json.sig` | Its signature envelope |
| `sources.json` | A copy of `sources.json` at that commit, for convenience; the record's sha256 is what counts |
| `index-keys.json`, `index-keys.json.sig` | The root-signed key list, when one has been issued |

Each release is tagged `index-<issued>`. The newest is always at
`https://github.com/storytold/craft-font-index/releases/latest/download/<asset>`.

## Chain of checks

1. `index-pin.json` verifies against a trusted key.
2. `sources.json`, fetched from the record's `commit`, has the record's `sources_sha256`.
3. Each index, fetched from the same commit, has the size and sha256 `sources.json` gives.
4. Each font file has the sha256 its index gives.

The signature over one small record therefore covers every index and font file.

## index-pin.json

Format 1. One JSON object; the signature covers the file's exact bytes.

```json
{"format":1,"repo":"storytold/craft-font-index","commit":"96acbe21fe22804645b33ffeeb7e86f97a2d905a","sources_sha256":"f7639737a11e7ee509a1f2d16b2b2c8bac3b0d886060de1efb26299583426143","issued":1766150000,"reader":"1.3"}
```

| Field | Type | Meaning |
|---|---|---|
| `format` | number | `1` |
| `repo` | string | Always `storytold/craft-font-index`. A reader refuses any other value. |
| `commit` | string | The 40-hex commit of this repository that was signed |
| `sources_sha256` | string | Hex sha256 of `sources.json` at that commit |
| `issued` | number | Unix seconds at signing, or the previous release's `issued` + 1 or the key list's `pin_floor` + 1 if either is higher, so each record's is higher than the one before and above the floor. |
| `reader` | string | The highest format version among `sources.json` and its indexes (`"MAJOR.MINOR"`): the version a client must read to use this index |

A reader:

- accepts a record only if `issued` is higher than the last record it accepted (or the one built in), and not more than one day ahead of its clock;
- accepts `reader` only with its own major version and a minor version no higher than its own; otherwise it keeps its current index and tells the user that a newer app is needed;
- never uses a record that doesn't verify.

A future format 2 record will be published under a new name (`index-pin-v2.json`), so format 1 readers stay on the last format 1 record.

## Signature envelope

`index-pin.json.sig` and `index-keys.json.sig` are JSON, at most 64 KiB:

```json
{"format":1,"signatures":[{"alg":"slh-dsa-sha2-128s","key":"<key id>","sig":"<base64>"}]}
```

| Field | Meaning |
|---|---|
| `alg` | `slh-dsa-sha2-128s`: SLH-DSA-SHA2-128s, FIPS 205 |
| `key` | The key id: hex sha256 of the public key's DER SubjectPublicKeyInfo |
| `sig` | Base64 of the raw FIPS 205 signature (pure mode, empty context) over the exact bytes of the signed file; 7,856 bytes decoded |

A **signer** is a set of keys, one per algorithm; today each signer has one SLH-DSA-SHA2-128s key. A file is accepted when every key of one trusted signer has a valid signature in the envelope. Which algorithms a signer needs comes from the reader's own key set, never from the envelope, so removing a signature can't weaken the check. Signatures with an unknown `alg` or key are ignored, so a new algorithm can be added beside the current one without a format change.

## Keys

Public keys are in [`keys/`](../keys/README.md).

- **CI key**: signs each release in the workflow. Its private key is a secret of the `index-signing` environment, which only `main` can use.
- **Root key**: held offline by the maintainers. It signs the key list, and can sign a record in an emergency. Used only to change CI keys.

Clients build in the public keys of both roles.

### index-keys.json

The key list lets the root key replace the CI key without a client release (for example after a leak):

```json
{"format":1,"serial":2,"pin_floor":1766150000,"ci_signers":[[{"alg":"slh-dsa-sha2-128s","key":"<base64 raw public key>"}]]}
```

| Field | Meaning |
|---|---|
| `format` | `1` |
| `serial` | Higher than any earlier key list's |
| `pin_floor` | The lowest `issued` a reader may accept after taking this list |
| `ci_signers` | The CI signers: each a list of keys, one per algorithm. `key` is the base64 raw public key (32 bytes for SLH-DSA-SHA2-128s), the last 32 bytes of its DER encoding. |

A reader accepts the list only when a built-in root key signed it and its `serial` is higher than the one it saved. The list then replaces the built-in CI signers. Saved records signed by a key that is no longer listed are dropped, and the rollback floor becomes the higher of the built-in record's `issued` and `pin_floor`.

The list is committed as `keys/index-keys.json` with its envelope `keys/index-keys.json.sig`. The workflow checks it against the root key whose id `scripts/sign-index.sh` pins (a root key added to `keys/` alone is not trusted), refuses to sign unless the CI key is one of its `ci_signers`, and attaches both files to every release.

## Verifying a release

With OpenSSL 3.5 or later, `jq` and `curl`, from a checkout of this repository:

```sh
base=https://github.com/storytold/craft-font-index/releases/latest/download
curl -fsSLO "$base/index-pin.json"
curl -fsSLO "$base/index-pin.json.sig"

# 1. The signature, against the CI key (or the root key).
key=keys/ci-slh-dsa-sha2-128s.pub.pem
id=$(openssl pkey -pubin -in "$key" -outform DER | sha256sum | cut -d' ' -f1)
jq -r --arg id "$id" '.signatures[] | select(.key == $id) | .sig' index-pin.json.sig \
  | base64 -d > index-pin.sig.bin
openssl pkeyutl -verify -rawin -pubin -inkey "$key" -in index-pin.json -sigfile index-pin.sig.bin

# 2. sources.json at the signed commit.
commit=$(jq -r .commit index-pin.json)
curl -fsSL "https://raw.githubusercontent.com/storytold/craft-font-index/$commit/sources.json" \
  | sha256sum
jq -r .sources_sha256 index-pin.json   # the two must match
```

`scripts/verify-envelope.sh index-pin.json keys/ci-slh-dsa-sha2-128s.pub.pem` does step 1 in one command.

## How the workflow signs

The job runs on `ubuntu-26.04`, whose OpenSSL is 3.5; it stops if OpenSSL is older than 3.5.

1. Reads `main`'s head and checks out that commit, whichever commit started the run. A run started late, or re-run, signs the current `main`, never an older index.
2. Verifies the test vector below, and checks that a one-byte change to it fails.
3. `scripts/sign-index.sh`:
   - refuses unless the checked-out commit is still `main`'s head;
   - checks every index and gzipped index against the size and sha256 in `sources.json`;
   - if `keys/index-keys.json` exists, checks it against the pinned root key and checks that the CI key is one of its `ci_signers`;
   - sets `issued` to the current time, or to the latest release's `issued` + 1 or the key list's `pin_floor` + 1 if either is higher (the run fails if that is more than a day ahead);
   - writes the record, signs it with `openssl pkeyutl -sign -rawin`, writes the envelope, and verifies it against `keys/ci-*.pub.pem`. A secret that is not a listed CI key fails here.

   The CI key from the environment secret is kept in a shell variable and removed from the environment before any other program starts; only `openssl` gets it, on stdin.
4. Checks again that the commit is `main`'s head, creates a draft release `index-<issued>` at that commit with the assets above, then publishes it as the latest release, so a client never sees a release with some of its files.

If `main` moves on between steps 1 and 4, the run fails; a push that changes the index starts a new run. A run started by hand (Actions › Sign index › Run workflow) signs the current `main` with a new `issued`.

## Test vector

[`tests/vectors/slh-dsa-sha2-128s/`](../tests/vectors/slh-dsa-sha2-128s/README.md) holds a fixed record signed by OpenSSL with a test key, so other SLH-DSA implementations can check that they accept OpenSSL's signatures. The test key is published on purpose and signs nothing else.
