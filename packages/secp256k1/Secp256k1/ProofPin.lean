/-
Copyright (c) 2026 lean-cyberkrill developers. Released under the MIT License or the
Apache License 2.0, at your option; see LICENSE-MIT and LICENSE-APACHE.
-/

import Secp256k1.DerProofs
import Secp256k1.EcdsaProofs

namespace Secp256k1

/-! The public results and the predicates used to state them. -/

example : p = 0xFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFEFFFFFC2F := rfl
example : n = 0xFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFEBAAEDCE6AF48A03BBFD25E8CD0364141 := rfl

example : @readBE = fun bytes start count =>
    bytes.foldl (fun value byte => value * 256 + byte.toNat) 0 start (start + count) := rfl

example : @Der.byte = fun input offset => (input[offset]?.getD 0).toNat := rfl

example : @Der.LengthAt = fun input offset len body =>
    (offset < input.size ∧ Der.byte input offset < 128 ∧
      len = Der.byte input offset ∧ body = offset + 1) ∨
    (128 < Der.byte input offset ∧ Der.byte input offset < 255 ∧
      body = offset + 1 + Der.byte input offset % 128 ∧ body ≤ input.size ∧
      Der.byte input (offset + 1) ≠ 0 ∧ 128 ≤ len ∧
      len = readBE input (offset + 1) (Der.byte input offset % 128)) := rfl

example : @Der.MinimalInteger = fun input body len =>
    0 < len ∧ (1 < len → (Der.byte input body ≠ 0 ∨ 128 ≤ Der.byte input (body + 1)) ∧
      (Der.byte input body ≠ 255 ∨ Der.byte input (body + 1) < 128)) := rfl

example : @Der.IntegerAt = fun input offset next =>
    offset < input.size ∧ Der.byte input offset = 2 ∧
      ∃ len body, Der.LengthAt input (offset + 1) len body ∧
        Der.MinimalInteger input body len ∧ next = body + len ∧ next ≤ input.size := rfl

example : @Der.Signature = fun input =>
    0 < input.size ∧ Der.byte input 0 = 48 ∧
      ∃ len body middle, Der.LengthAt input 1 len body ∧ body + len = input.size ∧
        Der.IntegerAt input body middle ∧ Der.IntegerAt input middle input.size := rfl

example : @sec1Tag = fun key => (key[0]?.getD 0).toNat := rfl
example : @sec1X = fun key => readBE key 1 32 := rfl
example : @sec1Y = fun key => readBE key 33 32 := rfl

example : @compressedFormat = fun key =>
    key.size = 33 ∧ (sec1Tag key = 2 ∨ sec1Tag key = 3) := rfl

example : @uncompressedFormat = fun key => key.size = 65 ∧ sec1Tag key = 4 := rfl

example : @hybridFormat = fun key =>
    key.size = 65 ∧ (sec1Tag key = 6 ∨ sec1Tag key = 7) ∧ sec1Tag key % 2 = sec1Y key % 2 := rfl

example : @curveRhs = fun x => (x * x % p * x + 7) % p := rfl

example : @Affine.onCurve = fun q =>
    q.x < p ∧ q.y < p ∧ q.y * q.y % p = curveRhs q.x := rfl

example : @rootCandidate = fun x => powMod256 (curveRhs x) ((p + 1) / 4) p := rfl

example : @parityRoot = fun x parity =>
    if rootCandidate x % 2 = parity then rootCandidate x else p - rootCandidate x := rfl

example : @scalarR = fun signature => readBE signature 0 32 := rfl
example : @scalarS = fun signature => readBE signature 32 32 := rfl
example : @digestScalar = fun hash => readBE hash 0 32 % n := rfl

example : @compactInputs = fun hash signature =>
    hash.size = 32 ∧ signature.size = 64 ∧
      0 < scalarR signature ∧ scalarR signature < n ∧
      0 < scalarS signature ∧ scalarS signature < n := rfl

example : @recoveryX = fun signature recid =>
    scalarR signature + if recid.toNat / 2 = 1 then n else 0 := rfl

example : @verifyPoint = fun hash signature q si =>
    (Jacobian.jointMul (digestScalar hash * si % n) (scalarR signature * si % n) q).toAffine := rfl

example : @recoverPoint = fun hash signature rPoint ri =>
    (Jacobian.jointMul ((n - digestScalar hash) * ri % n)
      (scalarS signature * ri % n) rPoint).toAffine := rfl

