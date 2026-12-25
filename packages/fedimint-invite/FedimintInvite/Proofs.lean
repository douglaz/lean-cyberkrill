/-
Copyright (c) 2026 lean-cyberkrill developers. Released under the MIT License or the
Apache License 2.0, at your option; see LICENSE-MIT and LICENSE-APACHE.
-/
import FedimintInvite.Codec
import FedimintInvite.ConsensusProofs
import FedimintInvite.EcashProofs

namespace FedimintInvite

theorem bech32m_roundTrip (data : List Bitcoin.Bech32.Symbol)
    (fits : 4 + data.length + 7 ≤ 1023) :
    Bitcoin.Bech32.decode 1023 (Bitcoin.Bech32.encode "fed1" data .bech32m) =
      .ok ("fed1", data, .bech32m) := by
  apply Bitcoin.Bech32.decode_encode
  · decide
  · decide
  · decide
  · decide
  · exact fits

/-- Exact public wrapper length, including its separator and six checksum symbols. -/
theorem bech32m_encodedLength (bytes : ByteArray) :
    (Bitcoin.Bech32.encode "fed1" (Bitcoin.Bech32.convertbits8to5 bytes) .bech32m).length =
      4 + 1 + (bytes.size * 8 + 4) / 5 + 6 := by
  have checksumLength : (Bitcoin.Bech32.createChecksum "fed1"
      (Bitcoin.Bech32.convertbits8to5 bytes) .bech32m).length = 6 := by
    simp [Bitcoin.Bech32.createChecksum]
  simp only [Bitcoin.Bech32.encode, String.length_append, String.length_ofList,
    List.length_map, List.length_append, checksumLength,
    Bitcoin.Bech32.convertbits8to5_length_exact]
  rfl

theorem bech32m_fits_iff (bytes : ByteArray) :
    (Bitcoin.Bech32.encode "fed1" (Bitcoin.Bech32.convertbits8to5 bytes) .bech32m).length ≤ 1023 ↔
      bytes.size ≤ 632 := by
  rw [bech32m_encodedLength]
  omega

/-- Soundness is about checksum symbols in the original trimmed string. -/
theorem bech32m_checksumSound (input : String) (data : List Bitcoin.Bech32.Symbol)
    (success : decodePayload input = .ok data) :
    ∃ chk : List Bitcoin.Bech32.Symbol, chk.length = 6 ∧
      Bitcoin.Bech32.lower (trimInput input) = "fed1" ++ "1" ++
        String.ofList ((data ++ chk).map Bitcoin.Bech32.charOf) ∧
      Bitcoin.Bech32.verifyChecksum .bech32m "fed1" (data ++ chk) = true := by
  unfold decodePayload at success
  cases h : Bitcoin.Bech32.decode 1023 (trimInput input) with
  | error e => simp [h, Except.mapError, bind, Except.bind] at success
  | ok triple =>
    obtain ⟨hrp, data', variant⟩ := triple
    simp only [h, Except.mapError, bind, Except.bind] at success
    split at success
    · simp at success
    · rename_i hrpEq
      split at success
      · simp at success
      · rename_i variantEq
        simp only [Except.ok.injEq] at success
        have hh : hrp = "fed1" := by simpa using hrpEq
        have hv : variant = .bech32m := by simpa using variantEq
        subst hrp
        subst variant
        subst data'
        exact Bitcoin.Bech32.decode_sound 1023 (trimInput input) "fed1" data .bech32m h

private theorem dropWhite (xs : List Char) (all : ∀ c ∈ xs, whiteSpace c = false) :
    xs.dropWhile whiteSpace = xs := by
  cases xs with
  | nil => rfl
  | cons c cs => simp [List.dropWhile, all c (by simp)]

set_option maxRecDepth 4096 in
private theorem alphabet_notWhite :
    ∀ x : Bitcoin.Bech32.Symbol, whiteSpace (Bitcoin.Bech32.charOf x) = false := by decide

private theorem trimInput_of_notWhite (s : String) (all : ∀ c ∈ s.toList, whiteSpace c = false) :
    trimInput s = s := by
  unfold trimInput
  rw [dropWhite _ all, dropWhite _ (by simpa using all), List.reverse_reverse,
    String.ofList_toList]

