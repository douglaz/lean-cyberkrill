# Invite vectors

`primary.json` holds the three invites published in the reference implementation's
own tests: https://github.com/douglaz/cyberkrill at commit
`27cad1faba86260b06665a89f0af5134d23525c2`, `fedimint-lite/src/lib.rs` lines 648-795.
Licence: MIT OR Apache-2.0, taken under MIT.
Changes: the published struct fields are written as JSON, and the two-guardian and
three-guardian structs are paired with the strings that revision encodes for them.
The example API secret is the upstream literal `super_secret_api_key`. The text of that invite is in the
Reference's encoding of a secret, which Fedimint and this library refuse; the tests check the refusal.

Every other case is written out in `FedimintInviteTests/Runtime.lean`.
