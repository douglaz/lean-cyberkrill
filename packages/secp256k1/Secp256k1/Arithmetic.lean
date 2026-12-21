/-
Copyright (c) 2026 lean-cyberkrill developers. Released under the MIT License or the
Apache License 2.0, at your option; see LICENSE-MIT and LICENSE-APACHE.
-/

import Init.Omega
import Init.Data.ByteArray.Lemmas
import Init.Data.UInt.Lemmas

namespace Secp256k1

/-- Field prime. -/
def p : Nat := 0xFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFEFFFFFC2F

/-- Order of the generator. -/
def n : Nat := 0xFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFEBAAEDCE6AF48A03BBFD25E8CD0364141

def readBE (bytes : @& ByteArray) (start count : Nat) : Nat :=
  bytes.data.foldl (fun value byte => value * 256 + byte.toNat) 0 start (start + count)

private def writeBE : Nat → Nat → ByteArray
  | 0, _ => ByteArray.empty
  | count + 1, value => (writeBE count (value / 256)).push (value % 256).toUInt8

def bytes32 (value : Nat) : ByteArray := writeBE 32 value

def bigEndian (bytes : ByteArray) : Nat :=
  bytes.data.foldl (fun value byte => value * 256 + byte.toNat) 0

theorem readBE_extract (bytes : ByteArray) (start count : Nat) :
    readBE bytes start count = bigEndian (bytes.extract start (start + count)) := by
  rw [readBE, bigEndian, ByteArray.data_extract, Array.foldl_eq_foldl_extract]

private theorem writeBE_size (count value : Nat) : (writeBE count value).size = count := by
  induction count generalizing value with
  | zero => rfl
  | succ count ih => simp [writeBE, ByteArray.size_push, ih]

