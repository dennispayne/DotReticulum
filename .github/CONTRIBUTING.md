# Contributing

DotReticulum is an experimental, native .NET implementation of the Reticulum Network Stack. It is written predominantly by LLM coding agents under human direction, and it is not an official Reticulum implementation. Its goal is feature, behavioral and wire parity with a pinned revision of the upstream Python reference, and the project only claims what its recorded evidence shows.

Contributions are welcome. Before you start:

- Discuss substantial protocol or architecture changes in an issue first.
- Keep pull requests focused, and complete the [pull request checklist](PULL_REQUEST_TEMPLATE.md).
- Follow the [Code of Conduct](CODE_OF_CONDUCT.md). Report vulnerabilities as described in the [security policy](SECURITY.md).

Remaining work is tracked in [TODO.md](../TODO.md). Development chronology, commands and verification evidence are recorded in the [development history](development-history.md).

## Ground rules

These rules apply to every change.

- **The pinned upstream is authoritative.** The Reticulum reference is pinned to the maintainer-signed RNS 1.6.2 release, commit `88bbf939a8e2a3b61f2504d011cfd685c9de290c`. CI uses the comparison mirror to provision the already-chosen pin, not to determine which release to trust.
- **Leave the hosted node alone in automation.** Unattended automation, including CI and agents, must not contact the hosted repository node or public Reticulum gateways. Hosted access is rare, manual and human-initiated, uses one persistent client identity, and follows the operator's requests ([#59](https://github.com/dennispayne/DotReticulum/issues/59)).
- **Never invent wire formats, primitives or fragmentation schemes.** Read the upstream source, and when you are unsure, execute it to produce evidence. Match it byte for byte.
- **Generate reference vectors by executing upstream.** Protocol changes need vectors produced by running the upstream Python implementation, never written by hand or taken from our own output. Record the exact upstream revision and generation method in the test.
- **Be honest about evidence.** Unit vectors and .NET-only round trips are not interoperability with a Python node. Keep README, `TODO.md` and interoperability claims exactly as strong as the evidence, and disclose any reference-side shim or non-default peer setting.
- **Test every behavior change**, including malformed input, boundary lengths and failure paths. An unsupported test mode must skip explicitly with a reason, or fail. It must never return early and appear to pass.
- **Keep secrets out.** Do not commit real private keys, captured private traffic or credentials.
- **Preserve the license.** Keep the Reticulum License and its copyright notices intact. When a change affects upstream wire compatibility or has license implications, explain this in the pull request.

## Code style

Use C# 13 with nullable reference types, file-scoped namespaces and the repository `.editorconfig`. Nullable diagnostics are errors, and the build must stay warning-free. The solution file is `DotReticulum.slnx`.

### Language ownership

Each language has one job:

- **C#** implements and verifies the stack. Production code, test assertions, topology control and project-owned fixtures belong here.
- **PowerShell 7** builds and operates the development workflow, including process orchestration and general development and reporting tools.
- **Python** only bridges to the upstream reference.

Keep Python adapters small and readable. They are for actual RNS and LXMF API calls, callback observations, independent vector generation and necessary reference-side shims. Import-path and version checks stay at the Python boundary, so they validate what the peer actually loaded.

Do not reimplement reference behavior in our own languages, embed Python strings in PowerShell, or generate Python scripts merely to reduce the Python file count.

For example, `tests/Interop/live_rngit_node.py` only hosts the actual upstream server, while `RngitTests.cs` creates the Git fixture, controls the scenario and compares the results. Existing reference-vector verifiers may assert upstream acceptance directly. New scenarios should expose observations to xUnit instead of growing general test orchestration in Python.

### PowerShell scripts

Standalone scripts use approved `Verb-Noun.ps1` names and provide comment-based help, so you can read usage without running anything:

```powershell
Get-Help .\tests\Invoke-Tests.ps1 -Full
```

Renamed entry points replace the previous lowercase and underscore names, so update local commands accordingly. Tooling tests guard entry-point naming and help discovery.

## Setting up

You will need:

