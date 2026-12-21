/-
Copyright (c) 2026 lean-cyberkrill developers. Released under the MIT License or the
Apache License 2.0, at your option; see LICENSE-MIT and LICENSE-APACHE.
-/

import Init.Omega

namespace Secp256k1

/-- Field prime. -/
def p : Nat := 0xFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFEFFFFFC2F

/-- Order of the generator. -/
def n : Nat := 0xFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFEBAAEDCE6AF48A03BBFD25E8CD0364141

def readBE (bytes : @& ByteArray) (start count : Nat) : Nat :=
  bytes.foldl (fun value byte => value * 256 + byte.toNat) 0 start (start + count)

def bytes32 (value : Nat) : ByteArray := Id.run do
  let mut out := ByteArray.empty
  for i in [:32] do
    out := out.push ((value >>> (8 * (31 - i))) % 256).toUInt8
  return out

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

end Jacobian
end Secp256k1