theorem trimInput_bech32m_encode (data : List Bitcoin.Bech32.Symbol) :
    trimInput (Bitcoin.Bech32.encode "fed1" data .bech32m) =
      Bitcoin.Bech32.encode "fed1" data .bech32m := by
  have all : ∀ c ∈ (Bitcoin.Bech32.encode "fed1" data .bech32m).toList,
      whiteSpace c = false := by
    intro c hc
    simp only [Bitcoin.Bech32.encode, String.toList_append, String.toList_ofList,
      List.mem_append, List.mem_map] at hc
    rcases hc with (hc | hc) | ⟨x, _, rfl⟩
    · have : ∀ c ∈ "fed1".toList, whiteSpace c = false := by decide
      exact this c hc
    · have : ∀ c ∈ "1".toList, whiteSpace c = false := by decide
      exact this c hc
    · exact alphabet_notWhite x
  exact trimInput_of_notWhite _ all

private theorem bech32m_take (data : List Bitcoin.Bech32.Symbol) :
    (Bitcoin.Bech32.encode "fed1" data .bech32m).toList.take 4 = "fed1".toList := by
  simp only [Bitcoin.Bech32.encode, String.toList_append, String.toList_ofList, List.append_assoc]
  change ("fed1".toList ++ _).take "fed1".toList.length = _
  exact List.take_left

/-- `fed1` differs from `fedi` in its fourth character, so no text is both. -/
private theorem bech32m_notPrefixed (data : List Bitcoin.Bech32.Symbol) :
    isPrefixed (Bitcoin.Bech32.encode "fed1" data .bech32m) = false := by
  unfold isPrefixed Base32.stripPrefix?
  rw [ite_eq_right]
  · rfl
  · intro same
    have four := congrArg (List.take 4) same
    rw [← List.map_take, List.take_take, show min 4 8 = 4 from rfl, bech32m_take] at four
    exact absurd four (by decide)

/-- A `fed1…` text that fits means what its payload means. -/
theorem decode_bech32m (bytes : ByteArray)
    (fits : 4 + (Bitcoin.Bech32.convertbits8to5 bytes).length + 7 ≤ 1023) :
    decode (Bitcoin.Bech32.encode "fed1" (Bitcoin.Bech32.convertbits8to5 bytes) .bech32m) =
      decodeConsensus bytes := by
  unfold decode decodePayload
  rw [trimInput_bech32m_encode]
  dsimp only
  rw [bech32m_notPrefixed, ite_eq_right (by decide), bech32m_roundTrip _ fits]
  simp only [Except.mapError, Except.map, bind, Except.bind, ne_eq, not_true_eq_false, ↓reduceIte,
    Bitcoin.Bech32.fesToBytesLax_convertbits8to5]

theorem invite_roundTrip (inv : Invite) (federation : ByteArray)
    (fedSize : federation.size = 32)
    (fedId : inv.federationId = Bitcoin.Hex.encode federation)
    (nonempty : inv.guardians ≠ [])
    (sortedUnique : inv.guardians.Pairwise (fun a b => a.peerId.toNat < b.peerId.toNat))
    (partBound : inv.guardians.length + 1 + inv.apiSecret.toList.length < 2 ^ 64)
    (urlBound : ∀ g ∈ inv.guardians, g.url.toUTF8.size < 2 ^ 64)
    (dataBound : ∀ g ∈ inv.guardians, (guardianData g).length < 2 ^ 64)
    (secretBound : ∀ s ∈ inv.apiSecret, (stringBytes s).length < 2 ^ 64)
    (s : String) (success : encode inv = .ok s) : decode s = .ok inv := by
  have consensus := consensus_roundTrip inv federation fedSize fedId nonempty sortedUnique
    partBound urlBound dataBound secretBound
  unfold encode at success
  cases h : encodeConsensus inv with
  | error e => simp [h, bind, Except.bind] at success
  | ok bytes =>
    simp only [h, bind, Except.bind] at success consensus
    split at success
    · simp [throw] at success
    · rename_i fits
      simp only [pure, Except.pure, Except.ok.injEq] at success
      subst s
      rw [decode_bech32m bytes (by omega), consensus]

private theorem symbol_notWhite (value : Nat) : whiteSpace (Base32.symbol value) = false := by
  by_cases small : value < 32
  · have all : ∀ v : Fin 32, whiteSpace (Base32.symbol v) = false := by decide
    exact all ⟨value, small⟩
  · have past : Base32.alphabet.length ≤ value := Nat.le_of_not_lt small
    simp only [Base32.symbol, List.getD_eq_getElem?_getD, List.getElem?_eq_none past]
    decide

