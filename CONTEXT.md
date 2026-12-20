# lean-cyberkrill

A Lean 4 port of cyberkrill: reusable Bitcoin, Lightning and Fedimint libraries plus the command-line tool. This glossary fixes the words used for how the port is checked.

## Language

**Reference**:
The Rust cyberkrill tool at its pinned commit, which the port is **Equivalent** to.
_Avoid_: Upstream, original, oracle

**Equivalent**:
A person or script that works with the **Reference** works with the port: the same commands, flags and defaults, the same JSON field names and values for valid input, and the same success or failure. Wording, layout, key order, behaviour on malformed input and the **Reference**'s bugs are not part of it.
_Avoid_: Parity, identical, byte-for-byte

**End-to-end test**:
A test that runs the built `cyberkrill` binary against a **Real service**. It never uses a **Stub**.
_Avoid_: Replay test, golden test, integration test

**Real service**:
The actual software a command talks to in use, such as a Bitcoin Core node, running for the test.
_Avoid_: Backend, fake, simulator

**Live suite**:
The **End-to-end tests** whose **Real service** is on the public internet. It runs on demand and on a schedule, checks sanity rather than exact output, and never blocks a change.
_Avoid_: Online tests, smoke tests

**VM suite**:
The static binary's checks inside virtual machines of distributions that have no Nix, booted from their official cloud images. Its HTTPS checks are **End-to-end tests** against a public **Real service**. It runs on demand, outside `nix flake check`, because it needs KVM and internet access.
_Avoid_: Distro tests, VM tests

**Local suite**:
The **End-to-end tests** whose **Real service** runs on the test machine with no internet, such as a regtest Bitcoin Core node. It runs on every change.
_Avoid_: Offline tests, sandbox tests

**Stub**:
A stand-in server that plays back recorded or synthetic responses. The project does not use stubs.
_Avoid_: Mock, replay server, responder

**Proof**:
A Lean theorem about library or app code, checked by the compiler with no `sorry`.
_Avoid_: Evidence, verification record

**Useful proof**:
A **Proof** that rules out a wrong answer a command could give. It is about the code the command really runs, covers every input the command accepts and says what happens to refused input, allows exactly one answer, and is tied to a **Published vector** or a separate specification.
_Avoid_: Verified, formally checked

**Published vector**:
A test input with its expected result, valid or invalid, issued by the authors of a specification. Data produced by the **Reference** or by a script is not a published vector.
_Avoid_: Fixture, golden, capture

**Evidence record**:
A committed log showing that a check was once run, such as a mutation record or a red/green run log. The project does not keep evidence records.
_Avoid_: Golden record, mutation record, refresh record

## Flagged ambiguities

- "Test" used to cover stub replays, evidence checks and mutation campaigns. A behaviour is now checked by an **End-to-end test** or by a **Proof**; nothing in between.
