# SLH-DSA-SHA2-128s cross-verification vector

A fixed pin record signed by OpenSSL 3.5.5, for checking that another SLH-DSA implementation accepts OpenSSL's signatures. Formats: [docs/signing.md](../../../docs/signing.md). The workflow verifies it with OpenSSL on every run.

| File | Contents |
|---|---|
| `index-pin.json` | The record (220 bytes, one line, trailing newline); the signed message is these exact bytes |
| `index-pin.json.sig` | Its envelope: one `slh-dsa-sha2-128s` signature by the test key |
| `test-key.pub.pem` | The test public key, PEM SubjectPublicKeyInfo |

Test key:

- key id (hex sha256 of the DER SubjectPublicKeyInfo): `adb7c4831aa91abdf5653657c430334c04e3757575103627b884c3c7f9d75766`
- raw public key (32 bytes), base64: `kE+J+gp/YytNP30WPdg03GbRCqTgjDoX6yShHG6A/gs=`
- raw public key, hex: `904f89fa0a7f632b4d3f7d163dd834dc66d10aa4e08c3a17eb24a11c6e80fe0b`

A verifier should accept `index-pin.json` with the signature, and refuse it when any byte of the record or the signature changes.

## How it was made

From the repository root, with OpenSSL 3.5.5:

```sh
v=tests/vectors/slh-dsa-sha2-128s
key=$(openssl genpkey -algorithm SLH-DSA-SHA2-128s)
printf '%s\n' "$key" | openssl pkey -pubout -out $v/test-key.pub.pem
jq -nc '{format: 1, repo: "storytold/craft-font-index",
         commit: "96acbe21fe22804645b33ffeeb7e86f97a2d905a",
         sources_sha256: "f7639737a11e7ee509a1f2d16b2b2c8bac3b0d886060de1efb26299583426143",
         issued: 1766150000, reader: "1.3"}' > $v/index-pin.json
kid=$(openssl pkey -pubin -in $v/test-key.pub.pem -outform DER | sha256sum | cut -d' ' -f1)
sig=$(openssl pkeyutl -sign -rawin -inkey <(printf '%s\n' "$key") \
      -in $v/index-pin.json | base64 -w 0)
jq -nc --arg key "$kid" --arg sig "$sig" \
  '{format: 1, signatures: [{alg: "slh-dsa-sha2-128s", key: $key, sig: $sig}]}' \
  > $v/index-pin.json.sig
```

The test private key was discarded after signing, so nothing can sign with it. To change the vector, make a new key and replace all three files.

The record names this repository's `main` and its `sources.json` on 19 December 2026; its `issued` is a fixed past value.

Verify:

```sh
scripts/verify-envelope.sh $v/index-pin.json $v/test-key.pub.pem
```
