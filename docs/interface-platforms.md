# Interface platforms and local sharing

Platform support depends on the interface and the operation. A managed build or a passing simulator test does not show that a physical device, native provider or network feature works on a platform. No platform is considered supported just because the code builds for it.

## Tested platforms

| Platform | What has been exercised |
| --- | --- |
| Windows x64 | Managed build and test suites, and NativeAOT acceptance. Pipe process ownership and selected serial-device detection have software and hardware evidence. Physical radio operation is not established. |
| Linux x64 | Managed suites and NativeAOT acceptance. Backbone is Linux-gated. AutoInterface traffic with pinned Python across network namespaces is tested, which does not prove physical LAN or multicast hardware support. |
| macOS ARM64 | Hosted build, managed test suite and NativeAOT resource test pass. The rnsh Darwin PTY backend has bounded macOS execution acceptance; see [rnsh](rnsh.md). These results do not establish behavior for every interface on macOS. |
| Other operating systems and architectures | Outside the current roadmap and unverified. Check each interface rather than assuming support from .NET socket portability. |

See [TODO](../TODO.md) for the active capability list. Audio and video interfaces, and extensions absent from the pinned upstream, are outside this implementation's interface scope.

## Local shared instances

A shared instance lets one Reticulum runtime own the physical interfaces while other programs on the same machine connect to it as local clients.

```
[reticulum]
  share_instance = yes

  # Optional. TCP is the default on Windows and macOS.
  # shared_instance_type = tcp
  # shared_instance_port = 37428
  # instance_control_port = 37429
```

### Endpoints

On Linux, the local packet endpoint is an abstract AF_UNIX address, `NUL + "rns/" + instance_name`, with `default` as the instance name when none is set. Management RPC appends `/rpc`. These live in the kernel's abstract namespace; they are not files to create, chmod or unlink.

With `shared_instance_type = tcp`, packets use `127.0.0.1:37428` and RPC uses `127.0.0.1:37429` by default. Windows and macOS always use TCP. Instance names do not select TCP ports, so independent TCP instances need distinct port pairs.

### Behavior

- The native host elects a single owner before constructing any physical interfaces. If a shared instance is required and cannot be established, startup fails instead of silently running standalone.
- The owner constructs and starts the physical interfaces. Clients do not create duplicate physical interfaces.
- The local packet bearer uses HDLC framing (`0x7e` flag, `0x7d` escape, XOR `0x20`), a 262144-byte hardware MTU and a nominal 1 Gbit/s bitrate.
- Each accepted client is a separate peer, and at most 64 are admitted. A failed client does not terminate the owner or other clients.
- If the owner is lost, shared links and routing state are torn down. A recovered owner re-announces local SINGLE destinations.
- Management RPC uses its own endpoint and authentication key. A packet connection does not authenticate management operations.

## Versioning

The project version is the targeted RNS release plus the git height (`1.5.7.<height>`). Tool `--version` output names the reference release (`reference RNS 1.5.7`). See [Versioning](../README.md#versioning).

## Verification boundaries

- Shared-instance tests run separate native and Python processes over TCP, covering owner and client roles and authenticated management. They do not prove Linux abstract-socket interoperability.
- Native serial simulators, opt-in RNode detection and AutoInterface namespace tests are separate from physical USB or RF acceptance. Physical-hardware testing is outside the current roadmap and remains unverified.
- Windows x64 and Linux x64 are the most thoroughly exercised environments. macOS ARM64 evidence is limited to the hosted checks listed above.
