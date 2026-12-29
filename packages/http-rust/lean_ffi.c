/*
Copyright (c) 2026 lean-cyberkrill developers. Released under the MIT License or the
Apache License 2.0, at your option; see LICENSE-MIT and LICENSE-APACHE.
*/
/* Marshalling only. The Lean object macros of <lean/lean.h> are static inline C, so this file turns
   Lean strings and byte arrays into (pointer, length) pairs, calls the Rust functions of
   rust/src/lib.rs, and turns their results back into Lean objects. Networking, TLS, CA files,
   limits and file creation are all in Rust. */
#include <lean/lean.h>
#include <errno.h>
#include <stdint.h>
#include <string.h>

struct lck_bytes {
    const uint8_t *ptr;
    size_t len;
};

struct lck_http_request {
    struct lck_bytes url, headers, body, user, password, ca_fallback;
    size_t limit;
    uint32_t connect_ms, total_ms;
    uint8_t post, auth, has_fallback;
};

struct lck_http_response {
    uint8_t *head;
    size_t head_len;
    uint8_t *body;
    size_t body_len;
    uint32_t status, code;
};

extern struct lck_bytes lck_rs_http_version(void);
extern void lck_rs_http_perform(const struct lck_http_request *request,
                                struct lck_http_response *out);
extern void lck_rs_http_response_free(struct lck_http_response *response);
extern int lck_rs_ordinary_file_write(struct lck_bytes path, struct lck_bytes content,
                                      struct lck_bytes inputs, bool secret);
extern int lck_rs_cache_file_write(struct lck_bytes path, struct lck_bytes content);
extern int lck_rs_private_file_write(struct lck_bytes path, struct lck_bytes content);

/* The bytes of a Lean string, without its terminating NUL. */
static struct lck_bytes string_bytes(b_lean_obj_arg s) {
    return (struct lck_bytes){ (const uint8_t *)lean_string_cstr(s), lean_string_size(s) - 1 };
}

static struct lck_bytes array_bytes(b_lean_obj_arg a) {
    return (struct lck_bytes){ lean_sarray_cptr(a), lean_sarray_size(a) };
}

static lean_object *byte_array(const uint8_t *data, size_t size) {
    lean_object *result = lean_alloc_sarray(1, size, size);
    if (size) memcpy(lean_sarray_cptr(result), data, size);
    return result;
}

LEAN_EXPORT lean_obj_res lck_http_version(void) {
    struct lck_bytes text = lck_rs_http_version();
    return lean_io_result_mk_ok(lean_mk_string_from_bytes((const char *)text.ptr, text.len));
}

/* RawResponse: two objects, then code/status uint32_t at scalar offsets 0/4. */
LEAN_EXPORT lean_obj_res lck_http_request(uint8_t post, b_lean_obj_arg url,
        b_lean_obj_arg headers, b_lean_obj_arg body, uint8_t auth,
        b_lean_obj_arg user, b_lean_obj_arg password, size_t limit,
        uint32_t connect_ms, uint32_t total_ms, uint8_t has_fallback,
        b_lean_obj_arg fallback) {
    struct lck_http_request request = {
        .url = string_bytes(url), .headers = string_bytes(headers), .body = array_bytes(body),
        .user = string_bytes(user), .password = string_bytes(password),
        .ca_fallback = string_bytes(fallback), .limit = limit, .connect_ms = connect_ms,
        .total_ms = total_ms, .post = post, .auth = auth, .has_fallback = has_fallback,
    };
    struct lck_http_response response;
    lck_rs_http_perform(&request, &response);
    lean_object *result = lean_alloc_ctor(0, 2, 8);
    lean_ctor_set(result, 0, byte_array(response.head, response.head_len));
    lean_ctor_set(result, 1, byte_array(response.body, response.body_len));
    lean_ctor_set_uint32(result, 2 * sizeof(void *), response.code);
    lean_ctor_set_uint32(result, 2 * sizeof(void *) + 4, response.status);
    lck_rs_http_response_free(&response);
    return lean_io_result_mk_ok(result);
}

LEAN_EXPORT lean_obj_res lck_write_cache_file(b_lean_obj_arg path, b_lean_obj_arg content) {
    int error = lck_rs_cache_file_write(string_bytes(path), array_bytes(content));
    if (error != 0) return lean_io_result_mk_error(lean_decode_io_error(error, path));
    return lean_io_result_mk_ok(lean_box(0));
}

LEAN_EXPORT lean_obj_res lck_write_private_file(b_lean_obj_arg path, b_lean_obj_arg content) {
    int error = lck_rs_private_file_write(string_bytes(path), string_bytes(content));
    if (error != 0) return lean_io_result_mk_error(lean_decode_io_error(error, path));
    return lean_io_result_mk_ok(lean_box(0));
}

/* An output file that is one of the inputs is the only error reported as "already exists". */
LEAN_EXPORT lean_obj_res lck_write_ordinary_file(b_lean_obj_arg path, b_lean_obj_arg content,
        b_lean_obj_arg inputs, uint8_t secret) {
    int error = lck_rs_ordinary_file_write(string_bytes(path), string_bytes(content),
                                           string_bytes(inputs), secret != 0);
    if (error == -1) return lean_io_result_mk_error(lean_decode_io_error(EEXIST, path));
    if (error != 0) return lean_io_result_mk_error(lean_mk_io_user_error(lean_mk_string("Cannot write output")));
    return lean_io_result_mk_ok(lean_box(0));
}
