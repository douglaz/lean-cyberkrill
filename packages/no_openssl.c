/*
Copyright (c) 2026 lean-cyberkrill developers. Released under the MIT License or the
Apache License 2.0, at your option; see LICENSE-MIT and LICENSE-APACHE.
*/
/* Lean's runtime asks at every start which OpenSSL it is linked with. Nothing here uses OpenSSL,
   and a call to its own function would link all of it. 0 is Lean's answer where it has none. */
unsigned long OpenSSL_version_num(void);

unsigned long OpenSSL_version_num(void) { return 0; }
