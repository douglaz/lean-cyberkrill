/*
Copyright (c) 2026 lean-cyberkrill developers. Released under the MIT License or the
Apache License 2.0, at your option; see LICENSE-MIT and LICENSE-APACHE.
*/
/* Marshalling for the Rust signing function. */
#include <lean/lean.h>
#include <stddef.h>
#include <stdint.h>
#include <string.h>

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

LEAN_EXPORT lean_obj_res lck_secp_sign(b_lean_obj_arg hash, b_lean_obj_arg secret_key) {
    uint8_t out[65];
    return option_bytes(lck_rs_secp_sign(PTR(hash), LEN(hash), PTR(secret_key), LEN(secret_key),
                                         out),
                        out, sizeof(out));
}
