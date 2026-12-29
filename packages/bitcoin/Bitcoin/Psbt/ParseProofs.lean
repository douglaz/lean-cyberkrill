-- Copied from febyeji/lean-miniscript @ cb9bc5f2f80987ad18b696a9c660f90f4bc1b6bd, LeanMiniscript/Psbt/ParseProofs.lean L1-65; MIT, see ../LICENSE-miniscript
import Bitcoin.Psbt.CodecProofs
import Bitcoin.Psbt.Fields

namespace Bitcoin.Psbt

variable {cap : PubkeyCapability} {hashes : PreimageHashes}

/-!
# Validated PSBT parsing round trips

`Psbt.parse` is framing followed by full field and version validation. A
well-formed PSBT that decodes is recovered exactly from its serialization,
and every accepted byte string is exactly the serialization of the PSBT it
yields, which is well formed and decodes.
-/

theorem globalCounts_of_decode {psbt : Psbt} {decoded : DecodedPsbt}
    (decodes : psbt.decode cap hashes = .ok decoded) :
    globalCounts psbt.global = .ok (psbt.inputs.length, psbt.outputs.length) := by
  unfold Psbt.decode at decodes
  cases global : decodeGlobal psbt.global with
  | error error => simp [global, bind, Except.bind] at decodes
  | ok fields =>
    by_cases same : fields.counts = (psbt.inputs.length, psbt.outputs.length)
    · simp [globalCounts, global, bind, Except.bind, pure, Except.pure, same]
    · simp [global, validateMaps, same, bind, Except.bind, throw, throwThe, MonadExceptOf.throw] at decodes

/-- Reusing the counted global fields preserves both results and errors
of framing followed by a separate decode. -/
theorem Psbt.parse_eq (cap : PubkeyCapability) (hashes : PreimageHashes) (bytes : ByteArray) :
    Psbt.parse cap hashes bytes = (do
      let psbt ← decodePsbtWith globalCounts bytes.data.toList
      let _ ← psbt.decode cap hashes
      return psbt) := by
  by_cases h : bytes.data.toList.take 5 = magicBytes
  · simp only [Psbt.parse, parseFields, decodePsbtWith, h, ne_eq, not_true_eq_false, ite_false,
      globalCounts, Psbt.decode, bind, Except.bind, pure, Except.pure]
    cases decodeMap (bytes.data.toList.drop 5) with
    | error => rfl
    | ok head =>
      dsimp only
      cases hg : decodeGlobal head.1 with
      | error => rfl
      | ok fields =>
        dsimp only
        cases decodeBody fields.counts head.2 with
        | error => rfl
        | ok maps =>
          simp only [hg]
          cases validateMaps cap hashes fields ⟨head.1, maps.1, maps.2⟩ <;> rfl
  · simp [Psbt.parse, parseFields, decodePsbtWith, h, bind, Except.bind, throw,
      throwThe, MonadExceptOf.throw]

/-- Serialization followed by validated parsing is the identity on
well-formed PSBTs that decode. -/
theorem Psbt.parse_serialize {psbt : Psbt} {decoded : DecodedPsbt}
    (formed : psbt.WellFormed) (decodes : psbt.decode cap hashes = .ok decoded) :
    Psbt.parse cap hashes psbt.serialize = .ok psbt := by
  rw [Psbt.parse_eq]
  rw [Psbt.serialize_data, decodePsbtWith_encode globalCounts formed (globalCounts_of_decode decodes)]
  simp [bind, Except.bind, decodes, pure, Except.pure]

/-- Every accepted byte string is the serialization of the parsed PSBT,
which is well formed and decodes. -/
theorem Psbt.serialize_parse {bytes : ByteArray} {psbt : Psbt}
    (parsed : Psbt.parse cap hashes bytes = .ok psbt) :
    psbt.serialize = bytes ∧ psbt.WellFormed ∧ ∃ decoded, psbt.decode cap hashes = .ok decoded := by
  rw [Psbt.parse_eq] at parsed
  cases framed : decodePsbtWith globalCounts bytes.data.toList with
  | error error => simp [framed, bind, Except.bind] at parsed
  | ok raw =>
    simp only [framed, bind, Except.bind] at parsed
    cases decodes : raw.decode cap hashes with
    | error error => simp [decodes] at parsed
    | ok decoded =>
      simp only [decodes, pure, Except.pure, Except.ok.injEq] at parsed
      subst parsed
      obtain ⟨encoded, formed, _⟩ := decodePsbtWith_ok globalCounts framed
      refine ⟨?_, formed, decoded, decodes⟩
      apply ByteArray.ext
      rw [Psbt.serialize]
      simp [← encoded]

/-- Parsing a serialization of a parsed PSBT returns it again. -/
theorem Psbt.parse_idempotent {bytes : ByteArray} {psbt : Psbt}
    (parsed : Psbt.parse cap hashes bytes = .ok psbt) : Psbt.parse cap hashes psbt.serialize = .ok psbt := by
  rw [(Psbt.serialize_parse parsed).1]
  exact parsed

end Bitcoin.Psbt