- The .NET 10 SDK pinned in `global.json`.
- PowerShell 7.
- Git.
- The platform's NativeAOT toolchain if you publish native binaries: MSVC C++ build tools on Windows, `clang` and zlib development files on Linux, or Xcode tools on macOS.

Test and analysis scripts never install dependencies for you. Install the pinned tools explicitly:

```powershell
Install-Module Pester -MinimumVersion 5.7.1 -Scope CurrentUser
Install-Module PSScriptAnalyzer -RequiredVersion 1.24.0 -Scope CurrentUser -Repository PSGallery
```

`tests\Install-Pester.ps1` is also available. It installs an exact Pester version (5.7.1 by default) with bounded retries.

### The pinned Python reference

The default test suite and coverage reporting need no Python. Live interoperability tests need a verified working checkout of the appropriate reference and an isolated Python virtual environment with LXMF pinned to 1.2.1.

Provision the reference from the GitHub comparison mirror at the exact pin; this is what CI does, and it never contacts the hosted repository node. The scripted path is:

```powershell
pwsh -NoProfile -File tests\Save-ReferenceSource.ps1 -Directory TestResults\reference-source
pwsh -NoProfile -File tests\Initialize-Reference.ps1 -Bundle TestResults\reference-source\reference.bundle -Directory TestResults\reference-python
```

`Save-ReferenceSource.ps1` fetches the pinned commit from the mirror, strictly verifies the pinned commit and tree, and records provenance. The mirror only provisions an already-chosen pin; it is never the origin of a new pin, and Git object integrity is not publisher authentication. `Initialize-Reference.ps1` validates the source against that provenance, checks the Git objects, and creates an `upstream` checkout and a `venv` virtual environment in a fresh directory. Both scripts require fresh destinations. Run `Get-Help` on either script for its options.

