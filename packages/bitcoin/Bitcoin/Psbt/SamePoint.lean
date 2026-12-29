/-
Copyright (c) 2026 lean-cyberkrill developers. Released under the MIT License or the
Apache License 2.0, at your option; see LICENSE-MIT and LICENSE-APACHE.
-/
import Bitcoin.Psbt.Fields

namespace Bitcoin.Psbt

private def checkAll {α : Type} (check : α → PointCheck) : List α → PointCheck
  | [] => .ok ()
  | x :: xs => do
    check x
    checkAll check xs

private def Validated.check (v : Validated) : PointCheck := do
  checkAll id v.inputChecks
  checkAll id v.outputChecks

/-- Check the points captured during decoding. A field error anywhere in
the PSBT takes precedence over any collision. -/
def parseChecked (cap : PubkeyCapability) (hashes : PreimageHashes) (text : String) :
    Except PsbtError DecodedPsbt := do
  let some bytes := Base64.decode text | throw .base64
  let (_, result) ← parseFields cap hashes bytes
  result.check
  return result.decoded

/-- Check BIP32 derivation keys in the raw input and output maps, independently
for each map, in wire order. Return the first colliding pair, retaining both raw
key-data encodings and the scope ("input" or "output"). Partial signatures and
global records are ignored. A malformed record key propagates its decode error;
a BIP32 key rejected by the capability returns `invalidKey`, as parsing with the
same capability would. This optional check is deliberately separate from `parse`.
-/
def Psbt.checkBip32SamePoint (cap : PubkeyCapability) (psbt : Psbt) : Except PsbtError Unit := do
  checkAll (fun m => checkMap cap "input" KeyType.inBip32Derivation m (.ok ∅)) psbt.inputs
  checkAll (fun m => checkMap cap "output" KeyType.outBip32Derivation m (.ok ∅)) psbt.outputs

private theorem checkAll_mapM {α : Type} (decode : KeyValueMap → Except PsbtError (α × PointCheck))
    (check : KeyValueMap → PointCheck)
    (same : ∀ m result, decode m = .ok result → result.2 = check m)
    (maps : List KeyValueMap) (results : List (α × PointCheck))
    (h : maps.mapM decode = .ok results) :
    checkAll id (results.map Prod.snd) = checkAll check maps := by
  induction maps generalizing results with
  | nil => cases h; rfl
  | cons m ms ih =>
    simp only [List.mapM_cons, bind, Except.bind, pure, Except.pure] at h
    split at h
    · contradiction
    · rename_i pair hd
      split at h
      · contradiction
      · rename_i rest hr
        cases h
        simp only [List.map_cons, checkAll, id, same m pair hd, ih rest hr]

private theorem validateMaps_check (cap : PubkeyCapability) (hashes : PreimageHashes)
    (g : GlobalFields) (p : Psbt) (v : Validated) (h : validateMaps cap hashes g p = .ok v) :
    v.check = p.checkBip32SamePoint cap := by
  simp only [validateMaps, bind, Except.bind, pure, Except.pure] at h
  split at h
  · cases h
  · split at h
    · contradiction
    · split at h
      · contradiction
      · rename_i inputs hi
        split at h
        · contradiction
        · rename_i outputs ho
          cases h
          simp only [Validated.check, Psbt.checkBip32SamePoint,
            checkAll_mapM _ _ (inputFields_check cap hashes g.psbtVersion) _ inputs hi,
            checkAll_mapM _ _ (outputFields_check cap g.psbtVersion) _ outputs ho]

/-- The command's single pass returns the same fields or the same first error
as parsing the text, checking each raw map for collisions and decoding again. -/
theorem parseChecked_eq (cap : PubkeyCapability) (hashes : PreimageHashes) (text : String) :
    parseChecked cap hashes text = (do
      let p ← Psbt.parseBase64 cap hashes text
      p.checkBip32SamePoint cap
      p.decode cap hashes) := by
  unfold parseChecked Psbt.parseBase64
  cases Base64.decode text with
  | none => rfl
  | some bytes =>
    simp only [Psbt.parse, bind, Except.bind, pure, Except.pure]
    split
    · rfl
    · rename_i result h
      simp only [parseFields, bind, Except.bind, pure, Except.pure] at h
      split at h
      · cases h
      · split at h
        · contradiction
        · split at h
          · contradiction
          · rename_i g hg
            split at h
            · contradiction
            · split at h
              · contradiction
              · rename_i v hv
                cases h
                simp only [validateMaps_check _ _ _ _ v hv, Psbt.decode, bind, Except.bind, hg, hv]
                rfl

end Bitcoin.Psbt
