/-
Copyright (c) 2026 lean-cyberkrill developers. Released under the MIT License or the
Apache License 2.0, at your option; see LICENSE-MIT and LICENSE-APACHE.
-/
import Sha256.Hash

/-! # Statement pins

Each `rfl` fixes the exact elaborated statement of a headline theorem, so an
edit that weakens, strengthens or redirects it fails the build. Definitions a
statement depends on are pinned too where weakening them would weaken it.
The examples at the end run the FIPS 180-4 one-block sample in the kernel. -/

namespace Sha256

example : type_of% @hash_spec = (∀ msg : ByteArray,
    (hash msg).data.toList = Spec.sha256_bytes msg.data.toList) := rfl

example : type_of% @hash_size = (∀ msg : ByteArray, (hash msg).size = 32) := rfl

example : type_of% @sha256d_spec = (∀ msg : ByteArray,
    (sha256d msg).data.toList = Spec.sha256_bytes (Spec.sha256_bytes msg.data.toList)) := rfl

example : hash "abc".toUTF8 = ⟨#[
    0xba, 0x78, 0x16, 0xbf, 0x8f, 0x01, 0xcf, 0xea, 0x41, 0x41, 0x40, 0xde, 0x5d, 0xae, 0x22, 0x23,
    0xb0, 0x03, 0x61, 0xa3, 0x96, 0x17, 0x7a, 0x9c, 0xb4, 0x10, 0xff, 0x61, 0xf2, 0x00, 0x15, 0xad]⟩ := by
  decide +kernel

example : hash "abd".toUTF8 ≠ hash "abc".toUTF8 := by decide +kernel

end Sha256
