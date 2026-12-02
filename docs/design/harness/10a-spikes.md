# 10a - Spike S1 results (WP-A, step A0)

Run on the Mac (Xcode 27.2.1 toolchain, Apple Swift 6.4.2, macOS 27.2.1, arm64) with the throw-away executable kept as
`Packages/ANetKit/Spikes/s1-main.swift.txt` (a text copy, not built by the repo). Local servers only: a raw-socket echo server
on the Mac, and the locally built `anet-hub` from `/data/projs/anet-ref/ANetHub` on a private port reached through an
`ssh -R` tunnel. No external host was contacted.

## S1.1 Ed25519 in CryptoKit (R2)

| Question | Result | Decision |
|---|---|---|
| Deterministic (RFC 8032) signatures? | NO. Two signatures of the same message differ, and the RFC 8032 test 1 signature is not reproduced. Every signature still verifies. | Signing uses CryptoKit as is (any valid signature verifies in Go; proven by `scripts/cross-check.sh`). Byte-exact vectors that contain a signature (SEALED-2A, KEL, TaskDoc, receipt, relayauth) are reproduced with an injected `Signer` that returns the vector's recorded signature after checking that the preimage it is asked to sign equals the vector's preimage. The preimage is what the protocol defines; the signature is a function of it. The signature itself is checked by verification. No third-party Ed25519 is added. |
| Non-canonical S (S + L)? | Rejected by `isValidSignature`. | Our own gate `S < L` still runs first (cheap, platform independent). |
| Small-order public key? | `PublicKey(rawRepresentation:)` accepts the identity point `01 00..00`, and `isValidSignature` ACCEPTS the signature `R = identity, S = 0` for any message. | Confirms the risk. `SmallOrder.isSmallOrder` (port of `CORE:identity/smallorder.go`) runs before any CryptoKit verification of a KEL key, notice key or sender key. |
| Non-canonical public key encoding (`y = p`)? | Constructed without error. | The `SmallOrder` list covers the non-canonical spellings of the small-order points. We also reject a signature whose R has `y >= p` before calling CryptoKit (Go refuses it because it re-encodes R). |
| Wrong key length? | Throws. | Map to `WireError`, no `try!`. |

## S1.2 X25519 low-order points

`sharedSecretFromKeyAgreement` throws (`underlyingCoreCryptoError -7`) for `u = 0` and `u = 1`. CryptoKit's HPKE recipient also throws for an all-zero `enc`.
The hand-rolled HPKE checks the all-zero DH result itself anyway (RFC 9180 section 7.1.4), so behaviour does not depend on CryptoKit.

## S1.3 HKDF

`HKDF<SHA256>.extract` and `expand` exist and reproduce RFC 5869 test 1 (PRK and OKM). An empty salt and a 32-byte zero salt give the same
key through `deriveKey` (RFC 5869: an empty salt is HashLen zero bytes), which is what Go's `hkdf.Key(nil)` does.

## S1.4 CryptoKit HPKE exporter (D5)

`HPKE.Recipient(privateKey:ciphersuite:info:encapsulatedKey:)` exists with `open(_:authenticating:)` and `exportSecret(context:outputByteCount:)`.
With the RFC 9180 A.2.1 recipient key and `enc`, it opens the seq-0 ciphertext and reproduces all three exporter values. So CryptoKit HPKE
is usable as a differential check in tests (`HPKECryptoKitCheck`). `HPKE.Sender` draws its own ephemeral key (no injection point), so production
and vector seals use the hand-rolled provider, as D5 decided.

## S1.5 URLSession request target fidelity (R5)

With `URLComponents.percentEncodedPath/percentEncodedQuery` the request line that reaches the server is byte-identical to the input for
`/relay/poll`, `/agents/<aid>/keys`, `/x?x=a%2Fb&y=%E4%B8%AD%E6%96%87`, `/p%2Fq/%25r` and `/dir:bucket` (echo server). Against the local hub,
`POST /directory:bucket` was routed (400 `bucket_too_narrow`) and `POST /agents/b%2Fx/keys` was routed (401 `unauthorized`). Signed calls
with a real signature are checked in A3 (HubClient), where the hub verifies the hashed target.

## S1.6 Clock from the HTTP `Date` header

The local hub answers every request with `Date: <RFC 1123 GMT>`; `HTTPURLResponse.value(forHTTPHeaderField: "Date")` returns it, with one second
resolution, which is enough for the 120 s skew rule.

## Consequences for the spec

1. 1.7 item 3 holds, plus a new fact: CryptoKit signatures are randomized, so no code may rely on "same content, same signature".
2. Test harness rule: `ScriptedSigner` (replays the vector signature after checking the preimage) for byte-exact vectors; real CryptoKit
   signing for round trips and for the L2 cross-check.