private theorem writeBE_roundTrip (count value : Nat) (fits : value < 256 ^ count) :
    bigEndian (writeBE count value) = value := by
  induction count generalizing value with
  | zero =>
    have h : value = 0 := by simpa using fits
    subst value
    rfl
  | succ count ih =>
    have h : value / 256 < 256 ^ count :=
      (Nat.div_lt_iff_lt_mul (by decide)).mpr (by simpa only [Nat.pow_succ] using fits)
    simp only [writeBE, bigEndian, ByteArray.push, Array.foldl_push, Nat.toUInt8,
      UInt8.toNat_ofNat', Nat.reducePow, Nat.mod_mod]
    change bigEndian (writeBE count (value / 256)) * 256 + value % 256 = value
    rw [ih _ h, Nat.mul_comm, Nat.div_add_mod]

theorem bytes32_spec (value : Nat) (fits : value < 2 ^ 256) :
    (bytes32 value).size = 32 ∧ bigEndian (bytes32 value) = value :=
  ⟨writeBE_size .., writeBE_roundTrip 32 value fits⟩

private def powLoop (modulus : Nat) : Nat → Nat → Nat → Nat → Nat
  | 0, _, _, acc => acc
  | fuel + 1, base, exponent, acc =>
    let acc := if exponent % 2 = 1 then acc * base % modulus else acc
    powLoop modulus fuel (base * base % modulus) (exponent / 2) acc

/-- Binary modular exponentiation for exponents below 2^256. -/
def powMod256 (base exponent modulus : Nat) : Nat :=
  powLoop modulus 256 (base % modulus) exponent (1 % modulus)

private theorem mul_pow_mod (acc base exponent modulus : Nat) :
    (acc * (base % modulus) ^ exponent) % modulus = (acc * base ^ exponent) % modulus := by
  calc
    _ = (acc * ((base % modulus) ^ exponent % modulus)) % modulus :=
      (Nat.mul_mod_mod ..).symm
    _ = _ := by rw [← Nat.pow_mod, Nat.mul_mod_mod]

private theorem powLoop_spec (modulus fuel base exponent acc : Nat)
    (fits : exponent < 2 ^ fuel) (reduced : acc % modulus = acc) :
    powLoop modulus fuel base exponent acc = (acc * base ^ exponent) % modulus := by
  induction fuel generalizing base exponent acc with
  | zero =>
    have zeroExp : exponent = 0 := by simpa using fits
    simp [powLoop, zeroExp, reduced]
  | succ fuel ih =>
    have halfFits : exponent / 2 < 2 ^ fuel :=
      (Nat.div_lt_iff_lt_mul (by decide)).mpr (by simpa [Nat.pow_succ] using fits)
    by_cases odd : exponent % 2 = 1
    · have bits : 1 + 2 * (exponent / 2) = exponent := by omega
      have squared : (base * base) ^ (exponent / 2) = base ^ (2 * (exponent / 2)) := by
        rw [Nat.pow_mul, Nat.pow_two]
      have factor : base * base ^ (2 * (exponent / 2)) = base ^ exponent := by
        calc
          _ = base ^ (1 + 2 * (exponent / 2)) := by rw [Nat.pow_add, Nat.pow_one]
          _ = _ := by rw [bits]
      rw [powLoop, ite_eq_left odd, ih _ _ _ halfFits (Nat.mod_mod ..), mul_pow_mod,
        Nat.mod_mul_mod, squared, Nat.mul_assoc, factor]
    · have bits : 2 * (exponent / 2) = exponent := by omega
      rw [powLoop, ite_eq_right odd, ih _ _ _ halfFits reduced, mul_pow_mod,
        ← Nat.pow_two, ← Nat.pow_mul, bits]

theorem powMod256_spec (base exponent modulus : Nat) (fits : exponent < 2 ^ 256) :
    powMod256 base exponent modulus = base ^ exponent % modulus := by
  rw [powMod256, powLoop_spec _ _ _ _ _ fits (Nat.mod_mod ..), Nat.mod_mul_mod, Nat.one_mul,
    ← Nat.pow_mod]

def inverseCandidate (value modulus : Nat) : Nat :=
  powMod256 value (modulus - 2) modulus

theorem inverseCandidate_spec (value modulus exponent : Nat) (h : exponent + 2 = modulus) :
    inverseCandidate value modulus = powMod256 value exponent modulus := by
  rw [inverseCandidate, ← h, Nat.add_sub_cancel]

def curveRhs (x : Nat) : Nat := (x * x % p * x + 7) % p

structure Affine where
  x : Nat
  y : Nat
  deriving DecidableEq

def Affine.onCurve (point : Affine) : Prop :=
  point.x < p ∧ point.y < p ∧ point.y * point.y % p = curveRhs point.x

instance (point : Affine) : Decidable point.onCurve := by
  unfold Affine.onCurve
  infer_instance

def generator : Affine :=
  ⟨0x79BE667EF9DCBBAC55A06295CE870B07029BFCDB2DCE28D959F2815B16F81798,
   0x483ADA7726A3C4655DA4FBFC0E1108A8FD17B448A68554199C47D08FFB10D4B8⟩

def rootCandidate (x : Nat) : Nat := powMod256 (curveRhs x) ((p + 1) / 4) p

theorem rootCandidate_spec (x : Nat) :
    rootCandidate x = curveRhs x ^ ((p + 1) / 4) % p :=
  powMod256_spec _ _ _ (by decide)

theorem rootCandidate_lt (x : Nat) : rootCandidate x < p := by
  rw [rootCandidate_spec]
  exact Nat.mod_lt _ (by decide)

def parityRoot (x parity : Nat) : Nat :=
  let y := rootCandidate x
  if y % 2 = parity then y else p - y

attribute [local irreducible] rootCandidate

theorem parityRoot_spec (x parity : Nat) :
    if rootCandidate x % 2 = parity then parityRoot x parity = rootCandidate x
    else parityRoot x parity + rootCandidate x = p := by
  have bound := rootCandidate_lt x
  by_cases h : rootCandidate x % 2 = parity
  · simp only [parityRoot, ite_eq_left h]
  · rw [ite_eq_right h, parityRoot, ite_eq_right h]
    omega

def liftX (x parity : Nat) : Option Affine :=
  let point : Affine := ⟨x, parityRoot x parity⟩
  if point.onCurve ∧ point.y % 2 = parity then some point else none

structure Jacobian where
  x : Nat
  y : Nat
  z : Nat
  deriving DecidableEq

namespace Jacobian

def infinity : Jacobian := ⟨0, 1, 0⟩

def ofAffine (q : Affine) : Jacobian := ⟨q.x, q.y, 1⟩

private def sub (a b : Nat) : Nat := (a + p - b % p) % p

private def mul (a b : Nat) : Nat := a * b % p

private def sq (a : Nat) : Nat := mul a a

/-- Doubling in Jacobian coordinates for a curve with a = 0. -/
def double (q : Jacobian) : Jacobian :=
  if q.z = 0 ∨ q.y = 0 then infinity else
    let yy := sq q.y
    let s := mul 4 (mul q.x yy)
    let m := mul 3 (sq q.x)
    let x := sub (sq m) (2 * s)
    ⟨x, sub (mul m (sub s x)) (8 * sq yy), mul (2 * q.y) q.z⟩

/-- Bring both points to a common projective scale before comparing coordinates. -/
def add (a b : Jacobian) : Jacobian :=
  if a.z = 0 then b else if b.z = 0 then a else
    let za := sq a.z
    let zb := sq b.z
    let u := mul a.x zb
    let v := mul b.x za
    let s := mul a.y (mul zb b.z)
    let t := mul b.y (mul za a.z)
    if u = v then
      if s = t then double a else infinity
    else
      let h := sub v u
      let r := sub t s
      let hh := sq h
      let hhh := mul h hh
      let uhh := mul u hh
      let x := sub (sq r) (hhh + 2 * uhh)
      ⟨x, sub (mul r (sub uhh x)) (mul s hhh), mul h (mul a.z b.z)⟩

private def jointScan (g q both : Jacobian) (u v : Nat) :
    Nat → Jacobian → Jacobian
  | 0, acc => acc
  | i + 1, acc =>
    let doubled := double acc
    let next := match u.testBit i, v.testBit i with
      | false, false => doubled
      | true, false => add doubled g
      | false, true => add doubled q
      | true, true => add doubled both
    jointScan g q both u v i next

/-- Shamir's trick with the fixed generator and one other point. Scalars are reduced by callers. -/
def jointMul (u v : Nat) (q : Affine) : Jacobian :=
  let g := ofAffine generator
  let q := ofAffine q
  jointScan g q (add g q) u v 256 infinity

/-- Refuse infinity and check the affine image before returning public coordinates. -/
def toAffine (q : Jacobian) : Option Affine :=
  if q.z = 0 then none else
    let zi := inverseCandidate q.z p
    let zi2 := sq zi
    let point : Affine := ⟨mul q.x zi2, mul q.y (mul zi2 zi)⟩
    if q.z * zi % p = 1 ∧ point.onCurve then some point else none

/-- Canonical coordinates satisfying the projective tangent equations for a = 0. -/
def DoubleSpec (q out : Jacobian) : Prop :=
  if q.z = 0 ∨ q.y = 0 then out = ⟨0, 1, 0⟩ else
    let s := 4 * q.x * q.y * q.y
    let m := 3 * q.x * q.x
    out.x < p ∧ out.y < p ∧ out.z = 2 * q.y * q.z % p ∧
    (out.x + 2 * s) % p = m * m % p ∧
    (out.y + m * out.x + 8 * (q.y * q.y) ^ 2) % p = m * s % p

/-- Canonical coordinates satisfying the projective secant equations at a common scale. -/
def AddSpec (a b out : Jacobian) : Prop :=
  if a.z = 0 then out = b else if b.z = 0 then out = a else
    let u := a.x * b.z ^ 2
    let v := b.x * a.z ^ 2
    let s := a.y * b.z ^ 3
    let t := b.y * a.z ^ 3
    if u % p = v % p then
      if s % p = t % p then DoubleSpec a out else out = ⟨0, 1, 0⟩
    else
      ∃ h r, h < p ∧ r < p ∧ (h + u) % p = v % p ∧ (r + s) % p = t % p ∧
        out.x < p ∧ out.y < p ∧ out.z = h * a.z * b.z % p ∧
        (out.x + h ^ 3 + 2 * u * h ^ 2) % p = r ^ 2 % p ∧
        (out.y + r * out.x + s * h ^ 3) % p = r * (u * h ^ 2) % p

private theorem sub_add (a b : Nat) : (sub a b + b) % p = a % p := by
  have hb : b % p < p := Nat.mod_lt _ (by decide)
  have h : a + p - b % p + b % p = a + p := by omega
  calc
    _ = (sub a b + b % p) % p := (Nat.add_mod_mod ..).symm
    _ = a % p := by rw [sub, Nat.mod_add_mod, h, Nat.add_mod_right]

private theorem sub_lt (a b : Nat) : sub a b < p := Nat.mod_lt _ (by decide)

private theorem sub_mul_add (r a b : Nat) :
    (r * sub a b + r * b) % p = r * a % p := by
  rw [← Nat.mul_add, ← Nat.mul_mod_mod, sub_add, Nat.mul_mod_mod]

private theorem add_mod_congr {a b c d : Nat} (ha : a % p = c % p) (hb : b % p = d % p) :
    (a + b) % p = (c + d) % p := by
  rw [Nat.add_mod a b, Nat.add_mod c d, ha, hb]

theorem double_spec (q : Jacobian) : DoubleSpec q (double q) := by
  unfold DoubleSpec double
  split
  · rfl
  · dsimp only
    let s := mul 4 (mul q.x (sq q.y))
    let m := mul 3 (sq q.x)
    let x := sub (sq m) (2 * s)
    refine ⟨sub_lt .., sub_lt .., rfl, ?_, ?_⟩
    · calc
        _ = (x + 2 * s) % p := add_mod_congr rfl (by
          simp only [s, sq, mul, Nat.mul_assoc, Nat.mul_mod_mod])
        _ = _ := by
          simpa only [x, sq, m, mul, Nat.mul_mod_mod, Nat.mod_mul_mod, Nat.mod_mod,
            Nat.mul_assoc] using sub_add (sq m) (2 * s)
    · have h : (sub (mul m (sub s x)) (8 * sq (sq q.y)) + m * x + 8 * sq (sq q.y)) % p =
          (m * s) % p := by
        rw [Nat.add_right_comm, ← Nat.mod_add_mod, sub_add, Nat.mod_add_mod, mul,
          Nat.mod_add_mod, sub_mul_add]
      calc
        _ = (sub (mul m (sub s x)) (8 * sq (sq q.y)) + m * x + 8 * sq (sq q.y)) % p :=
          add_mod_congr (add_mod_congr rfl (by
            change ((3 * q.x * q.x) * x) % p = (m * x) % p
            simp only [m, sq, mul, Nat.mul_assoc, Nat.mod_mul_mod, Nat.mul_mod_mod]))
            (by simp only [sq, mul, Nat.mul_mod_mod, Nat.mod_mul_mod, Nat.mul_assoc, Nat.pow_two])
        _ = _ := by
          simpa only [m, s, sq, mul, Nat.mul_mod_mod, Nat.mod_mul_mod, Nat.mul_assoc] using h

private theorem secant_equations (u s h r : Nat) :
    let hhh := mul h (sq h)
    let uhh := mul (u % p) (sq h)
    let x := sub (sq r) (hhh + 2 * uhh)
    let y := sub (mul r (sub uhh x)) (mul (s % p) hhh)
    (x + h ^ 3 + 2 * u * h ^ 2) % p = r ^ 2 % p ∧
    (y + r * x + s * h ^ 3) % p = r * (u * h ^ 2) % p := by
  dsimp only
  let hhh := mul h (sq h)
  let uhh := mul (u % p) (sq h)
  let x := sub (sq r) (hhh + 2 * uhh)
  let y := sub (mul r (sub uhh x)) (mul (s % p) hhh)
  constructor
  · calc
      _ = (x + hhh + 2 * uhh) % p := add_mod_congr
        (add_mod_congr rfl (by simp only [hhh, mul, sq, Nat.pow_succ, Nat.pow_zero,
          Nat.one_mul, Nat.mod_mod, Nat.mul_mod_mod, Nat.mul_assoc]))
        (by
          calc
            _ = (2 * ((u * (h * h)) % p)) % p := by
              rw [Nat.mul_mod_mod, Nat.mul_assoc, Nat.pow_two]
            _ = _ := by
              rw [Nat.mul_mod u (h * h) p]
              rfl)
      _ = _ := by rw [Nat.add_assoc, sub_add, sq, mul, Nat.mod_mod, Nat.pow_two]
  · calc
      _ = (y + r * x + mul (s % p) hhh) % p := add_mod_congr rfl
        (by simp only [hhh, mul, sq, Nat.mod_mod, Nat.pow_succ, Nat.pow_zero, Nat.one_mul,
          Nat.mod_mul_mod, Nat.mul_mod_mod, Nat.mul_assoc])
      _ = (r * uhh) % p := by
        rw [Nat.add_right_comm, ← Nat.mod_add_mod, sub_add, Nat.mod_add_mod, mul,
          Nat.mod_add_mod, sub_mul_add]
      _ = _ := by simp only [uhh, mul, sq, Nat.pow_two, Nat.mul_mod_mod, Nat.mod_mul_mod]

theorem add_spec (a b : Jacobian) : AddSpec a b (add a b) := by
  unfold AddSpec add
  split
  · rfl
  · split
    · rfl
    · simp only [mul, sq, Nat.mod_mul_mod, Nat.mul_mod_mod, Nat.pow_succ, Nat.pow_zero,
        Nat.one_mul, Nat.mul_assoc]
      split
      · split
        · exact double_spec a
        · rfl
      · dsimp only
        let u := a.x * (b.z * b.z)
        let v := b.x * (a.z * a.z)
        let s := a.y * (b.z * (b.z * b.z))
        let t := b.y * (a.z * (a.z * a.z))
        let h := sub (v % p) (u % p)
        let r := sub (t % p) (s % p)
        refine ⟨h, r, sub_lt .., sub_lt .., ?_, ?_, sub_lt .., sub_lt .., rfl, ?_, ?_⟩
        · simpa only [h, u, v, Nat.mod_mod, Nat.add_mod_mod] using sub_add (v % p) (u % p)
        · simpa only [r, s, t, Nat.mod_mod, Nat.add_mod_mod] using sub_add (t % p) (s % p)
        · simpa only [sq, mul, h, r, u, v, Nat.pow_succ, Nat.pow_zero, Nat.one_mul,
            Nat.mul_assoc, Nat.mod_mul_mod, Nat.mul_mod_mod] using (secant_equations u s h r).1
        · simpa only [sq, mul, h, r, u, v, s, t, Nat.pow_succ, Nat.pow_zero, Nat.one_mul,
            Nat.mul_assoc, Nat.mod_mul_mod, Nat.mul_mod_mod] using (secant_equations u s h r).2

def ScanStep (g q both : Jacobian) (u v : Nat) (i : Nat)
    (doubled next : Jacobian) : Prop :=
  match u.testBit i, v.testBit i with
  | false, false => next = doubled
  | true, false => AddSpec doubled g next
  | false, true => AddSpec doubled q next
  | true, true => AddSpec doubled both next

/-- Most-significant-bit-first joint multiplication. A step doubles then adds the selected
point, using the precomputed sum when both bits are set. -/
inductive ScanSpec (g q both : Jacobian) (u v : Nat) : Nat → Jacobian → Jacobian → Prop where
  | done (acc : Jacobian) : ScanSpec g q both u v 0 acc acc
  | step {i : Nat} {acc doubled next out : Jacobian} :
      DoubleSpec acc doubled → ScanStep g q both u v i doubled next →
      ScanSpec g q both u v i next out → ScanSpec g q both u v (i + 1) acc out

theorem scanSpec_zero (g q both acc out : Jacobian) (u v : Nat) :
    ScanSpec g q both u v 0 acc out ↔ out = acc := by
  constructor
  · intro h
    cases h
    rfl
  · rintro rfl
    exact .done _

theorem scanSpec_succ (g q both acc out : Jacobian) (u v i : Nat) :
    ScanSpec g q both u v (i + 1) acc out ↔
      ∃ doubled next, DoubleSpec acc doubled ∧ ScanStep g q both u v i doubled next ∧
        ScanSpec g q both u v i next out := by
  constructor
  · intro h
    cases h with
    | step doubled selected tail => exact ⟨_, _, doubled, selected, tail⟩
  · rintro ⟨_, _, doubled, selected, tail⟩
    exact .step doubled selected tail

def JointSpec (u v : Nat) (q : Affine) (out : Jacobian) : Prop :=
  let g : Jacobian := ⟨generator.x, generator.y, 1⟩
  let qp : Jacobian := ⟨q.x, q.y, 1⟩
  ∃ both, AddSpec g qp both ∧ ScanSpec g qp both u v 256 ⟨0, 1, 0⟩ out

private theorem jointScan_spec (g q both : Jacobian) (u v i : Nat) (acc : Jacobian) :
    ScanSpec g q both u v i acc (jointScan g q both u v i acc) := by
  induction i generalizing acc with
  | zero => exact .done _
  | succ i ih =>
    rw [jointScan]
    refine .step (double_spec acc) ?_ (ih _)
    unfold ScanStep
    cases u.testBit i <;> cases v.testBit i <;> first | rfl | apply add_spec

attribute [local irreducible] jointScan AddSpec

theorem jointMul_spec (u v : Nat) (q : Affine) : JointSpec u v q (jointMul u v q) := by
  unfold jointMul JointSpec
  dsimp only [ofAffine, infinity]
  refine ⟨add ⟨generator.x, generator.y, 1⟩ ⟨q.x, q.y, 1⟩, ?_, ?_⟩
  · exact add_spec ⟨generator.x, generator.y, 1⟩ ⟨q.x, q.y, 1⟩
  · apply jointScan_spec

end Jacobian
end Secp256k1
