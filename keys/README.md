# Signing keys

Public keys only, PEM SubjectPublicKeyInfo, one file per key. Format and roles: [docs/signing.md](../docs/signing.md).

| File | Role | Key id |
|---|---|---|
| `ci-slh-dsa-sha2-128s.pub.pem` | CI key: signs each release's `index-pin.json` in `.github/workflows/sign.yml` | `2d6a42a96c5d5b9589f8ad90c52984fab7c788495faea3512716a3ac777dd891` |
| `root-slh-dsa-sha2-128s.pub.pem` | Root key: signs `index-keys.json`; may also sign `index-pin.json` in an emergency | `804e41f43029e6958125d4fe61f4f43d1d631ed4bddbc5bdeae28d7a4093b3c0` |
| `index-keys.json`, `index-keys.json.sig` | The root-signed key list, when one has been issued; attached to every release | |

A key's id is the hex sha256 of its DER encoding:

```sh
openssl pkey -pubin -in keys/ci-slh-dsa-sha2-128s.pub.pem -outform DER | sha256sum
```

`scripts/sign-index.sh` pins the root key's id, so a root key file added here is not trusted to sign the key list until that pin changes too.