`tests\Receive-Reference.ps1` retrieves the pinned objects from the hosted `rns://` node with our own .NET `rngit` (see [rngit.md](../docs/rngit.md)). It is only for rare, human-initiated use, such as verifying a new release before moving the pin. Pass `-ClientIdentity` with a persistent identity file so every manual run presents the same recognizable client; without it the run generates a throwaway identity and warns. It must not be looped, retried or scheduled, and refuses to run under CI ([#59](https://github.com/dennispayne/DotReticulum/issues/59)).

Point the Compatibility harness at the 1.6.2 result:

- `DOTRETICULUM_UPSTREAM` selects the checkout.
- `DOTRETICULUM_PYTHON` selects the virtual environment's interpreter.

The harnesses verify the imported source, Git revision and reference version. LXMF harnesses also verify that package. Stored vectors and their reproduction scripts retain the revision that actually generated each fixture; reproducing them requires that historical checkout, not the current pin.

The existing unstamped mixed-peer Integration regressions still use RNS 1.5.7. Provision a separate bundle and environment by passing `-LegacyRegression` to both scripts above, with different directories. Point `DOTRETICULUM_UPSTREAM` and `DOTRETICULUM_PYTHON` at that checkout and interpreter and set `DOTRETICULUM_LEGACY_REGRESSION=1` for the regression run. `Invoke-ContractIntegration.ps1` verifies that profile itself when given the legacy paths via `-Python` and `-Upstream` (or `DOTRETICULUM_LEGACY_PYTHON` and `DOTRETICULUM_LEGACY_UPSTREAM`). These results are not 1.6.2 Compatibility evidence.

## Building and testing

Build and test the whole solution:

```sh
dotnet build DotReticulum.slnx -c Release
dotnet test DotReticulum.slnx -c Release
```

### Test categories

Every test class carries `[Trait("Category", "...")]`, and new test classes must too.

| Category | Meaning |
|---|---|
| `Unit` | In-process and deterministic: no sockets, subprocesses, serial ports or external tools. |
| `Integration` | Uses real OS resources: loopback sockets, child processes, git, serial/pty, a native executable. Still runs by default. |
| `Live` | Needs the pinned Python reference; set on individual test methods and skipped unless `DOTRETICULUM_LIVE=1`. Live tests sit inside `Integration` classes. |

A class that mixes both kinds is tagged by its heavier side. A single method that needs a native executable or the reference sets its own gate and skips explicitly.

You can run a subset with a trait filter:

```sh
dotnet test DotReticulum.slnx -c Release --filter "Category=Unit"
dotnet test DotReticulum.slnx -c Release --filter "Category=Integration"
```

### The test runner

`tests\Invoke-Tests.ps1` wraps the common combinations:

```powershell
pwsh -NoProfile -File tests\Invoke-Tests.ps1
pwsh -NoProfile -File tests\Invoke-Tests.ps1 -Coverage
pwsh -NoProfile -File tests\Invoke-Tests.ps1 -Live -Python C:\Reference\venv\Scripts\python.exe -Upstream C:\Reference\Reticulum
pwsh -NoProfile -File tests\Invoke-Tests.ps1 -Pester
```

Its options:

- `-NativeExe <path>` also exercises the published NativeAOT peer.
- `-Filter <expression>` passes a test filter to `dotnet test`. It cannot be combined with `-Coverage`.
- `-Coverage` requires the full solution and uses a fresh results directory, which you can supply with `-ResultsDirectory`.
- `-Live` consumes an existing pinned reference checkout and virtual environment. It does not install packages, change pins or fetch code. The runner selects in-process `rnsd` for supported local-destination tests, fails on command errors and restores its environment overrides.
- `-Pester` runs the Pester suites after the .NET suite, using `-NativeExe` as the Pester application when supplied.

### Pester tooling and CLI tests

Pester (5.7.1 or newer) tests the tooling and drives the command-line applications as real processes:

```powershell
dotnet build DotReticulum.slnx -c Release
pwsh -NoProfile -File tests\Invoke-PesterTests.ps1
pwsh -NoProfile -File tests\Invoke-PesterTests.ps1 -ToolingOnly
pwsh -NoProfile -File tests\Invoke-PesterTests.ps1 -Application C:\Publish\DotReticulum.Applications.exe
```

By default it tests the built Release DLL. With `-Application` it tests the published executable you supply.

- Tooling cases cover coverage merging and exclusions, incomplete or malformed reports and runner input guards.
- CLI suites launch actual processes. They cover identity persistence, signatures and encryption, runtime configuration and recovery, interface and resource behavior, network utilities, shell, Git errors, device-maintenance safety, transfer and execution cases, and authenticated multi-megabyte `rncp` transfers.

No public gateway is needed, and the default suite needs no Python. Supplying both `-Python` and `-Upstream` enables extra process comparisons against the verified reference; unavailable reference modes skip explicitly.

The suites use isolated temporary directories and bounded process waits. They capture stdout and stderr, and terminate only processes they launched. Pester checks application boundaries; protocol-level interoperability assertions stay in xUnit.

### NativeAOT

Production projects enable AOT and trimming analysis. Avoid reflection-based serialization, dynamic code generation and platform-specific assumptions. Prefer spans and memory, cancellation-aware asynchronous operations and explicit wire formats. Use platform cryptography where it is supported, and never invent primitives. Curve25519 uses Bouncy Castle, because portable .NET APIs do not expose raw Ed25519 and X25519 operations.

Publish with trimming and AOT warnings as errors:

```sh
dotnet publish src/DotReticulum.Applications/DotReticulum.Applications.csproj -c Release -r <rid> -p:ILLinkTreatWarningsAsErrors=true -p:IlcTreatWarningsAsErrors=true
```

Use `linux-x64`, `win-x64` or `osx-arm64` for `<rid>`. These are the platforms the GitHub Actions matrix exercises. Physical-hardware acceptance and platforms beyond these three are outside the current roadmap and remain unverified, not passed. Do not claim support for a platform merely because managed code compiles there.

A successful publish or help screen does not show that the native code paths work. Run `--help` and a representative native transfer that exercises links, encryption and compression, and record which features actually ran. For the compressed multi-megabyte round trip, set `DOTRETICULUM_NATIVE_EXE` to the published executable and run:

```sh
dotnet test tests/DotReticulum.Applications.Tests -c Release --filter FullyQualifiedName~NativeResourceTests
```

Without that variable the test skips explicitly.

To package and install the published utilities, see [Installing native DotReticulum utilities](../docs/installation.md).

## Compatibility tests

The shared Compatibility suite checks claims that upstream itself advertises. It runs the **same scenario, inputs and assertions** against the upstream Python reference and against the native .NET candidates. Only the invocation adapters differ.

### Running compatibility locally

From the repository root, with no parameters or preconfigured reference paths:

```powershell
.\tests\Compatibility\Invoke-CompatibilityTests.ps1
```

This needs the prerequisites from [Setting up](#setting-up), plus Python with venv and pip support and GitHub access for the comparison mirror. No Reticulum gateway is needed, and the runner never contacts the hosted repository node. The automatic path supports Windows x64, Linux x64 and macOS ARM64.

The script:

1. Publishes a fresh native candidate.
2. Provisions the pinned reference from the GitHub comparison mirror (`-ProvisionReference`), strictly verifying the pinned commit and tree. This is not publisher authentication.
3. Provisions an isolated Python environment. Reference dependencies are installed only inside that run's virtual environment; no global tools are installed.
4. Runs both the .NET and upstream candidates, including T001's retrieval from a pinned upstream `rngit` server the harness runs on loopback.

Each invocation prints and keeps a unique `TestResults\compatibility-local-*` directory with the native executable, reference artifacts, NUnit XML and per-test JSON reports. Existing results are never overwritten. Failed setup or retrieval is never treated as passing compatibility.

`-Prepare` keeps the automatic setup while overriding selected values, for example `-Prepare -Implementation DotReticulum` to run only the .NET candidate, or `-Prepare -Application <native-executable>` to avoid republishing. Explicit invocations without `-Prepare` keep the manual and CI behavior, including environment-sourced reference paths and the fixed default output directory. `Get-Help .\tests\Compatibility\Invoke-CompatibilityTests.ps1 -Full` documents every override.

### How the suite is organized

- `tests\Compatibility\catalog.json` maps stable claim IDs such as `C004` to upstream citations. Claim text is a verbatim excerpt of the pinned upstream, not our interpretation, and each citation gives its file and exact lines.
- `tests\Compatibility\Claims\*.Tests.ps1` holds the readable acceptance cases. `Describe` names the group, and each `It` names the concrete acceptance behavior and carries a stable test ID such as `T006`. Test descriptions and scope comments explain what is actually exercised, without narrowing the quoted claim.
- Helpers under `tests\Compatibility\Support` handle invocation, reference nodes and lifecycle. Python adapters under `tests\Interop` execute upstream APIs, not acceptance assertions.

Append new numeric IDs; never renumber existing ones. Candidate initialization checks every quoted excerpt at its cited lines against the provisioned, import-verified pin, and stale quotations fail explicitly.

The catalog's optional `citation.uri` (shown as `CitationUri` in discovery) is navigation metadata only. Use the original website URL for website claims, or a verified NomadNet source link when one is available. It stays blank for current source claims until those links are verified, and no GitHub mirror URL is substituted. Tests always use the verified pinned checkout, whether or not a browsing link exists.

NomadNet browsing remains unverified. The Git destination resolved, but the derived page destination could not establish a link through our .NET stack. The browser accepts destination and page addresses and pinned blob fields, but neither an external clickable URI scheme nor source-line anchors were established. The development history records the exact reproduction.

You can list tests with their upstream citations without fetching, starting peers or running anything:

```powershell
pwsh -NoProfile -File tests\Compatibility\Get-CompatibilityTests.ps1
pwsh -NoProfile -File tests\Compatibility\Get-CompatibilityTests.ps1 -IncludeUncoveredClaims
```

### What the cases cover

At the time of writing the inventory has 42 distinct tests and 17 quoted claims; the discovery command above is authoritative. The cases cover:

- Identity generation, persistence, import and export, and public-only restrictions.
- Valid, corrupted and modified signatures, and authenticated decryption failures.
- Delivery proofs: confirmed, missing, forged and truncated.
- Authenticated management requests, including authorization denial and responses larger than the packet payload.
- Application requests and responses through an authorized executable consumer.
- Bidirectional multi-megabyte `rncp` transfers, automatic compression, authorized fetches, and authorization or missing-file failure followed by recovery.
- TCP IFAC mismatches.
- Channel stream delivery in both directions with the upstream Channel and Buffer message codecs.
- Bidirectional exact file delivery across a two-hop UDP/TCP path through a fixed upstream router, with no static routes and the upstream link's observed hop count.

Assertions check persisted bytes and actual peer observations, not only exit status. This is bounded evidence:

- The Channel case covers Buffer message encoding, not the general reader and writer APIs, loss or soak.
- The routing cases do not establish alternate routes, RF or impaired meshes.
- TCP IFAC does not establish authentication on every bearer.
- Direct transfers do not establish impaired-link or sustained-soak acceptance.

Windows `rncp` cases use a disclosed reference-side workaround; see [Moving to a new upstream release](#moving-to-a-new-upstream-release).

### Upstream baseline and the results table

In multi-node cases, upstream RNS is the fixed reference peer. Upstream-to-upstream is the baseline, and the .NET candidate then replaces only the candidate node on each OS. Using Python merely as a peer never passes the Upstream column, and a missing baseline result never implies an Upstream pass.

The consolidated table has one row per Pester `It` case, with Upstream, .NET Linux, .NET macOS and .NET Windows side by side. Each cell is Pester's own outcome. There is no Family classification and no calculated claim-level verdict. Test IDs link to the test source line at the executing commit. The summary contains only the table; diagnostics and provenance stay in logs, NUnit XML and per-test JSON artifacts.

`tests\Integration\catalog.json` and `tests\Invoke-ContractIntegration.ps1` hold the behavioral, .NET-only and mixed-peer process checks. CI runs those under **Test** and reports them in the Native table, not under Compatibility. That broader contract ledger is implementation and integration evidence, not a four-target compatibility report.

### Reference provisioning and retrieval in CI

No CI job or unattended automation contacts the hosted repository node or public Reticulum gateways. DotReticulum voluntarily counts itself among the automated consumers the hosted node's identification notice targets and complies ([#59](https://github.com/dennispayne/DotReticulum/issues/59)).

CI provisions the pinned upstream source from the GitHub comparison mirror at the exact pin with `tests\Save-ReferenceSource.ps1`, strictly verifying the pinned commit and tree before `tests\Initialize-Reference.ps1` builds temporary checkouts and virtual environments. This provisions an already-chosen pin; the mirror is never the origin of a new pin, and object integrity does not authenticate the publisher.

CI's **Compatibility** jobs still exercise Git over Reticulum as an advertised feature. In T001, each candidate's Git client (the native `rngit` for DotReticulum, the pinned Python Git helper for the Upstream baseline) fetches from an actual pinned upstream Python `rngit` server that the harness runs on loopback on each platform. The fetch:

- Seeds only history up to the pin's parent.
- Requires the pinned commit to be initially absent.
- Receives nonzero Git bundle bytes over Reticulum.
- Verifies strict fsck and the exact pinned commit and tree.

This is a seeded incremental fetch from a local host, not public-network retrieval, a full clone, push, hosting or publisher authentication. The upstream baseline's adapter only observes bundle sizes and delegates request and fetch processing to upstream, without a wire shim. Dependency versions are recorded in `tests\Interop\reference_environment.py` and `tests\Interop\reference-requirements.txt`, and the actually imported modules are checked before testing.

When something is missing:

- A failed T001 retrieval fails its Pester Git test; the remaining Compatibility cases depend on the provisioned reference, not on T001 passing.
- Without the provisioned reference, the upstream baseline cannot pass and Python-peer integration cases skip explicitly. Non-reference Test cases can still run.

Compatibility always uses the canonical pin in `tests\Interop\reference_environment.py`. Moving the pin is a separate, explicit change (see [Moving to a new upstream release](#moving-to-a-new-upstream-release)). There is no standalone fetch workflow or historical-artifact lookup.

## Coverage

Measure production coverage with the Coverlet collector, then merge the reports across test projects:

```sh
dotnet test DotReticulum.slnx -c Release --settings tests/coverage.runsettings --collect:"XPlat Code Coverage" --results-directory TestResults/coverage-<unique-run>
pwsh -NoProfile -File tests/Get-CoverageSummary.ps1 TestResults/coverage-<unique-run>
```

- Use a fresh results directory for every run, so stale reports cannot inflate coverage.
- Do not run other builds or tests against the same output directories while the collector is instrumenting assemblies.
- The summary counts shared lines and individual branch paths once across all test projects. It excludes test assemblies and rejects reports that are missing a production project.
- Record whether `DOTRETICULUM_LIVE=1` was enabled. The default suite skips Python interoperability tests.

Coverage shows execution, not correctness. Prefer focused tests of uncovered failure behavior over coverage-only assertions.

In CI, production line and branch coverage is reported beneath the Unit and Integration tables, per project and overall, for the platforms included in that Test. Push/PR runs include Linux and Windows; macOS is included in the weekly run and optional manual Build dispatch. If the Build did not include macOS, the summary says not run and the coverage badge keeps the last actual macOS evidence (or says not run if none exists). Each suite is measured independently, and percentages are never averaged or added. The merged report counts each line and branch covered by either suite once. All of these measure managed test processes, not separately launched native executables.

The coverage badges use the same merged Unit and Integration source-point counts. After a successful automatic main Test run, the **Coverage badges** workflow updates only `assets/coverage/*.json` on `main`. Those paths do not trigger Build or Static analysis, and publishing does not rebuild or execute downloaded artifacts. `assets/coverage/source.json` records the Test run, attempt and tested commit, and older runs cannot overwrite newer results. Shields endpoint badges read the public raw JSON with a five-minute cache. To bootstrap manually:

```powershell
gh workflow run coverage-badges.yml -f test_run_id=<successful-automatic-main-Test-id>
```

## Static analysis

The [Static analysis workflow](workflows/codeql.yml) uses CodeQL advanced setup for Actions, C# and Python, plus PSScriptAnalyzer for every tracked PowerShell script, module and data file, tests included. It runs on relevant pull request and push changes, weekly on Monday at 05:00 UTC, and on demand. Do not re-enable GitHub-managed default setup alongside it.

CodeQL keeps its default query suite, and C# is built with the pinned SDK for extraction. You can run the PowerShell checks locally:

```powershell
.\tools\Invoke-PowerShellAnalysis.ps1
```

`tools/PSScriptAnalyzerSettings.psd1` selects focused correctness and security rules and approved function verbs, not a blanket formatting policy. Enabled warnings and errors fail the job after the SARIF is written. Suppress genuine exceptions narrowly, with a justification. Public IFAC test fixture values are not production secrets. Pester still covers basic entry-point help.

The workflow summary shows each analyzer and language, its job status and finding counts, with bounded finding details. A completed CodeQL job does not mean there were no findings; results are handled through Code Scanning rather than an arbitrary zero-alert gate. Missing or failed analyses stay explicitly incomplete. SARIF artifacts are kept for 14 days. Fork pull requests run analysis and reporting without uploading SARIF to Code Scanning.

## Continuous integration

### Build

`build.yml` compiles the solution and publishes NativeAOT binaries on Linux, macOS and Windows. It uploads portable managed test outputs and the exact native binaries. A separate, non-executing attestation job signs trusted main-branch artifacts. Pull request builds keep read-only permissions and are not attested.

### Test

After a successful Build, `test.yml` runs separate **Unit**, **Integration** and **Compatibility** platform matrices against that Build's exact commit and artifacts, without rebuilding. Integration restores the application's MSBuild metadata only for the versioning-tool check; it does not compile another binary.

The security boundaries are:

- Trusted main artifacts require verified signed provenance, matching commit and runtime manifests, and SHA-256 digests.
- Pull requests (including forks) and feature-branch Builds get read-only `workflow_run` feedback without attestation.
- Scheduled and manual Test runs accept only trusted main Builds.
- No test job receives secrets or write permissions, and downstream jobs have no persisted checkout credentials.

A normal Build completion runs bounded checks. Longer live checks, mesh and recovery, native CLI and installation, and repeated traffic all belong to **Integration** rather than further test categories. Hardware and I2P prerequisites still skip explicitly, so these checks do not establish acceptance for every bearer or device.

### Scheduled and manual runs

The trusted **Test request** workflow owns the schedule and manual inputs. It selects and pins the newest successful main Build:

- Tuesday 06:00 UTC runs live Integration once.
- Saturday 06:00 UTC repeats the mixed-mesh/recovery and constrained native Buffer cases three times.
- A manual full Integration run includes the constrained native case too.

Manual runs can select an explicit Build:

```powershell
gh workflow run build.yml
gh workflow run test-request.yml -f build_run_id=123456789
gh workflow run test-request.yml -f full_integration=true -f iterations=3
```

Test request runs only on main with read permissions. It executes no dynamic producing source or Build artifacts, and uploads only the exact Build ID and cadence as JSON. Test runs only on completion of Build or Test request. It validates the request producer's repository, workflow, branch, event, success and request fields before accepting that exact main Build. Ordinary Build feedback and each requested cadence use separate concurrency groups.

The selection is recorded before downloading. Missing or expired artifacts fail rather than falling back to another run or rebuilding. Repetitions are bounded to 1–10 and keep every failure, even if a later round passes. Integration results keep component and iteration labels in one platform table.

### Retries

Selective job retries keep the source gate's report group, so unchanged platform reports and the canonical reference stay available. A retried job replaces only its own report artifact; rerunning the whole workflow creates a new group. Retries never select a different Build or silently rebuild.

### Inactivity reminders

The weekly inactivity workflow labels unassigned issues and non-draft pull requests after 90 days without activity. It never closes work or deletes branches. Assignments, milestones and the `pinned`, `security` or `never-stale` labels exempt work, and a new comment removes `stale`. Manual dispatch defaults to a dry run, so maintainers can preview reminders without changing anything.

## Submitting changes

Before you open a pull request:

1. Run the checks that cover your change: the relevant tests, `Invoke-PowerShellAnalysis.ps1` for PowerShell changes, and a NativeAOT publish plus an exercised feature flow for production changes. Documentation-only changes need no build.
2. Work through the [pull request checklist](PULL_REQUEST_TEMPLATE.md): tests, reference vectors, interoperability evidence, the NativeAOT check, secrets and license notices.
3. Explain any upstream wire-compatibility or license implications.
4. Keep the README interoperability table, `TODO.md` checkboxes and the [development history](development-history.md) evidence honest. Unit vectors are not live-node interop.

## Moving to a new upstream release

DotReticulum's version is the targeted upstream RNS version plus a git-height build number (see the README's [Versioning](../README.md#versioning) section). Anyone may take the project to the next upstream release, for example 1.5.8:

1. Prefer one human-run retrieval with our own Git helper from the primary `rns://` repository, with the existing persistent identity and in accordance with [#59](https://github.com/dennispayne/DotReticulum/issues/59). Where that route is unavailable, an explicit pin update can use a release tag authenticated against an independently known maintainer identity, even when the objects are supplied by the [comparison mirror](https://github.com/markqvist/Reticulum). Verify the exact tag, peeled commit and tree, run strict Git object checks, and record signature evidence separately from retrieval provenance. Do not authorize retries or infer trust from the mirror or tagger field.
2. Update `PINNED_RNS_SHA`, `PINNED_RNS_TREE`, `PINNED_RNS_VERSION` and, if needed, the LXMF version in `tests/Interop/reference_environment.py`. Update the README and exact claim citation locations. CI provisions that verified pin from the mirror. [DotReticulum.Ecosystem](https://github.com/dennispayne/DotReticulum.Ecosystem) tracks a separate pin.
3. Generate new vectors by executing the new upstream when implementing changed contracts. Keep existing vectors and their provenance for regression coverage.
4. Review upstream changes since the old pin, update the code and `TODO.md` as appropriate, and run the live suites.
5. Re-check the reference-side shims described below against the new upstream.
6. Edit `version.json` to the new target (the build height resets) and verify the applications' `--version`/help output.
7. Record the change in `.github/development-history.md`.

### Reference-side shims

On Windows, the `rncp` reference adapter uses a disclosed workaround that replaces `shutil.move` with `copyfile` to retain received files. Those Windows cases are therefore not evidence of unmodified-upstream Windows file-retention behavior. Unix uses no retention shim.