example : @encodeCompressed = fun q =>
    (ByteArray.empty.push (2 + (q.y % 2).toUInt8)) ++ bytes32 q.x := rfl

example : type_of% @isValidDerSignature_iff = (∀ (sig : ByteArray),
    isValidDerSignature sig = true ↔ Der.Signature sig) := rfl

example : type_of% @der_refuses_empty = (∀ (sig : ByteArray) (_empty : sig.size = 0),
    isValidDerSignature sig = false) := rfl

example : type_of% @der_refuses_tag = (∀ (sig : ByteArray) (_tag : Der.byte sig 0 ≠ 48),
    isValidDerSignature sig = false) := rfl

example : type_of% @der_refuses_trailing = (∀ (sig : ByteArray) (len body : Nat)
    (_length : Der.LengthAt sig 1 len body) (_trailing : body + len < sig.size),
    isValidDerSignature sig = false) := rfl

example : type_of% @der_refuses_length_byte = (∀ (sig : ByteArray)
    (_bad : Der.byte sig 1 = 128 ∨ Der.byte sig 1 = 255),
    isValidDerSignature sig = false) := rfl

example : type_of% @der_refuses_integer_padding = (∀ (sig : ByteArray) (len body offset intLen intBody : Nat)
    (_outer : Der.LengthAt sig 1 len body)
    (_atInteger : offset = body ∨ ∃ next, Der.IntegerAt sig body next ∧ offset = next)
    (_inner : Der.LengthAt sig (offset + 1) intLen intBody) (_long : 1 < intLen)
    (_padding : (Der.byte sig intBody = 0 ∧ Der.byte sig (intBody + 1) < 128) ∨
      (Der.byte sig intBody = 255 ∧ 128 ≤ Der.byte sig (intBody + 1))),
    isValidDerSignature sig = false) := rfl

example : type_of% @parseStrict_iff = (∀ (key : ByteArray) (q : Affine),
    parseStrict key = some q ↔
      (compressedFormat key ∧ q = ⟨sec1X key, parityRoot (sec1X key) (sec1Tag key % 2)⟩ ∧
        q.onCurve ∧ q.y % 2 = sec1Tag key % 2) ∨
      (uncompressedFormat key ∧ q = ⟨sec1X key, sec1Y key⟩ ∧ q.onCurve)) := rfl

example : type_of% @isValidPubkey_iff = (∀ (key : ByteArray),
    isValidPubkey key = true ↔
      (compressedFormat key ∧
        (⟨sec1X key, parityRoot (sec1X key) (sec1Tag key % 2)⟩ : Affine).onCurve ∧
        parityRoot (sec1X key) (sec1Tag key % 2) % 2 = sec1Tag key % 2) ∨
      (uncompressedFormat key ∧ (⟨sec1X key, sec1Y key⟩ : Affine).onCurve)) := rfl

example : type_of% @pubkey_refuses_hybrid = (∀ (key : ByteArray) (_tag : sec1Tag key = 6 ∨ sec1Tag key = 7),
    isValidPubkey key = false) := rfl

example : type_of% @pubkey_refuses_length = (∀ (key : ByteArray) (_short : key.size ≠ 33) (_long : key.size ≠ 65),
    isValidPubkey key = false) := rfl

example : type_of% @isValidXOnlyPubkey_iff = (∀ (key : ByteArray),
    isValidXOnlyPubkey key = true ↔
      key.size = 32 ∧ readBE key 0 32 < p ∧
      rootCandidate (readBE key 0 32) * rootCandidate (readBE key 0 32) % p =
        curveRhs (readBE key 0 32)) := rfl

example : type_of% @compress_valid_identity = (∀ (key : ByteArray) (_size : key.size = 33)
    (_valid : isValidPubkey key = true),
    compressPubkey key = some key) := rfl

example : type_of% @compress_sound = (∀ (key out : ByteArray) (_h : compressPubkey key = some out),
    out.size = 33 ∧ isValidPubkey out = true ∧ compressPubkey out = some out) := rfl

example : type_of% @compress_refuses_hybrid_parity = (∀ (key : ByteArray)
    (_tag : sec1Tag key = 6 ∨ sec1Tag key = 7) (_wrong : sec1Tag key % 2 ≠ sec1Y key % 2),
    compressPubkey key = none) := rfl

example : type_of% @Jacobian.toAffine_sound = (∀ (q : Jacobian) (point : Affine) (_h : q.toAffine = some point),
    q.z ≠ 0 ∧ q.z * inverseCandidate q.z p % p = 1 ∧ point.onCurve) := rfl

