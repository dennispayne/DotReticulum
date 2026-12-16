# Remaining DotReticulum work

This is the single active checklist. The [development history](.github/development-history.md)
records past work and verification evidence; the generated [Compatibility claims](docs/Claims.md)
snapshot reports published per-test outcomes.

DotReticulum covers the RNS stack and its bundled utilities. Acceptance is
limited to software that can be exercised on the existing Windows x64, Linux
x64 and macOS ARM64 Actions runners. Physical-device testing and other
platforms are outside the current acceptance scope and remain unverified;
software tests do not establish hardware interoperability.

## Test suite and claims reporting

- [x] Document a human-oriented map of Unit, Integration (including mixed-peer
  interoperability), and shared comparative Compatibility tests: purposes,
  prerequisites, local commands, CI flow, results, skips and evidence limits.
- [x] Review C# test organization within the existing project-per-library
  structure. Replace phase-based names with behavior-based names where useful,
  group large suites by feature, and audit Unit/Integration/Live classification
  and explicit prerequisite skips. Preserve cases, reference-vector provenance,
  CI filters and coverage; update current selectors and documentation when names
  change, without rewriting historical records.
- [x] Inventory the Pester cases and their current runners, tags and inputs.
  Organize process and tooling tests by behavior, replace `Parity*.Tests.ps1`
  filenames and phase-named descriptions, and update all active callers and
  documentation without changing test coverage, opt-ins or historical evidence.
- [x] Simplify test discovery and entry points around those behavior groups.
  Preserve reference/native prerequisites, process isolation, CI selection,
  independent coverage exports and existing failure/skip semantics; verify
  case inventories and representative local and CI execution before and after.
- [x] Generate `docs/Claims.md` from the existing claims catalog, discovered test
  IDs and actual Compatibility results. Show each claim with its individual
  tests and Upstream/Linux/macOS/Windows outcomes, including uncovered claims
  and unavailable, skipped or failed results; never infer a whole-claim pass.
  Preserve the existing per-test Compatibility summary and commit-pinned links.
- [x] Publish the claims snapshot after trusted main-branch Test runs, with
  tested commit, reference pin, run and attempt provenance. Prevent stale runs,
  concurrent updates and untrusted artifacts from overwriting newer evidence;
  make incomplete or failed runs explicit and avoid a documentation-triggered
  CI loop. Test publication, reruns, failure handling and race conditions.

## Reference and compatibility

