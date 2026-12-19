# Signing keys

Public keys only, PEM SubjectPublicKeyInfo, one file per key. Format and roles: [docs/signing.md](../docs/signing.md).

| File | Role |
|---|---|
| `ci-slh-dsa-sha2-128s.pub.pem` | CI key: signs each release's `index-pin.json` in `.github/workflows/sign.yml` |
| `root-slh-dsa-sha2-128s.pub.pem` | Root key: signs `index-keys.json`; may also sign `index-pin.json` in an emergency |
| `index-keys.json`, `index-keys.json.sig` | The root-signed key list, when one has been issued; attached to every release |

A key's id is the hex sha256 of its DER encoding:

```sh
openssl pkey -pubin -in keys/ci-slh-dsa-sha2-128s.pub.pem -outform DER | sha256sum
```