private theorem encodePrefixed_notWhite (bytes : List UInt8) :
    ∀ c ∈ (Base32.encodePrefixed bytes).toList, whiteSpace c = false := by
  intro c hc
  rw [Base32.encodePrefixed, String.toList_ofList] at hc
  rcases List.mem_append.mp hc with h | h
  · have : ∀ c ∈ Base32.prefixChars, whiteSpace c = false := by decide
    exact this c h
  · obtain ⟨v, -, rfl⟩ := List.mem_map.mp h
    exact symbol_notWhite v

/-- Prefixed text that fits means what its payload means. -/
private theorem decode_encodePrefixed (bytes : List UInt8)
    (short : (Base32.encodePrefixed bytes).utf8ByteSize ≤ maxTextBytes) :
    decode (Base32.encodePrefixed bytes) = decodeConsensus ⟨bytes.toArray⟩ := by
  have read := Base32.decodePrefixed_encodePrefixed bytes
  have marked : isPrefixed (Base32.encodePrefixed bytes) = true := by
    unfold Base32.decodePrefixed at read
    unfold isPrefixed
    cases strip : Base32.stripPrefix? (Base32.encodePrefixed bytes).toList with
    | none => simp [strip] at read
    | some _ => rfl
  unfold decode
  rw [trimInput_of_notWhite _ (encodePrefixed_notWhite _)]
  dsimp only
  rw [marked, ite_eq_left rfl, decodePrefixed, ite_eq_right (by omega), read]
  rfl

/-- One payload gives one answer, the invite or the refusal, in either text form. -/
theorem decode_sameReader (bytes : ByteArray) (fits : bytes.size ≤ 632)
    (short : (Base32.encodePrefixed bytes.data.toList).utf8ByteSize ≤ maxTextBytes) :
    decode (Bitcoin.Bech32.encode "fed1" (Bitcoin.Bech32.convertbits8to5 bytes) .bech32m) =
      decode (Base32.encodePrefixed bytes.data.toList) := by
  rw [decode_encodePrefixed _ short, decode_bech32m]
  rw [Bitcoin.Bech32.convertbits8to5_length_exact]
  omega

/-- An invite as Fedimint writes it in prefixed text is read back whole. -/
theorem prefixed_roundTrip (inv : Invite) (federation : ByteArray)
    (fedSize : federation.size = 32)
    (fedId : inv.federationId = Bitcoin.Hex.encode federation)
    (nonempty : inv.guardians ≠ [])
    (sortedUnique : inv.guardians.Pairwise (fun a b => a.peerId.toNat < b.peerId.toNat))
    (partBound : (inviteRawParts inv federation).length < 2 ^ 64)
    (dataBound : ∀ part ∈ inviteRawParts inv federation, part.data.length < 2 ^ 64)
    (urlBound : ∀ g ∈ inv.guardians, g.url.toUTF8.size < 2 ^ 64)
    (secretBound : ∀ s ∈ inv.apiSecret, s.toUTF8.size < 2 ^ 64)
    (short : (encodePrefixedInvite inv federation).utf8ByteSize ≤ maxTextBytes) :
    decode (encodePrefixedInvite inv federation) = .ok inv := by
  unfold encodePrefixedInvite at short ⊢
  rw [decode_encodePrefixed _ short, decodeConsensus,
    parseParts_ok_iff.mpr ⟨rfl, partBound, inviteRawParts_bounded inv federation dataBound⟩]
  simp only [bind, Except.bind]
  rw [inviteOfParts_inviteRawParts inv federation fedSize fedId nonempty sortedUnique urlBound
    secretBound]
  rfl

/-- Prefixed ecash text means what its payload means: nothing is lost or added on the way. -/
theorem ecash_decode_encodePrefixed (bytes : List UInt8)
    (short : (Base32.encodePrefixed bytes).utf8ByteSize ≤ maxTextBytes) :
    Ecash.decode (Base32.encodePrefixed bytes) = Ecash.decodeBytes bytes := by
  have keep : (Base32.encodePrefixed bytes).toList.filter (!whiteSpace ·) =
      (Base32.encodePrefixed bytes).toList :=
    List.filter_eq_self.mpr fun c hc => by simp [encodePrefixed_notWhite bytes c hc]
  unfold Ecash.decode
  rw [ite_eq_right (by omega)]
  dsimp only
  rw [keep, Base32.decodePrefixed_encodePrefixed]

end FedimintInvite