example : type_of% @verify_iff = (∀ (hash signature key : ByteArray),
    verify hash signature key = true ↔
      compactInputs hash signature ∧ scalarS signature ≤ n / 2 ∧
      scalarS signature * inverseCandidate (scalarS signature) n % n = 1 ∧
      ∃ q point, parseStrict key = some q ∧
        verifyPoint hash signature q (inverseCandidate (scalarS signature) n) = some point ∧
        point.x % n = scalarR signature) := rfl

example : type_of% @verify_refuses = (∀ (hash signature key : ByteArray)
    (_invalid : ¬compactInputs hash signature ∨ n / 2 < scalarS signature ∨
      isValidPubkey key = false),
    verify hash signature key = false) := rfl

example : type_of% @verify_sound = (∀ (hash signature key : ByteArray) (_h : verify hash signature key = true),
    compactInputs hash signature ∧ scalarS signature ≤ n / 2 ∧
    ∃ si q point, scalarS signature * si % n = 1 ∧ parseStrict key = some q ∧
      (Jacobian.jointMul (digestScalar hash * si % n) (scalarR signature * si % n) q).toAffine =
        some point ∧ point.onCurve ∧ point.x % n = scalarR signature) := rfl

example : type_of% @recover_iff = (∀ (hash signature : ByteArray) (recid : UInt8) (out : ByteArray),
    recover hash signature recid = some out ↔
      compactInputs hash signature ∧ recid.toNat ≤ 3 ∧
      scalarR signature * inverseCandidate (scalarR signature) n % n = 1 ∧
      ∃ rPoint q, liftX (recoveryX signature recid) (recid.toNat % 2) = some rPoint ∧
        recoverPoint hash signature rPoint (inverseCandidate (scalarR signature) n) = some q ∧
        checkedCompressed (encodeCompressed q) = some out) := rfl

example : type_of% @recover_sound = (∀ (hash signature : ByteArray) (recid : UInt8) (out : ByteArray)
    (_h : recover hash signature recid = some out),
    compactInputs hash signature ∧ recid.toNat ≤ 3 ∧ out.size = 33 ∧ isValidPubkey out = true ∧
    ∃ ri rPoint q, rPoint.x = recoveryX signature recid ∧ rPoint.onCurve ∧
      rPoint.y % 2 = recid.toNat % 2 ∧ scalarR signature * ri % n = 1 ∧
      recoverPoint hash signature rPoint ri = some q ∧ q.onCurve ∧ out = encodeCompressed q) := rfl

example : type_of% @recover_refuses = (∀ (hash signature : ByteArray) (recid : UInt8)
    (_invalid : ¬compactInputs hash signature ∨ 3 < recid.toNat ∨ p ≤ recoveryX signature recid),
    recover hash signature recid = none) := rfl

example : type_of% @powMod256_spec = (∀ (base exponent modulus : Nat), exponent < 2 ^ 256 →
    powMod256 base exponent modulus = base ^ exponent % modulus) := rfl

example : type_of% @rootCandidate_spec = (∀ x : Nat,
    rootCandidate x = curveRhs x ^ ((p + 1) / 4) % p) := rfl

example : type_of% @isValidXOnlyPubkey_sound = (∀ key : ByteArray,
    isValidXOnlyPubkey key = true →
    key.size = 32 ∧ ∃ y, (⟨readBE key 0 32, y⟩ : Affine).onCurve) := rfl

example : type_of% @checkedCompressed_iff = (∀ encoded out : ByteArray,
    checkedCompressed encoded = some out ↔
      encoded.size = 33 ∧ isValidPubkey encoded = true ∧ out = encoded) := rfl

example : type_of% @liftX_iff = (∀ (x parity : Nat) (q : Affine),
    liftX x parity = some q ↔ q = ⟨x, parityRoot x parity⟩ ∧ q.onCurve ∧ q.y % 2 = parity) := rfl

example : type_of% @compress_hybrid_iff = (∀ key out : ByteArray,
    (sec1Tag key = 6 ∨ sec1Tag key = 7) →
    (compressPubkey key = some out ↔
      hybridFormat key ∧ (⟨sec1X key, sec1Y key⟩ : Affine).onCurve ∧
        checkedCompressed ((ByteArray.empty.push (2 + (sec1Y key % 2).toUInt8)) ++
          key.extract 1 33) = some out)) := rfl

end Secp256k1
