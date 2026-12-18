# Testing DotReticulum

The test suites answer different questions. Their results describe the
specific behavior and environment exercised, not complete Reticulum parity.

| Suite | Question | Where |
| --- | --- | --- |
| Unit | Do individual behaviors and controlled component interactions work? | `tests\DotReticulum.*.Tests` |
| Integration | Do components, processes, published executables and peers work together? | C# test projects and `tests\Pester\ProcessIntegration` |
| Compatibility | Does the same advertised upstream behavior pass for both the pinned Python reference and each native candidate? | `tests\Compatibility\Claims` |
| Tooling | Do test, reporting, build and installation tools behave correctly? | `tests\Pester\Tooling` |

Integration includes real .NET/Python interoperability. A mixed-peer test
demonstrates the exchanges it actually exercises; it is not automatically a
shared Compatibility comparison. The shared suite runs the same scenarios and
assertions against upstream and the native Linux, macOS and Windows candidates.
Push/PR validation covers Linux and Windows; macOS runs on the weekly Tuesday
Build/Test and can be included by manual Build dispatch.
In multi-node scenarios the peer remains upstream; the upstream baseline uses
upstream as both candidate and peer.

The C# test projects mirror the production projects; larger groups have feature
directories such as `Transport.Tests\Links`, `Transport.Tests\Resources` and
`Applications.Tests\Git` (under their respective `tests\DotReticulum.*` paths).
Reference-vector generators and fixtures remain beside their owning projects.

## Running locally

From the repository root, with the .NET 10 SDK:

```powershell
dotnet build DotReticulum.slnx -c Release
dotnet test DotReticulum.slnx -c Release
dotnet test tests\DotReticulum.Core.Tests\DotReticulum.Core.Tests.csproj -c Release --filter "FullyQualifiedName~PacketTests"
```

Protocol vectors are not live-peer evidence. Live tests are opt-in and need a
verified pinned Python environment; native tests need a published executable.
Individual skips state missing prerequisites. `tests\Invoke-Tests.ps1 -Live`
accepts `-Python`, `-Upstream` and, for native cases, `-NativeExe`; run
`Get-Help .\tests\Invoke-Tests.ps1 -Full` for details.

PowerShell 7 and Pester 5.7.1 or later are required for process and tooling
tests. Some process cases require `-Python` and `-Upstream` and fail explicitly
when those inputs are absent; contract Integration excludes reference-tagged
cases when the verified peer is unavailable. Install dependencies explicitly,
then use:

```powershell
pwsh -NoProfile -File tests\Invoke-PesterTests.ps1 -ToolingOnly
pwsh -NoProfile -File tests\Invoke-Tests.ps1 -Pester
pwsh -NoProfile -File tests\Compatibility\Get-CompatibilityTests.ps1 -IncludeUncoveredClaims
```

Discovery only lists claims and cases; it does not fetch or start nodes. The
Compatibility runner can prepare a native candidate and reference itself:

```powershell
pwsh -NoProfile -File tests\Compatibility\Invoke-CompatibilityTests.ps1
```

This requires Git, Python, the .NET SDK, NativeAOT tools and GitHub access for
the comparison mirror; no Reticulum gateway is needed. The runner provisions the
pinned upstream from the mirror at the exact pin, verifies the pinned commit and
tree, and verifies the reference imports. It never contacts the hosted
repository node. See
`Get-Help .\tests\Compatibility\Invoke-CompatibilityTests.ps1 -Full`
for explicit application, reference and output options.

`tests\Receive-Reference.ps1` is a separate manual tool for rare,
human-initiated hosted retrieval, such as verifying a new upstream release before
moving the pin. It refuses to run under CI (`GITHUB_ACTIONS` or `CI`) and must not
be looped, retried or scheduled; see
[#59](https://github.com/dennispayne/DotReticulum/issues/59).

## CI evidence

Build publishes native and managed artifacts for Linux and Windows on relevant
pushes/PRs. Its Tuesday 03:00 UTC schedule adds macOS before the 06:00 UTC
weekly Test request; manual Build dispatch can opt in with `include_macos`, and
releases continue to build all three RIDs. Test derives its platform matrix
from the exact Build artifacts. An intentionally absent macOS platform is
reported as not run/unavailable, never passed or as zero coverage. No CI job
contacts the hosted repository node or public
Reticulum gateways. CI provisions the pinned upstream source from the GitHub
comparison mirror and strictly verifies the pinned commit and tree; object
integrity is not publisher authentication. That provisioned reference supplies
the Compatibility cases and Python baseline. CI separately provisions the
verified 1.5.7 peer for the existing unstamped Integration regressions; those
results are not evidence of 1.6.2 interoperability.

Compatibility test T001 asks each candidate's Git client (native `rngit` or
the pinned Python Git helper) to retrieve
initially missing pinned objects over Reticulum from an actual pinned upstream
`rngit` server that the harness runs on loopback on each platform. This is a
seeded incremental fetch from a local host, not public-network retrieval, a full
clone, push, hosting or publisher authentication. The remaining Compatibility
cases depend on the provisioned reference, not on T001 passing.

The 1.6.2 Python peers generate and enforce stamps using the supported `[stamps]`
settings at cost/value 8 and at most two workers, rather than the production
default costs. The T001 server also sets its advertised `rngit` link cost to 8
instead of the utility's own default of 18. These loopback tests do not
establish production stamp timing.
DotReticulum cases that require stamped network exchanges are explicitly
skipped until implementation; standalone cases still run. `-ProbeStampInterop`
executes the skipped scenarios for diagnosis and retains their actual outcomes.

The [claims snapshot](Claims.md) shows the published Test run, including failed
and unavailable outcomes, with links to individual tests and their evidence.
It identifies the tested commit, which may precede main.

The Test workflow provides per-test Compatibility and platform Unit/Integration
summaries and retains detailed reports as artifacts. Missing or skipped
evidence is not a pass. Results are tied to the tested commit, platform,
reference revision and actual topology. The snapshot describes the claim bounds;
[TODO.md](../TODO.md) is the active checklist for remaining work.

Automatic Test run names include the triggering Build run ID, so reporting can
verify that the actual producer was a trusted main-branch Build rather than
mistaking a pull-request run's default-branch workflow checkout for its source.

Managed production coverage is reported independently for Unit and Integration
and combined as a union of covered source points, not an average of percentages.
It does not measure separately launched NativeAOT executables. Coverage reports
indicate executed code, not that an advertised claim is fully met.