- [ ] Move to the next verified upstream release: have a human retrieve it manually over `rns://` with the .NET `rngit` (using one persistent client identity, respecting the hosted node's notice, [#59](https://github.com/dennispayne/DotReticulum/issues/59)), verify its Git objects, review its changes, update the reference pin, pinned tree and version, provision CI from the GitHub mirror at that verified pin, and revalidate affected contracts.
- [ ] Expand shared executable compatibility cases for advertised capabilities, including bidirectional heterogeneous routing, application requests, and Channel/Buffer public reader/writer APIs, loss/reordering, live sequence wrap-under-loss and sustained behavior beyond message encoding. Add bounded live scenarios for the upstream Broadcast, Filetransfer and Speedtest examples where their actual application behavior is applicable. Require observable peer receipt or persisted bytes and retain exact per-test outcomes rather than inferring claim-level passes.
- [ ] Expand shared Git compatibility beyond seeded retrieval: exercise the applicable clone/fetch/push and hosting behaviors with the pinned Python peer, and keep fresh/empty repository, object-format, buffering, response-cap and multi-step draft atomicity limits explicit. The current T001 case, a seeded incremental fetch from a pinned upstream `rngit` server the harness runs on loopback, does not establish public-network retrieval, a fresh clone, the broad Git hosting claim or arbitrary-repository streaming.
- [ ] Catalog and test the remaining observable README "Notable Features" of the pinned upstream: initiator anonymity with no source addresses on packets (`README.md` lines 44–45), forward secrecy for single packets and links (line 48), the encrypted token format (lines 49–53), and efficient link establishment at 3 packets/297 bytes with 0.44 bits/s keep-alive cost (lines 68–70). Assert observed wire traffic against a live pinned peer; keep any untestable part of a quote explicit.
- [ ] Complete remaining applicable utility acceptance: exact `rnstatus` output and exit distinctions; `rncp` publication races against unrelated Unix writers and unmodified Windows receive behavior without the documented reference shim; unmodified Windows `rngit` client file-retention behavior without its adapter; `rnx` arbitrary/binary inputs, concurrency and timeout/cancellation boundaries; the pinned `rnsh` EOF/exit boundary; and `rnodeconf` EEPROM signer verification where an independently verifiable trust source exists. Resolve or explicitly retain each limitation without turning a reference-side negative result into a passing compatibility claim.
- [ ] Verify `rncp`'s documented lexical destination jail against symlinked paths and keep its boundary explicit; do not describe it as a symlink sandbox.
- [ ] Verify or explicitly disposition utility metadata-validator/interpolation limits and Unix `~user` path expansion; do not imply arbitrary Python validators or unsupported path resolution.
- [ ] Verify `rnpath`'s path-wait request cadence against the pinned CLI behavior; retain any deliberate repeat-request difference explicitly rather than treating identical final tables as exact CLI parity.
- [ ] Complete source-supported `rngit` rendering behavior for optional Pygments highlighting and `wcwidth`-enhanced layout, or explicitly disposition those missing equivalents; verify platform/backend behavior rather than treating fallback output as proof.
- [ ] Exercise the supported `rngit` media backends and external Git-source flows across applicable platforms, including fallback and failure behavior; a successful Windows FFmpeg case does not establish every backend or external SSH/HTTP tool.
- [ ] Keep direct `git-remote-rns` SHA-256 object-format and negotiation behavior, empty-repository handling, lazy connection and exit-code differences explicit against the pinned helper; implement only behavior supported by the reference contract.
- [ ] Review the supported MessagePack application-value domain against the pinned source: extensions, tuple/null/non-finite map keys, older-spec decoding and float32 writing are not currently provided. Add only source-supported behavior, with independent vectors and failure-boundary tests, or document the intentional bounded difference.
- [ ] Exercise the remaining managed and native feature flows and testable interface interoperability on all three CI platforms.
- [ ] Establish publisher authentication separately from Git object integrity: independently bind the maintainer release identity to a trusted source, then verify relevant signed artifacts/commits/tags and negative cases. A fetched bundle, checksum, embedded key or structurally valid signature is not publisher authentication.
- [ ] Complete process acceptance for the `rnsd` service, shutdown and signal behaviors that apply to each supported platform; do not generalize one OS or service-manager result to another.

## Runtime and protocol contracts

- [ ] Verify runtime configuration by effective behavior, not parse success alone: cover supported aliases, precedence, defaults, invalid values and conflicting settings, and keep the documented ConfigObj syntax and default-policy differences explicit.
- [ ] Decide and test the remaining lifecycle differences: global policy hot reload and restoration of the previous bearer after a failed replacement. Implement only behavior required by the pinned contract; otherwise document the intentional native behavior.
- [ ] Complete statistics and diagnostic acceptance for exact utility output and exits, profiler semantics and Local queued-write accounting; preserve the distinction between framed-byte counters and decoded packet totals.
- [ ] Complete live and published-native packet PHY attribution for actual bearer readings; managed vectors and software-cache tests do not establish native/live radio attribution.
- [ ] Extend negotiated link-MTU acceptance across supported values and bearers up to the native ceiling; current TCP cases at 1,024 and 16,384 bytes do not establish all MTUs or interfaces.
- [ ] Test transfer and request limits at their configured size, concurrency, storage, timeout and cancellation boundaries. Keep bounded native limits distinct from upstream behavior, and do not claim arbitrary-repository streaming or restart/resume support without source-backed evidence.
- [ ] Exercise the narrow forced final resource-proof recovery path and its loss/conclusion boundaries; do not describe it as a general replay cache.

## Network reliability

- [ ] Broaden mesh acceptance beyond the existing bounded managed fresh-announcement alternate-route and watchdog recovery cases: test route behavior without a newly emitted announcement where the pinned contract permits it, link-state transitions under impaired/long-running paths, sustained Channel/resource operation, scheduling under constrained load, impaired published-native/per-bearer paths, and simultaneous router-queue pressure with bearer loss. Do not claim active-link migration from fresh-session recovery.
- [ ] Expose bounded, interface-specific protocol and IFAC violation reasons at debug level, as upstream does.
- [ ] Investigate cold initial-window resource-loss recovery against the pinned reference and .NET candidate. The recorded 120 ms/frame all-upstream control cancels before its first repair; preserve this as negative reference evidence unless the source behavior changes and a successful case is measured.
- [ ] Diagnose the intermittent macOS reverse-send timeout that did not recur in the five-repeat run.

## Interfaces

- [ ] Complete remaining UDP/TCP/serial configuration and testable bearer contracts: verify actual Python TCP/KISS option flows and OS socket behavior, Python exchange through Pipe and Weave, the full Local abstract-socket owner/client restart/statistics matrix, Windows/macOS Auto multicast/device transitions with native per-target flows, and remaining discovery publication/reload behavior across applicable bearers. Keep hardware, RF and physical-bearer acceptance explicitly separate.
- [ ] Match and test upstream's configured IFAC ingress-size allowance for protected and unprotected frames, with bounded bearer handling.
- [ ] Complete RNode/Multi software, including desktop BLE advertisement selection and Linux/macOS providers.
- [ ] Complete I2P software and acceptance for separate routers, public-tunnel and persisted transport recovery, and broader native execution. Pinned upstream also fails the recorded public-tunnel restart and reused-state transport cases.
