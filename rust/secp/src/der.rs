// Copyright (c) 2026 lean-cyberkrill developers. Released under the MIT License or the
// Apache License 2.0, at your option; see LICENSE-MIT and LICENSE-APACHE.

//! Strict DER for an ECDSA signature, the rule of libsecp256k1's
//! `secp256k1_ecdsa_signature_parse_der` (v0.8.0, `src/ecdsa_impl.h`): a SEQUENCE of exactly two
//! INTEGERs, each length in its shortest form, each integer without excess padding, nothing after.
//! An integer that is well encoded but out of range (negative, longer than 32 bytes, or at least
//! the group order) is still accepted, as libsecp256k1 accepts it (it reads such an integer as
//! zero, which no verification then accepts). k256's own `Signature::from_der` refuses those, so
//! it is not used here. Only the encoding is checked.

/// Reads a DER length at `input[*pos..]`, advancing `pos`. `None` for a malformed length or one
/// that runs past the end of `input`.
fn read_len(input: &[u8], pos: &mut usize) -> Option<usize> {
    let first = *input.get(*pos)?;
    *pos += 1;
    if first == 0xFF {
        // X.690 8.1.3.5 c: the value 0xFF shall not be used.
        return None;
    }
    if first & 0x80 == 0 {
        // Short form.
        return Some(usize::from(first));
    }
    if first == 0x80 {
        // Indefinite length is not DER.
        return None;
    }
    // Long form: `count` (1 to 126) length bytes follow.
    let count = usize::from(first & 0x7F);
    let rest = &input[*pos..];
    if count > rest.len() || rest[0] == 0 || count > size_of::<usize>() {
        // Past the end, a leading zero byte (not the shortest form), or too large for any input.
        return None;
    }
    let len = rest[..count].iter().fold(0usize, |len, &b| (len << 8) | usize::from(b));
    *pos += count;
    if len > input.len() - *pos || len < 128 {
        // Past the end, or short enough for the short form.
        return None;
    }
    Some(len)
}

/// Reads one INTEGER at `input[*pos..]`, advancing `pos` past it. False for anything but a
/// primitive INTEGER of at least one byte, inside `input`, without excess 0x00 or 0xFF padding.
fn integer(input: &[u8], pos: &mut usize) -> bool {
    if input.get(*pos) != Some(&0x02) {
        return false;
    }
    *pos += 1;
    let Some(len) = read_len(input, pos) else { return false };
    if len == 0 || len > input.len() - *pos {
        return false;
    }
    let value = &input[*pos..*pos + len];
    if len > 1 && ((value[0] == 0x00 && value[1] & 0x80 == 0) || (value[0] == 0xFF && value[1] & 0x80 != 0)) {
        // Excess padding.
        return false;
    }
    *pos += len;
    true
}

/// Whether `input` is a strict DER ECDSA signature by libsecp256k1's rule.
pub fn parse(input: &[u8]) -> bool {
    if input.first() != Some(&0x30) {
        return false;
    }
    let mut pos = 1;
    match read_len(input, &mut pos) {
        Some(len) if len == input.len() - pos => {}
        // A malformed length, or one that disagrees with the input's end.
        _ => return false,
    }
    integer(input, &mut pos) && integer(input, &mut pos) && pos == input.len()
}

