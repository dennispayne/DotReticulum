# Remaining DotReticulum work

This is the single active checklist. The [compatibility ledger](docs/compatibility-contracts.md)
details the remaining contracts, and the [development history](.github/development-history.md)
records their evidence.

DotReticulum covers the RNS stack and its bundled utilities. LXMF, LXST,
NomadNet, Sideband and telemetry belong to [DotReticulum.Ecosystem](https://github.com/dennispayne/DotReticulum.Ecosystem).
Acceptance is limited to software that can be exercised on the existing Windows
x64, Linux x64 and macOS ARM64 Actions runners. Physical-device testing and
other platforms are out of scope and remain unverified; software tests do not
establish hardware interoperability.

## Test suite and claims reporting

- [ ] Document a human-oriented map of Unit, Integration (including mixed-peer
  interoperability), and shared comparative Compatibility tests: purposes,
  prerequisites, local commands, CI flow, results, skips and evidence limits.
- [ ] Review C# test organization within the existing project-per-library
  structure. Replace phase-based names with behavior-based names where useful,
  group large suites by feature, and audit Unit/Integration/Live classification
  and explicit prerequisite skips. Preserve cases, reference-vector provenance,
  CI filters and coverage; update current selectors and documentation when names
  change, without rewriting historical records.
- [ ] Inventory the Pester cases and their current runners, tags and inputs.
  Organize process and tooling tests by behavior, replace `Parity*.Tests.ps1`
  filenames and phase-named descriptions, and update all active callers and
  documentation without changing test coverage, opt-ins or historical evidence.
- [ ] Simplify test discovery and entry points around those behavior groups.
  Preserve reference/native prerequisites, process isolation, CI selection,
  independent coverage exports and existing failure/skip semantics; verify
  case inventories and representative local and CI execution before and after.
- [ ] Generate `docs/Claims.md` from the existing claims catalog, discovered test
  IDs and actual Compatibility results. Show each claim with its individual
  tests and Upstream/Linux/macOS/Windows outcomes, including uncovered claims
  and unavailable, skipped or failed results; never infer a whole-claim pass.
  Preserve the existing per-test Compatibility summary and commit-pinned links.
- [ ] Publish the claims snapshot after trusted main-branch Test runs, with
  tested commit, reference pin, run and attempt provenance. Prevent stale runs,
  concurrent updates and untrusted artifacts from overwriting newer evidence;
  make incomplete or failed runs explicit and avoid a documentation-triggered
  CI loop. Test publication, reruns, failure handling and race conditions.

## Reference and compatibility

- [ ] Move to the next verified upstream release: fetch and review its changes, update the reference pin and version, and revalidate affected contracts.
- [ ] Expand shared executable compatibility cases for advertised capabilities, including heterogeneous routing, application requests and Channel/Buffer.
- [ ] Exercise the remaining managed and native feature flows and testable interface interoperability on all three CI platforms.

## Network reliability

- [ ] Broaden mesh acceptance for alternate routes, sustained Channel/resource operation, and impaired native and per-bearer paths.
- [ ] Expose bounded, interface-specific protocol and IFAC violation reasons at debug level, as upstream does.
- [ ] Investigate cold initial-window resource-loss recovery; pinned upstream also cancels in the recorded impaired case.
- [ ] Diagnose the intermittent macOS reverse-send timeout that did not recur in the five-repeat run.

## Interfaces

- [ ] Complete remaining UDP/TCP/serial configuration and other testable software contracts in the compatibility ledger.
- [ ] Match and test upstream's configured IFAC ingress-size allowance for protected and unprotected frames, with bounded bearer handling.
- [ ] Complete RNode/Multi software, including desktop BLE advertisement selection and Linux/macOS providers.
- [ ] Complete I2P software and acceptance for separate routers, public-tunnel and persisted transport recovery, and broader native execution. Pinned upstream also fails the recorded public-tunnel restart and reused-state transport cases.
