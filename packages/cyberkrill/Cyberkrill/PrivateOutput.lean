/-
Copyright (c) 2026 lean-cyberkrill developers. Released under the MIT License or the
Apache License 2.0, at your option; see LICENSE-MIT and LICENSE-APACHE.
-/
-- The writer is in http-rust's native library (rust/http/src/private_file.rs); the import puts that
-- library on the link line of every executable that uses it.
import HttpRust

namespace Cyberkrill

/-- Atomically create an owner-only (0600) new file, write all UTF-8 bytes, sync them and
check close. An existing destination leaf and a symbolic link are never opened. -/
@[extern "lck_write_private_file"]
opaque writePrivateFile (path content : @& String) : IO Unit

end Cyberkrill
