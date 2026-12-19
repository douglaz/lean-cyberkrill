# consumer

A Lake project outside `packages/` that uses the four pure libraries the way another Lean
project would: it requires [`sha256`](../../packages/sha256), [`bitcoin`](../../packages/bitcoin),
[`lightning`](../../packages/lightning) and [`fedimint-invite`](../../packages/fedimint-invite) by
path, calls each, and checks the answers against published vectors and inputs written out in
`Main.lean`.

```bash
cd examples/consumer
lake build
lake exe consumer
```

It needs Lean v4.35.0 and nothing else: no C or Rust library and none of the variables the two
binding packages read (`SECP256K1_LIB_DIR`, `HTTP_RUST_LIB_DIR`). `nix flake check` builds and runs it as
`checks.x86_64-linux.consumer`, with the toolchain alone. `lake exe consumer` exits 1 when an
answer is wrong.
