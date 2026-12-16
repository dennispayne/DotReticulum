[![Build](https://github.com/dennispayne/DotReticulum/actions/workflows/build.yml/badge.svg)](https://github.com/dennispayne/DotReticulum/actions/workflows/build.yml) [![Test](https://github.com/dennispayne/DotReticulum/actions/workflows/test.yml/badge.svg)](https://github.com/dennispayne/DotReticulum/actions/workflows/test.yml) [![CodeQL](https://github.com/dennispayne/DotReticulum/actions/workflows/github-code-scanning/codeql/badge.svg)](https://github.com/dennispayne/DotReticulum/actions/workflows/github-code-scanning/codeql) [![Static analysis](https://github.com/dennispayne/DotReticulum/actions/workflows/codeql.yml/badge.svg)](https://github.com/dennispayne/DotReticulum/actions/workflows/codeql.yml)
![Linux coverage](https://img.shields.io/endpoint?url=https%3A%2F%2Fraw.githubusercontent.com%2Fdennispayne%2FDotReticulum%2Fmain%2Fassets%2Fcoverage%2Flinux-x64.json)
![macOS coverage](https://img.shields.io/endpoint?url=https%3A%2F%2Fraw.githubusercontent.com%2Fdennispayne%2FDotReticulum%2Fmain%2Fassets%2Fcoverage%2Fosx-arm64.json)
![Windows coverage](https://img.shields.io/endpoint?url=https%3A%2F%2Fraw.githubusercontent.com%2Fdennispayne%2FDotReticulum%2Fmain%2Fassets%2Fcoverage%2Fwin-x64.json)
<p align="center">
  <img src="assets/branding/dotreticulum.svg" width="240" height="240" alt="DotReticulum: Reticulum network motif on a purple hexagon">
</p>

# DotReticulum

DotReticulum is a native C# / .NET 10 implementation of the [Reticulum Network Stack](https://reticulum.network) (RNS). It is built to interoperate with the Python reference implementation, so that a .NET node can discover, link with, route for and exchange data with upstream Reticulum nodes.

The goal is high-fidelity feature and behavioral parity with the pinned upstream RNS repository. DotReticulum is written as idiomatic native .NET, not as a line-by-line translation of the Python code.

> [!WARNING]
> DotReticulum is an **experiment in having an LLM build a Reticulum implementation**. It is as much about developing skills in AI agent wrangling, and using CI to improve coding outcomes, as it is about doing odd things in .NET just to see whether they work. Almost all of its code, tests and documentation were written by AI coding agents under human direction. It is experimental, audited as much as this human is capable of (that is, not nearly enough), and **not** for production or security-critical use. Be careful with it.
>
> It is **not** an official, endorsed or community-recognized Reticulum implementation, and it is not the work of the Reticulum project or its maintainer. Do not treat it as a known-good implementation. Those are listed in the [upstream README](https://github.com/markqvist/Reticulum#community-implementations).
>
> The upstream project takes a strict but fair view of LLM-generated implementations, documentation and licensing claims. See the [Brandolini's Reference](https://reticulum.network/manual/brandolinis.html) chapter of the manual. DotReticulum acknowledges that position and makes no attempt to influence it, to seek recognition, or to claim anything on upstream's behalf. The upstream author's opinions are shared here, and this project is a good-faith effort to comply with them.
>
> In keeping with that position, this project keeps the [Reticulum License](LICENSE) and its copyright notice intact, and does not relicense or assert its own license over derived work. Compatibility claims here are exactly as strong as the recorded evidence, and no stronger.

## Read the documentation

The DotReticulum documentation lives in the [docs](docs/README.md) folder and is organized like the upstream manual: getting started, using the utilities, interfaces, building networks, protocol building blocks and compatibility. Start with the [documentation index](docs/README.md).

For Reticulum itself, read the upstream [Reticulum manual](https://reticulum.network/manual/). It is the authoritative description of the protocol and its concepts, and DotReticulum's documentation assumes you are familiar with it.

## Notable features

- Wire-compatible identities, destinations, packets, announces (including ratchets), paths, links, requests, resources, Channel and Buffer
- Multi-hop transport and the `rnsd` daemon, with shared instances, management and discovery
- Interfaces for UDP, TCP client and server, serial, Auto, Backbone, Pipe, KISS and AX.25, RNode, Multi-RNode, I2P, Weave and Local, with IFAC authentication
- The upstream utility set as one NativeAOT executable: `rnsd`, `rnstatus`, `rnpath`, `rnprobe`, `rnid`, `rncp`, `rnx`, `rnsh` and `rnodeconf`, plus `rngit`, `git-remote-rns` and `rngcs` for Git over Reticulum
- Idiomatic, trimming- and NativeAOT-friendly .NET, with asynchronous I/O, cancellation, bounded resource use and no reflection-based serialization

These features are a target, not a claim of complete parity. See [Compatibility](#compatibility) for what has actually been verified.

## Reference implementation

The Python code in the upstream repository is the Reference Implementation of Reticulum. Together with its manual, it defines the Reticulum Protocol. DotReticulum tracks the reference; it does not replace it.

- **Primary home.** Reticulum hosts its own repository on the Reticulum network, retrievable with `rngit` (Git over Reticulum) at `rns://7649a50d84610232d1416b41d2896aff/reticulum/reticulum`. DotReticulum takes its reference pins from this source, retrieved manually by a human with its own .NET `rngit` client when moving to a new release. The hosted node's notice asks users to identify themselves because of automated scrapers; as a predominantly LLM-driven project, DotReticulum voluntarily counts itself among the automated consumers that notice targets, agrees with its sentiment, and keeps its access rare, manual and under one persistent client identity ([#59](https://github.com/dennispayne/DotReticulum/issues/59)). CI never contacts the hosted node or public Reticulum gateways.
- **GitHub mirror.** [github.com/markqvist/Reticulum](https://github.com/markqvist/Reticulum) is a public mirror of that repository ("all development is happening elsewhere"). It is an easy place to browse the upstream code. CI provisions the already-chosen pinned source from it and strictly verifies the pinned commit and tree; Git object integrity is not publisher authentication. DotReticulum never takes a new reference pin from the mirror.
- **Manual.** [reticulum.network/manual](https://reticulum.network/manual/).

The current target is **RNS 1.5.7**, upstream commit `a29bfb51c468945c96a1ee22cae0114e993e2391`.

## Installation

Published packages contain one native executable per tool, so you run `rnsd`, not `DotReticulum.Applications rnsd`. No .NET runtime is needed to run them. Releases provide portable ZIPs; the release workflow also builds native Windows, Linux and macOS installers. The installers make system-wide changes, while the separate local installation script leaves `PATH` for you to edit. See [Installing the utilities](docs/installation.md) for locations, removal and limitations.

To run a utility straight from source:

```sh
dotnet run --project src/DotReticulum.Applications -- rnsd --help
```

To use the stack from your own .NET 10 project, reference the [DotReticulum.Applications package](https://www.nuget.org/packages/DotReticulum.Applications), for example `dotnet add package DotReticulum.Applications`, which brings in Core, Crypto, Transport and Interfaces.

## Building from source

Building requires the .NET 10 SDK, pinned in `global.json`. NativeAOT publishing also needs the platform's native toolchain: MSVC build tools on Windows, `clang` and `zlib1g-dev` on Linux, or the Xcode tools on macOS.

```sh
dotnet build DotReticulum.slnx -c Release
dotnet test DotReticulum.slnx -c Release
dotnet publish src/DotReticulum.Applications/DotReticulum.Applications.csproj -c Release -r <rid> -p:ILLinkTreatWarningsAsErrors=true -p:IlcTreatWarningsAsErrors=true
```

`<rid>` is `win-x64`, `linux-x64` or `osx-arm64`. The default test suite needs no Python. Live tests are opt-in and need the pinned reference; see the [contributing guidance](.github/CONTRIBUTING.md). Per-change CI builds and tests on Windows and Linux; the Tuesday weekly run adds macOS, and manual Build dispatch can opt into macOS. Releases build all three RIDs. For each Test run, the selected platform binaries run an encrypted multi-megabyte resource round trip.

The solution is split into these projects:

| Project | Responsibility |
| --- | --- |
| `src/DotReticulum.Core` | Identities, wire packets, destinations, packet-interface contract, bounded interface manager |
| `src/DotReticulum.Crypto` | Ed25519, X25519, HKDF, Reticulum tokens |
| `src/DotReticulum.Transport` | Announces, routing, links, resources |
| `src/DotReticulum.Interfaces` | Interface implementations |
| `src/DotReticulum.Applications` | Client runtime and the command-line utilities |

Raw Curve25519 uses Bouncy Castle, because .NET has no portable raw Ed25519/X25519 API. Everything else uses `System.Security.Cryptography`. Reticulum tokens are binary `IV || ciphertext || HMAC`, not standard Fernet.

## Compatibility

Live Python interoperability tests exchange traffic with an actual pinned Python reference node, including over loopback. A case that uses a reference-side shim does not establish the corresponding unmodified upstream behavior. Unit vectors and .NET-only round trips are not live Python interoperability.

The [Compatibility claims snapshot](docs/Claims.md) reports individual Pester outcomes for the pinned Python reference and native Linux, macOS and Windows candidates. It links each test to its source and does not infer a claim-level pass. See the [testing guide](docs/testing.md) for the test and CI process.

These results are bounded evidence, not comprehensive feature, API, platform or topology parity. A passing scenario covers only its stated inputs, peers, direction, platform and behavior. Software tests do not establish hardware or RF support. The active remaining work is in [TODO.md](TODO.md).

| Platform | Status |
| --- | --- |
| Windows x64 | Built, tested and NativeAOT-published; primary development platform |
| Linux x64 | Built, tested and NativeAOT-published; Auto and Backbone live-tested |
| macOS ARM64 | CI builds it, runs the managed suite and an encrypted multi-megabyte native resource transfer; bounded `rnsh` terminal/native flows and actual Python roles verified; native PKG installation and reinstallation verified |
| Linux ARM/RISC-V, FreeBSD, iOS | Not verified; a managed build is not platform support |

Current acceptance is limited to the existing Windows, Linux x64 and macOS ARM64 Actions targets and testable software behavior. Physical-device testing and other platform targets are outside the roadmap and remain unverified.

## Versioning

A DotReticulum version is **the upstream RNS release it targets plus a build number**: `1.5.7.<height>`.

- The first three components are the upstream RNS version, entered by hand in [`version.json`](version.json). They change only when the project's reference moves to a new upstream release.
- The last component is the git height from [Nerdbank.GitVersioning](https://github.com/dotnet/Nerdbank.GitVersioning): the number of commits since the version in `version.json` last changed. It rises with every commit and resets when the upstream number changes.
- Tool `--version` output reports the upstream RNS version the tool is compatible with ("reference RNS 1.5.7").

So `1.5.7.42` is the forty-second build aimed at RNS 1.5.7. A version number names the target, not completed parity. To move to a newer upstream, see [Moving to a new upstream release](.github/CONTRIBUTING.md#moving-to-a-new-upstream-release).

### Releases

A release is a `v<version>` tag, such as `v1.5.7.42`, on `main`. Create it with `pwsh tools/New-ReleaseTag.ps1` and push it. The [Release workflow](.github/workflows/release.yml) builds NativeAOT ZIPs and platform installers for `linux-x64`, `win-x64` and `osx-arm64`, and attaches them and SHA-256 checksums to a GitHub release. It also publishes the five `src` libraries to NuGet.org at the same version, using [trusted publishing](https://learn.microsoft.com/nuget/nuget-org/trusted-publishing) rather than a stored API key. A manual run builds the same artifacts and packages without publishing anything.

Publication requires successful main-branch Build and Static analysis runs for the exact tagged commit, and the successful automatic Test run produced by that Build. A failed, incomplete or missing run blocks the release and both package feeds. Documentation-only commits do not start those checks automatically: run `gh workflow run build.yml --ref main` and `gh workflow run codeql.yml --ref main`, then wait for Build, its downstream Test, and Static analysis to succeed before tagging. If `main` changes, check the new commit instead.

For pushed version-tag releases, the workflow also publishes the libraries to GitHub Packages. Configure the NuGet source as `https://nuget.pkg.github.com/dennispayne/index.json`; package consumption requires authentication and an account or token with access to the package. Public anonymous access is not guaranteed, and this workflow configuration does not imply that any particular version is already available there.

Each ZIP contains the staged output of `tools/Invoke-DotReticulumPackaging.ps1`; the installers use the same staged files. Installers are unsigned, and the macOS package is not notarized. Existing releases are not changed retroactively. Platform support is only as strong as the recorded evidence; see [installation](docs/installation.md).

NuGet publishing needs a nuget.org trusted-publishing policy for this repository's `release.yml`, and a `NUGET_USER` Actions variable holding the nuget.org username that owns the policy. Without the variable the NuGet job fails explicitly after the GitHub release is created. Packages are not signed by the project; nuget.org adds its repository signature.

## Contributing

Contributions are welcome. Please read the [contributing guidance](.github/CONTRIBUTING.md) first. The [development history](.github/development-history.md) is a condensed record of past work and verification evidence, and [TODO.md](TODO.md) is the active checklist.

See the [accessibility guidance](docs/accessibility.md) for accessibility goals, known limitations and how to report problems.

## License

DotReticulum is released under the [Reticulum License](LICENSE), copied verbatim from upstream. The license adds restrictions on harmful systems and AI-training datasets that are not part of MIT, so this project is not MIT-licensed.
