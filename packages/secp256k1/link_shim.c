/*
Copyright (c) 2026 lean-cyberkrill developers. Released under the MIT License or the
Apache License 2.0, at your option; see LICENSE-MIT and LICENSE-APACHE.
*/
/* Marshalling only. The Lean object macros of <lean/lean.h> are static inline C, so this file turns
   Lean byte arrays into (pointer, length) pairs, calls the Rust functions of rust/secp/src/lib.rs,
   and turns their results back into Lean objects. Every length check and all curve arithmetic
   are in Rust. */
#include <lean/lean.h>
#include <stddef.h>
#include <stdint.h>
#include <string.h>

extern uint8_t lck_rs_secp_context_round_trip(void);
extern uint8_t lck_rs_secp_pubkey_parse(const uint8_t *key, size_t key_len);
extern uint8_t lck_rs_secp_xonly_pubkey_parse(const uint8_t *key, size_t key_len);
extern uint8_t lck_rs_secp_der_signature_parse(const uint8_t *sig, size_t sig_len);
extern uint8_t lck_rs_secp_compress_pubkey(const uint8_t *key, size_t key_len, uint8_t *out);
extern uint8_t lck_rs_secp_verify(const uint8_t *hash, size_t hash_len, const uint8_t *sig,
                                  size_t sig_len, const uint8_t *key, size_t key_len);
extern uint8_t lck_rs_secp_recover(const uint8_t *hash, size_t hash_len, const uint8_t *sig,
                                   size_t sig_len, uint8_t recid, uint8_t *out);
extern uint8_t lck_rs_secp_sign(const uint8_t *hash, size_t hash_len, const uint8_t *secret,
                                size_t secret_len, uint8_t *out);

#define PTR(a) ((const uint8_t *)lean_sarray_cptr(a))
#define LEN(a) lean_sarray_size(a)

/* Option ByteArray: none is scalar 0; some is tag 1 with one object field. */
static lean_obj_res option_bytes(uint8_t ok, const uint8_t *bytes, size_t len) {
    if (!ok) return lean_box(0);
    lean_object *array = lean_alloc_sarray(1, len, len);
    memcpy(lean_sarray_cptr(array), bytes, len);
    lean_object *result = lean_alloc_ctor(1, 1, 0);
    lean_ctor_set(result, 0, array);
    return result;
}

LEAN_EXPORT uint8_t lck_secp_pubkey_parse(b_lean_obj_arg key) {
    return lck_rs_secp_pubkey_parse(PTR(key), LEN(key));
}

LEAN_EXPORT uint8_t lck_secp_xonly_pubkey_parse(b_lean_obj_arg key) {
    return lck_rs_secp_xonly_pubkey_parse(PTR(key), LEN(key));
}

LEAN_EXPORT uint8_t lck_secp_der_signature_parse(b_lean_obj_arg sig) {
    return lck_rs_secp_der_signature_parse(PTR(sig), LEN(sig));
}

LEAN_EXPORT lean_obj_res lck_secp_compress_pubkey(b_lean_obj_arg key) {
    uint8_t out[33];
    return option_bytes(lck_rs_secp_compress_pubkey(PTR(key), LEN(key), out), out, sizeof(out));
}

LEAN_EXPORT uint8_t lck_secp_verify(b_lean_obj_arg hash, b_lean_obj_arg signature,
                                    b_lean_obj_arg key) {
    return lck_rs_secp_verify(PTR(hash), LEN(hash), PTR(signature), LEN(signature), PTR(key),
                              LEN(key));
}

LEAN_EXPORT lean_obj_res lck_secp_recover(b_lean_obj_arg hash, b_lean_obj_arg signature,
                                          uint8_t recid) {
    uint8_t out[33];
    return option_bytes(lck_rs_secp_recover(PTR(hash), LEN(hash), PTR(signature), LEN(signature),
                                            recid, out),
                        out, sizeof(out));
}

LEAN_EXPORT lean_obj_res lck_secp_sign(b_lean_obj_arg hash, b_lean_obj_arg secret_key) {
    uint8_t out[65];
    return option_bytes(lck_rs_secp_sign(PTR(hash), LEN(hash), PTR(secret_key), LEN(secret_key),
                                         out),
                        out, sizeof(out));
}

LEAN_EXPORT lean_obj_res lck_secp_context_round_trip(void) {
    return lean_io_result_mk_ok(lean_box(lck_rs_secp_context_round_trip()));
}
