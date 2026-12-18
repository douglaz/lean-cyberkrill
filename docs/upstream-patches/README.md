# Upstream patches

Local patches for the fixes in [`../upstream-fixes.md`](../upstream-fixes.md) that belong
upstream. None has been sent: sending them is the Phase 10b owner's decision. Each file is a plain
`git diff` against the pinned upstream commit, after a short header (subject, upstream, licence,
reason) that `git apply` skips. The patches change MIT-licensed upstream files and are offered under
MIT, the licence of the files they change.

```bash
REPO_ROOT=$PWD
git clone https://github.com/febyeji/lean-miniscript "$TMP_ROOT/lean-miniscript"
git -C "$TMP_ROOT/lean-miniscript" checkout cb9bc5f2f80987ad18b696a9c660f90f4bc1b6bd
git -C "$TMP_ROOT/lean-miniscript" apply --check "$REPO_ROOT"/docs/upstream-patches/lean-miniscript-000*.patch
```

| Patch | Upstream @ commit | Files | Why |
|---|---|---|---|
| [`lean4-hash-0001-sha256-replace-deprecated-if-dif-lemmas.patch`](lean4-hash-0001-sha256-replace-deprecated-if-dif-lemmas.patch) | [pure-algebra/lean4-hash](https://github.com/pure-algebra/lean4-hash) @ `ab7eda433f0390fde7aa240189761540c9744c79` | `Hash/Sha256/{Spec,Impl,Fast,Digest}.lean` | Lean 4.35 deprecates `if_pos`, `dif_pos` and `dif_neg`, and the warnings fail the package's `warningAsError` build. |
| [`lean-miniscript-0001-replace-deprecated-if-lemmas.patch`](lean-miniscript-0001-replace-deprecated-if-lemmas.patch) | [febyeji/lean-miniscript](https://github.com/febyeji/lean-miniscript) @ `cb9bc5f2f80987ad18b696a9c660f90f4bc1b6bd` | `LeanMiniscript/Bitcoin/DeserializationProofs.lean`, `LeanMiniscript/Psbt/CodecProofs.lean` | Lean 4.35 deprecates `if_true`, `if_false`, `if_pos` and `if_neg`. |
| [`lean-miniscript-0002-witness-form-from-input-stacks.patch`](lean-miniscript-0002-witness-form-from-input-stacks.patch) | same | `LeanMiniscript/Bitcoin/Deserialization.lean` | A non-empty witness stack beyond the inputs makes `serializeWitnessTransaction` write a witness form that `parseTransaction` rejects. |
| [`lean-miniscript-0003-base64-tail-recursive.patch`](lean-miniscript-0003-base64-tail-recursive.patch) | same | `LeanMiniscript/Bitcoin/Base64.lean` | Base64 encoding and decoding grow the call stack with the input; a 48,000,000-byte round trip overflows it. |
| [`lean-miniscript-0004-psbt-field-checks.patch`](lean-miniscript-0004-psbt-field-checks.patch) | same | `LeanMiniscript/Psbt/Fields.lean` | Decoding accepts xpub versions, sighash types, leaf versions and proprietary key lengths that rust-bitcoin 0.32.8 refuses. |

## How they were checked

- `git apply --check` passed for each patch alone, and for each upstream's patches together in the
  order above, on clones at the pinned commits.
- The patched modules compile with this repository's Lean v4.35.0: in lean4-hash,
  `lake build --wfail` of the four SHA-256 modules; in lean-miniscript, `lake build` of the five
  patched modules and of the modules that import them (`Psbt.FieldsExamples`, `Psbt.FieldsProofs`,
  `Psbt.CodecExamples`, `Psbt.ParseProofs`, `Psbt.Roles`, `Psbt.RoleSupport`,
  `Psbt.CombinerProofs`, `Psbt.Finalizer`, `Psbt.RoleExamples`, `Bitcoin.Base64Examples`). The
  patched files print no warnings; unpatched files those modules import print deprecation warnings
  for the same names. `Psbt.ExtractionProofs` was not reached: it imports `Script.EvaluatorProofs`,
  which fails with three `split` errors on Lean v4.35.0 with or without the patches.
- They were not built with upstream's own toolchains (lean4-hash pins v4.33.1, lean-miniscript
  v4.32.0). Whether the replacement lemma names exist there was not checked.

## What upstream still has

- The deprecated names remain in upstream files this port did not copy: lean4-hash's
  `Hash/Sha3/Fast.lean` and `Hash/Sha3/Roundtrips.lean`, and fourteen other lean-miniscript files.
  The patches cover only the files the fixes were made in.

## Entries in `upstream-fixes.md` without a patch

| Entry | Why no patch |
|---|---|
| lean4-hash `Hash/Sha256/Api.lean`, trust-base docstring | It names this port's kernel and audit. Upstream's text is accurate for upstream. |
| lean4-hash `Hash/Sha256/Api.lean`, the five build-time witnesses | The fix moves them into this port's counted runtime vector suite, which upstream does not have. It is a choice of test layout, not a defect. |
| lean-miniscript namespace and import mappings, `Bitcoin/ByteArrayRepr.lean`, `Bitcoin/Transaction.lean`, `Psbt/Codec.lean` (`duplicateBip32Point`), `Psbt/ParseProofs.lean`, and the capability and hash parameters in `Psbt/Fields.lean` | Local integration: they fit the copied code to this repository's packages and to its supplied curve and hash operations. |
| lean-miniscript PSBT curve parity (xpub points, partial-signature DER, x-only keys, control-block internal keys) | These checks call the curve operations this port supplies as a structure. Upstream would write them against its own `Secp256k1` module, which is new code rather than a patch of ours. |
| cyberkrill | Reference only: its problems are filed upstream as issues #152 to #156, and it is never patched from this repository. |
| lean4-cli | No fix to it is logged. The app uses it unchanged at `c24fe6078c630e89b489bffe59b3e20ac30d12c8`. |
