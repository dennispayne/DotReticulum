# Remaining DotReticulum work

This is the active checklist. Completed work and verification evidence are in
the [development history](.github/development-history.md); published per-test
results are in [Compatibility claims](docs/Claims.md).

Acceptance covers software that can be exercised on Windows x64, Linux x64,
and macOS ARM64. Physical hardware and other platforms remain outside scope.
Loopback and software tests do not establish public-network or hardware behavior.

## Current priorities

- [ ] Close the remaining pinned configuration gaps in [#62](https://github.com/dennispayne/DotReticulum/issues/62) and verify effective runtime behavior for supported aliases, precedence, defaults, invalid values, and conflicts. Keep ConfigObj and default-policy differences explicit.
- [ ] Verify and adopt the next upstream pin. A human retrieves it over `rns://` with native `rngit`, using a persistent identity and respecting [#59](https://github.com/dennispayne/DotReticulum/issues/59). Verify the Git objects, review the delta, update the pin/tree/version, and provision CI from the verified mirror commit. Establish publisher authentication separately by independently binding the release identity and testing signed artifacts, commits, or tags and their rejection cases.
- [ ] Prioritize interoperability with stamp-enforcing peers for a 1.6.x pin: prove stamped announces, path requests, and link requests in both directions. Audit affected storage and migration, path retention, filtering, discovery, and utility contracts against the verified pin; keep 1.5.7 regression evidence. Rerun known upstream-side limitations before treating them as native implementation gaps.

## Interoperability and reliability

- [ ] Add shared executable cases for bidirectional heterogeneous routing, application requests, Channel/Buffer APIs under loss and sequence wrap, and bounded Broadcast, Filetransfer, and Speedtest examples. Test observable delivery or persisted bytes; report individual outcomes, not blanket claim passes.
- [ ] Exercise sustained and impaired native mesh, link, and resource flows: alternate paths without fresh announcements where supported, constrained queues and bearer loss, MTU across supported values and bearers, and transfer/request limits (size, concurrency, storage, timeout, cancellation). Cover final resource-proof recovery and retest cold initial-window loss and the intermittent macOS reverse-send timeout. Do not infer active-link migration, arbitrary streaming, or restart/resume support.
- [ ] Verify observable wire claims for initiator source addressing, forward secrecy, encrypted tokens, and link handshake/keep-alive costs against the pinned peer. State any part of a claim that cannot be established by the test.
- [ ] Finish `rnsd` service, shutdown, and signal acceptance across supported platforms. Resolve or document global policy reload and failed-bearer replacement recovery behavior.
- [ ] Complete diagnostic acceptance: exact utility exits and output, profiler behavior, Local queued-write and framed-versus-decoded accounting, and bounded interface-specific protocol/IFAC debug reasons.

## Git and utility acceptance

- [ ] Extend Git tests beyond T001's seeded loopback fetch to applicable clone/fetch/push and hosting flows. Verify empty repositories, SHA-256 negotiation, lazy connections, exit codes, buffering/response limits, and draft atomicity. Retest unmodified Windows upstream client retention separately from adapter evidence.
- [ ] Finish the bounded utility checks: `rncp` Unix publication races, Windows behavior without the reference shim, and the lexical destination boundary at symlinks; `rnx` binary inputs, concurrency and cancellation/timeouts; `rnsh` EOF/exit; `rnpath` request cadence; and `rnodeconf` EEPROM signer verification where an independent trust source exists.
- [ ] Verify or document optional utility differences: metadata validators and interpolation, Unix `~user` expansion, `rngit` rendering and media/external Git backends (including fallbacks), and the supported MessagePack domain (extensions, unusual map keys, older-spec decoding, and float32 writing).

## Interfaces and platform evidence

- [ ] Finish software bearer acceptance across applicable platforms: TCP/KISS options and socket behavior, Python Pipe/Weave exchange, Local abstract-socket restart/stats, Auto multicast/device transitions, and discovery publication/reload. Verify configured IFAC ingress sizes for protected and unprotected frames.
- [ ] Verify published-native PHY attribution where bearer readings can be exercised in scope; leave hardware readings explicitly unverified rather than treating cache tests as proof.
- [ ] Complete RNode/Multi software acceptance, including desktop BLE advertisement selection and Linux/macOS providers. Keep physical-device acceptance separate.
- [ ] Retest I2P separate-router, public-tunnel and persisted recovery on the verified pin, then address remaining native gaps. Preserve upstream failures as negative controls; healthy or simulated sessions do not establish recovery.
