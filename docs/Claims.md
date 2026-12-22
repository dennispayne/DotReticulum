# Compatibility claims

Tested commit: `07f786f63078af48f0be9a5a3b7340f10d9104ee`

Pinned reference: `a29bfb51c468945c96a1ee22cae0114e993e2391`

Test run: [`51028420246`](<https://github.com/dennispayne/DotReticulum/actions/runs/51028420246>) (attempt `1`)

<!-- claims-publisher run=51028420246 attempt=1 commit=07f786f63078af48f0be9a5a3b7340f10d9104ee -->

Each result is an individual Pester case outcome. No claim-level pass is inferred from its tests.
Links open the producing test step when identified, otherwise the job; they do not pinpoint individual case lines. Unlinked outcomes lack attributable job evidence.

C001/T001 demonstrates seeded incremental retrieval from a locally run pinned upstream rngit server only; it does not demonstrate full hosting/push, a fresh clone, public-network retrieval, or publisher authentication.

## C001: The \`\`rngit\`\` utility provides full Git repository hosting and interaction over Reticulum.

Citation: [docs/source/git.rst:33](<https://reticulum.network/manual/git.html#the-rngit-utility>)

| Test | Behavior | Upstream | Linux | macOS | Windows |
| --- | --- | --- | --- | --- | --- |
| [T001](<https://github.com/dennispayne/DotReticulum/blob/07f786f63078af48f0be9a5a3b7340f10d9104ee/tests/Compatibility/Claims/GitRetrieval.Tests.ps1#L15>) | Git over Reticulum retrieval from a pinned upstream rngit host &gt; retrieves initially missing pinned objects from a local pinned upstream rngit server using the candidate client | [Passed](<https://github.com/dennispayne/DotReticulum/actions/runs/51028420246/job/157547742188#step:6:1>) | [Passed](<https://github.com/dennispayne/DotReticulum/actions/runs/51028420246/job/157546269759#step:7:1>) | [Passed](<https://github.com/dennispayne/DotReticulum/actions/runs/51028420246/job/157546269746#step:7:1>) | [Passed](<https://github.com/dennispayne/DotReticulum/actions/runs/51028420246/job/157546269983#step:7:1>) |

## C002: Coordination\-less globally unique addressing and identification

Citation: [README.md:39](<https://reticulum.network/manual/whatis.html#what-does-reticulum-offer>)

| Test | Behavior | Upstream | Linux | macOS | Windows |
| --- | --- | --- | --- | --- | --- |
| [T002](<https://github.com/dennispayne/DotReticulum/blob/07f786f63078af48f0be9a5a3b7340f10d9104ee/tests/Compatibility/Claims/Addressing.Tests.ps1#L12>) | Cryptographic addressing &gt; persists the exact imported 64\-byte identity | [Passed](<https://github.com/dennispayne/DotReticulum/actions/runs/51028420246/job/157547742188#step:6:1>) | [Passed](<https://github.com/dennispayne/DotReticulum/actions/runs/51028420246/job/157547742355#step:9:1>) | [Passed](<https://github.com/dennispayne/DotReticulum/actions/runs/51028420246/job/157547742310#step:9:1>) | [Passed](<https://github.com/dennispayne/DotReticulum/actions/runs/51028420246/job/157547742186#step:9:1>) |
| [T003](<https://github.com/dennispayne/DotReticulum/blob/07f786f63078af48f0be9a5a3b7340f10d9104ee/tests/Compatibility/Claims/Addressing.Tests.ps1#L21>) | Cryptographic addressing &gt; derives the independent rns.id destination hash | [Passed](<https://github.com/dennispayne/DotReticulum/actions/runs/51028420246/job/157547742188#step:6:1>) | [Passed](<https://github.com/dennispayne/DotReticulum/actions/runs/51028420246/job/157547742355#step:9:1>) | [Passed](<https://github.com/dennispayne/DotReticulum/actions/runs/51028420246/job/157547742310#step:9:1>) | [Passed](<https://github.com/dennispayne/DotReticulum/actions/runs/51028420246/job/157547742186#step:9:1>) |

## C003: Asymmetric X25519 encryption and Ed25519 signatures as a basis for all communication

Citation: [README.md:46](<https://reticulum.network/manual/whatis.html#what-does-reticulum-offer>)

| Test | Behavior | Upstream | Linux | macOS | Windows |
| --- | --- | --- | --- | --- | --- |
| [T004](<https://github.com/dennispayne/DotReticulum/blob/07f786f63078af48f0be9a5a3b7340f10d9104ee/tests/Compatibility/Claims/Cryptography.Tests.ps1#L17>) | Cryptographic communication &gt; produces the independent detached Ed25519 signature bytes | [Passed](<https://github.com/dennispayne/DotReticulum/actions/runs/51028420246/job/157547742188#step:6:1>) | [Passed](<https://github.com/dennispayne/DotReticulum/actions/runs/51028420246/job/157547742355#step:9:1>) | [Passed](<https://github.com/dennispayne/DotReticulum/actions/runs/51028420246/job/157547742310#step:9:1>) | [Passed](<https://github.com/dennispayne/DotReticulum/actions/runs/51028420246/job/157547742186#step:9:1>) |
| [T005](<https://github.com/dennispayne/DotReticulum/blob/07f786f63078af48f0be9a5a3b7340f10d9104ee/tests/Compatibility/Claims/Cryptography.Tests.ps1#L27>) | Cryptographic communication &gt; decrypts the independent authenticated identity ciphertext | [Passed](<https://github.com/dennispayne/DotReticulum/actions/runs/51028420246/job/157547742188#step:6:1>) | [Passed](<https://github.com/dennispayne/DotReticulum/actions/runs/51028420246/job/157547742355#step:9:1>) | [Passed](<https://github.com/dennispayne/DotReticulum/actions/runs/51028420246/job/157547742310#step:9:1>) | [Passed](<https://github.com/dennispayne/DotReticulum/actions/runs/51028420246/job/157547742186#step:9:1>) |
| [T011](<https://github.com/dennispayne/DotReticulum/blob/07f786f63078af48f0be9a5a3b7340f10d9104ee/tests/Compatibility/Claims/Cryptography.Tests.ps1#L70>) | Cryptographic communication &gt; rejects changes to the encrypted file IV, ciphertext and authentication tag without plaintext | [Passed](<https://github.com/dennispayne/DotReticulum/actions/runs/51028420246/job/157547742188#step:6:1>) | [Passed](<https://github.com/dennispayne/DotReticulum/actions/runs/51028420246/job/157547742355#step:9:1>) | [Passed](<https://github.com/dennispayne/DotReticulum/actions/runs/51028420246/job/157547742310#step:9:1>) | [Passed](<https://github.com/dennispayne/DotReticulum/actions/runs/51028420246/job/157547742186#step:9:1>) |
| [T012](<https://github.com/dennispayne/DotReticulum/blob/07f786f63078af48f0be9a5a3b7340f10d9104ee/tests/Compatibility/Claims/Cryptography.Tests.ps1#L80>) | Cryptographic communication &gt; rejects decrypting the independent ciphertext with another private identity without plaintext | [Passed](<https://github.com/dennispayne/DotReticulum/actions/runs/51028420246/job/157547742188#step:6:1>) | [Passed](<https://github.com/dennispayne/DotReticulum/actions/runs/51028420246/job/157547742355#step:9:1>) | [Passed](<https://github.com/dennispayne/DotReticulum/actions/runs/51028420246/job/157547742310#step:9:1>) | [Passed](<https://github.com/dennispayne/DotReticulum/actions/runs/51028420246/job/157547742186#step:9:1>) |
| [T013](<https://github.com/dennispayne/DotReticulum/blob/07f786f63078af48f0be9a5a3b7340f10d9104ee/tests/Compatibility/Claims/Cryptography.Tests.ps1#L86>) | Cryptographic communication &gt; rejects truncated ephemeral keys, tokens and encrypted file tails without plaintext | [Passed](<https://github.com/dennispayne/DotReticulum/actions/runs/51028420246/job/157547742188#step:6:1>) | [Passed](<https://github.com/dennispayne/DotReticulum/actions/runs/51028420246/job/157547742355#step:9:1>) | [Passed](<https://github.com/dennispayne/DotReticulum/actions/runs/51028420246/job/157547742310#step:9:1>) | [Passed](<https://github.com/dennispayne/DotReticulum/actions/runs/51028420246/job/157547742186#step:9:1>) |
| [T014](<https://github.com/dennispayne/DotReticulum/blob/07f786f63078af48f0be9a5a3b7340f10d9104ee/tests/Compatibility/Claims/Cryptography.Tests.ps1#L94>) | Cryptographic communication &gt; encrypts for a public identity into a file the pinned reference can decrypt | [Passed](<https://github.com/dennispayne/DotReticulum/actions/runs/51028420246/job/157547742188#step:6:1>) | [Passed](<https://github.com/dennispayne/DotReticulum/actions/runs/51028420246/job/157547742355#step:9:1>) | [Passed](<https://github.com/dennispayne/DotReticulum/actions/runs/51028420246/job/157547742310#step:9:1>) | [Passed](<https://github.com/dennispayne/DotReticulum/actions/runs/51028420246/job/157547742186#step:9:1>) |
| [T015](<https://github.com/dennispayne/DotReticulum/blob/07f786f63078af48f0be9a5a3b7340f10d9104ee/tests/Compatibility/Claims/Cryptography.Tests.ps1#L107>) | Cryptographic communication &gt; refuses to create a signature when the identity contains only public keys | [Passed](<https://github.com/dennispayne/DotReticulum/actions/runs/51028420246/job/157547742188#step:6:1>) | [Passed](<https://github.com/dennispayne/DotReticulum/actions/runs/51028420246/job/157547742355#step:9:1>) | [Passed](<https://github.com/dennispayne/DotReticulum/actions/runs/51028420246/job/157547742310#step:9:1>) | [Passed](<https://github.com/dennispayne/DotReticulum/actions/runs/51028420246/job/157547742186#step:9:1>) |
| [T016](<https://github.com/dennispayne/DotReticulum/blob/07f786f63078af48f0be9a5a3b7340f10d9104ee/tests/Compatibility/Claims/Cryptography.Tests.ps1#L117>) | Cryptographic communication &gt; refuses to decrypt a file when the identity contains only public keys | [Passed](<https://github.com/dennispayne/DotReticulum/actions/runs/51028420246/job/157547742188#step:6:1>) | [Passed](<https://github.com/dennispayne/DotReticulum/actions/runs/51028420246/job/157547742355#step:9:1>) | [Passed](<https://github.com/dennispayne/DotReticulum/actions/runs/51028420246/job/157547742310#step:9:1>) | [Passed](<https://github.com/dennispayne/DotReticulum/actions/runs/51028420246/job/157547742186#step:9:1>) |

## C004: Unforgeable packet delivery confirmations

Citation: [README.md:54](<https://reticulum.network/manual/whatis.html#what-does-reticulum-offer>)

| Test | Behavior | Upstream | Linux | macOS | Windows |
| --- | --- | --- | --- | --- | --- |
| [T006](<https://github.com/dennispayne/DotReticulum/blob/07f786f63078af48f0be9a5a3b7340f10d9104ee/tests/Compatibility/Claims/DeliveryConfirmations.Tests.ps1#L12>) | Packet delivery confirmations with a fixed upstream peer &gt; confirms an upstream delivery proof and reports zero packet loss | [Passed](<https://github.com/dennispayne/DotReticulum/actions/runs/51028420246/job/157547742188#step:6:1>) | [Passed](<https://github.com/dennispayne/DotReticulum/actions/runs/51028420246/job/157547742355#step:9:1>) | [Passed](<https://github.com/dennispayne/DotReticulum/actions/runs/51028420246/job/157547742310#step:9:1>) | [Passed](<https://github.com/dennispayne/DotReticulum/actions/runs/51028420246/job/157547742186#step:9:1>) |
| [T007](<https://github.com/dennispayne/DotReticulum/blob/07f786f63078af48f0be9a5a3b7340f10d9104ee/tests/Compatibility/Claims/DeliveryConfirmations.Tests.ps1#L25>) | Packet delivery confirmations with a fixed upstream peer &gt; times out without a delivery proof and reports complete packet loss | [Passed](<https://github.com/dennispayne/DotReticulum/actions/runs/51028420246/job/157547742188#step:6:1>) | [Passed](<https://github.com/dennispayne/DotReticulum/actions/runs/51028420246/job/157547742355#step:9:1>) | [Passed](<https://github.com/dennispayne/DotReticulum/actions/runs/51028420246/job/157547742310#step:9:1>) | [Passed](<https://github.com/dennispayne/DotReticulum/actions/runs/51028420246/job/157547742186#step:9:1>) |
| [T050](<https://github.com/dennispayne/DotReticulum/blob/07f786f63078af48f0be9a5a3b7340f10d9104ee/tests/Compatibility/Claims/DeliveryConfirmations.Tests.ps1#L38>) | Packet delivery confirmations with a fixed upstream peer &gt; rejects a proof with a corrupted signature despite upstream packet receipt | [Passed](<https://github.com/dennispayne/DotReticulum/actions/runs/51028420246/job/157547742188#step:6:1>) | [Passed](<https://github.com/dennispayne/DotReticulum/actions/runs/51028420246/job/157547742355#step:9:1>) | [Passed](<https://github.com/dennispayne/DotReticulum/actions/runs/51028420246/job/157547742310#step:9:1>) | [Passed](<https://github.com/dennispayne/DotReticulum/actions/runs/51028420246/job/157547742186#step:9:1>) |
| [T051](<https://github.com/dennispayne/DotReticulum/blob/07f786f63078af48f0be9a5a3b7340f10d9104ee/tests/Compatibility/Claims/DeliveryConfirmations.Tests.ps1#L54>) | Packet delivery confirmations with a fixed upstream peer &gt; rejects a valid signature over a different packet hash | [Passed](<https://github.com/dennispayne/DotReticulum/actions/runs/51028420246/job/157547742188#step:6:1>) | [Passed](<https://github.com/dennispayne/DotReticulum/actions/runs/51028420246/job/157547742355#step:9:1>) | [Passed](<https://github.com/dennispayne/DotReticulum/actions/runs/51028420246/job/157547742310#step:9:1>) | [Passed](<https://github.com/dennispayne/DotReticulum/actions/runs/51028420246/job/157547742186#step:9:1>) |
| [T052](<https://github.com/dennispayne/DotReticulum/blob/07f786f63078af48f0be9a5a3b7340f10d9104ee/tests/Compatibility/Claims/DeliveryConfirmations.Tests.ps1#L70>) | Packet delivery confirmations with a fixed upstream peer &gt; rejects a truncated explicit delivery proof | [Passed](<https://github.com/dennispayne/DotReticulum/actions/runs/51028420246/job/157547742188#step:6:1>) | [Passed](<https://github.com/dennispayne/DotReticulum/actions/runs/51028420246/job/157547742355#step:9:1>) | [Passed](<https://github.com/dennispayne/DotReticulum/actions/runs/51028420246/job/157547742310#step:9:1>) | [Passed](<https://github.com/dennispayne/DotReticulum/actions/runs/51028420246/job/157547742186#step:9:1>) |

## C005: Authentication and virtual network segmentation on all supported interface types

Citation: [README.md:59](<https://reticulum.network/manual/whatis.html#what-does-reticulum-offer>)

| Test | Behavior | Upstream | Linux | macOS | Windows |
| --- | --- | --- | --- | --- | --- |
| [T037](<https://github.com/dennispayne/DotReticulum/blob/07f786f63078af48f0be9a5a3b7340f10d9104ee/tests/Compatibility/Claims/InterfaceAuthentication.Tests.ps1#L17>) | Authenticated TCP interfaces with a fixed upstream rncp peer &gt; isolates IFAC mismatch 'none' and transfers on a fresh matching connection | [Passed](<https://github.com/dennispayne/DotReticulum/actions/runs/51028420246/job/157547742188#step:6:1>) | [Passed](<https://github.com/dennispayne/DotReticulum/actions/runs/51028420246/job/157547742355#step:9:1>) | [Passed](<https://github.com/dennispayne/DotReticulum/actions/runs/51028420246/job/157547742310#step:9:1>) | [Passed](<https://github.com/dennispayne/DotReticulum/actions/runs/51028420246/job/157547742186#step:9:1>) |
| [T038](<https://github.com/dennispayne/DotReticulum/blob/07f786f63078af48f0be9a5a3b7340f10d9104ee/tests/Compatibility/Claims/InterfaceAuthentication.Tests.ps1#L17>) | Authenticated TCP interfaces with a fixed upstream rncp peer &gt; isolates IFAC mismatch 'network name' and transfers on a fresh matching connection | [Passed](<https://github.com/dennispayne/DotReticulum/actions/runs/51028420246/job/157547742188#step:6:1>) | [Passed](<https://github.com/dennispayne/DotReticulum/actions/runs/51028420246/job/157547742355#step:9:1>) | [Passed](<https://github.com/dennispayne/DotReticulum/actions/runs/51028420246/job/157547742310#step:9:1>) | [Passed](<https://github.com/dennispayne/DotReticulum/actions/runs/51028420246/job/157547742186#step:9:1>) |
| [T039](<https://github.com/dennispayne/DotReticulum/blob/07f786f63078af48f0be9a5a3b7340f10d9104ee/tests/Compatibility/Claims/InterfaceAuthentication.Tests.ps1#L17>) | Authenticated TCP interfaces with a fixed upstream rncp peer &gt; isolates IFAC mismatch 'passphrase' and transfers on a fresh matching connection | [Passed](<https://github.com/dennispayne/DotReticulum/actions/runs/51028420246/job/157547742188#step:6:1>) | [Passed](<https://github.com/dennispayne/DotReticulum/actions/runs/51028420246/job/157547742355#step:9:1>) | [Passed](<https://github.com/dennispayne/DotReticulum/actions/runs/51028420246/job/157547742310#step:9:1>) | [Passed](<https://github.com/dennispayne/DotReticulum/actions/runs/51028420246/job/157547742186#step:9:1>) |

## C006: Reliable and efficient transfer of arbitrary amounts of data

Citation: [README.md:63](<https://reticulum.network/manual/whatis.html#what-does-reticulum-offer>)

| Test | Behavior | Upstream | Linux | macOS | Windows |
| --- | --- | --- | --- | --- | --- |
| [T031](<https://github.com/dennispayne/DotReticulum/blob/07f786f63078af48f0be9a5a3b7340f10d9104ee/tests/Compatibility/Claims/Resources.Tests.ps1#L19>) | Bulk files and resources with a fixed upstream rncp peer &gt; persists exact multi\-megabyte upload bytes \(compressible=False\) | [Passed](<https://github.com/dennispayne/DotReticulum/actions/runs/51028420246/job/157547742188#step:6:1>) | [Passed](<https://github.com/dennispayne/DotReticulum/actions/runs/51028420246/job/157547742355#step:9:1>) | [Passed](<https://github.com/dennispayne/DotReticulum/actions/runs/51028420246/job/157547742310#step:9:1>) | [Passed](<https://github.com/dennispayne/DotReticulum/actions/runs/51028420246/job/157547742186#step:9:1>) |
| [T033](<https://github.com/dennispayne/DotReticulum/blob/07f786f63078af48f0be9a5a3b7340f10d9104ee/tests/Compatibility/Claims/Resources.Tests.ps1#L19>) | Bulk files and resources with a fixed upstream rncp peer &gt; persists exact multi\-megabyte receive bytes \(compressible=False\) | [Passed](<https://github.com/dennispayne/DotReticulum/actions/runs/51028420246/job/157547742188#step:6:1>) | [Passed](<https://github.com/dennispayne/DotReticulum/actions/runs/51028420246/job/157547742355#step:9:1>) | [Passed](<https://github.com/dennispayne/DotReticulum/actions/runs/51028420246/job/157547742310#step:9:1>) | [Passed](<https://github.com/dennispayne/DotReticulum/actions/runs/51028420246/job/157547742186#step:9:1>) |

## C007: Fully self\-configuring multi\-hop routing over heterogeneous carriers

Citation: [README.md:40](<https://reticulum.network/manual/whatis.html#what-does-reticulum-offer>)

| Test | Behavior | Upstream | Linux | macOS | Windows |
| --- | --- | --- | --- | --- | --- |
| [T055](<https://github.com/dennispayne/DotReticulum/blob/07f786f63078af48f0be9a5a3b7340f10d9104ee/tests/Compatibility/Claims/Routing.Tests.ps1#L19>) | Self\-configuring UDP\-to\-TCP routing through a fixed upstream transport &gt; persists exact upload bytes through a two\-hop heterogeneous path without static routes | [Passed](<https://github.com/dennispayne/DotReticulum/actions/runs/51028420246/job/157547742188#step:6:1>) | [Passed](<https://github.com/dennispayne/DotReticulum/actions/runs/51028420246/job/157547742355#step:9:1>) | [Passed](<https://github.com/dennispayne/DotReticulum/actions/runs/51028420246/job/157547742310#step:9:1>) | [Passed](<https://github.com/dennispayne/DotReticulum/actions/runs/51028420246/job/157547742186#step:9:1>) |
| [T056](<https://github.com/dennispayne/DotReticulum/blob/07f786f63078af48f0be9a5a3b7340f10d9104ee/tests/Compatibility/Claims/Routing.Tests.ps1#L19>) | Self\-configuring UDP\-to\-TCP routing through a fixed upstream transport &gt; persists exact receive bytes through a two\-hop heterogeneous path without static routes | [Passed](<https://github.com/dennispayne/DotReticulum/actions/runs/51028420246/job/157547742188#step:6:1>) | [Passed](<https://github.com/dennispayne/DotReticulum/actions/runs/51028420246/job/157547742355#step:9:1>) | [Passed](<https://github.com/dennispayne/DotReticulum/actions/runs/51028420246/job/157547742310#step:9:1>) | [Passed](<https://github.com/dennispayne/DotReticulum/actions/runs/51028420246/job/157547742186#step:9:1>) |

## C008: Lightweight, flexible and expandable Request/Response mechanism

Citation: [README.md:67](<https://reticulum.network/manual/whatis.html#what-does-reticulum-offer>)

| Test | Behavior | Upstream | Linux | macOS | Windows |
| --- | --- | --- | --- | --- | --- |
| [T053](<https://github.com/dennispayne/DotReticulum/blob/07f786f63078af48f0be9a5a3b7340f10d9104ee/tests/Compatibility/Claims/Requests.Tests.ps1#L45>) | Authenticated management requests to a fixed upstream transport &gt; receives interface status through an authenticated link request and response | [Passed](<https://github.com/dennispayne/DotReticulum/actions/runs/51028420246/job/157547742188#step:6:1>) | [Passed](<https://github.com/dennispayne/DotReticulum/actions/runs/51028420246/job/157547742355#step:9:1>) | [Passed](<https://github.com/dennispayne/DotReticulum/actions/runs/51028420246/job/157547742310#step:9:1>) | [Passed](<https://github.com/dennispayne/DotReticulum/actions/runs/51028420246/job/157547742186#step:9:1>) |
| [T058](<https://github.com/dennispayne/DotReticulum/blob/07f786f63078af48f0be9a5a3b7340f10d9104ee/tests/Compatibility/Claims/Requests.Tests.ps1#L83>) | Authenticated management requests to a fixed upstream transport &gt; receives an intact nested management response exceeding the negotiated packet payload | [Passed](<https://github.com/dennispayne/DotReticulum/actions/runs/51028420246/job/157547742188#step:6:1>) | [Passed](<https://github.com/dennispayne/DotReticulum/actions/runs/51028420246/job/157547742355#step:9:1>) | [Passed](<https://github.com/dennispayne/DotReticulum/actions/runs/51028420246/job/157547742310#step:9:1>) | [Passed](<https://github.com/dennispayne/DotReticulum/actions/runs/51028420246/job/157547742186#step:9:1>) |
| [T059](<https://github.com/dennispayne/DotReticulum/blob/07f786f63078af48f0be9a5a3b7340f10d9104ee/tests/Compatibility/Claims/Requests.Tests.ps1#L12>) | Application request and response resources through an authorized executable consumer &gt; persists large request input and returns exact command output beyond the negotiated packet payload | [Passed](<https://github.com/dennispayne/DotReticulum/actions/runs/51028420246/job/157547742188#step:6:1>) | [Passed](<https://github.com/dennispayne/DotReticulum/actions/runs/51028420246/job/157547742355#step:9:1>) | [Passed](<https://github.com/dennispayne/DotReticulum/actions/runs/51028420246/job/157547742310#step:9:1>) | [Passed](<https://github.com/dennispayne/DotReticulum/actions/runs/51028420246/job/157547742186#step:9:1>) |

## C009: Reliable sequential delivery with Channel and Buffer mechanisms

Citation: [README.md:71](<https://reticulum.network/manual/whatis.html#what-does-reticulum-offer>)

| Test | Behavior | Upstream | Linux | macOS | Windows |
| --- | --- | --- | --- | --- | --- |
| [T057](<https://github.com/dennispayne/DotReticulum/blob/07f786f63078af48f0be9a5a3b7340f10d9104ee/tests/Compatibility/Claims/Channel.Tests.ps1#L14>) | Channel stream delivery through actual executable consumers &gt; persists exact ordered stream bytes in both directions with upstream Channel and Buffer message codecs | [Passed](<https://github.com/dennispayne/DotReticulum/actions/runs/51028420246/job/157547742188#step:6:1>) | [Passed](<https://github.com/dennispayne/DotReticulum/actions/runs/51028420246/job/157547742355#step:9:1>) | [Passed](<https://github.com/dennispayne/DotReticulum/actions/runs/51028420246/job/157547742310#step:9:1>) | [Passed](<https://github.com/dennispayne/DotReticulum/actions/runs/51028420246/job/157547742186#step:9:1>) |

## C010: With the \`\`rnid\`\` utility, you can generate, manage and view Reticulum Identities.

Citation: [docs/source/using.rst:386](<https://reticulum.network/manual/using.html#the-rnid-utility>)

| Test | Behavior | Upstream | Linux | macOS | Windows |
| --- | --- | --- | --- | --- | --- |
| [T017](<https://github.com/dennispayne/DotReticulum/blob/07f786f63078af48f0be9a5a3b7340f10d9104ee/tests/Compatibility/Claims/Identity.Tests.ps1#L15>) | Identity generation and management &gt; persists a generated identity that another process reloads and the reference verifies | [Passed](<https://github.com/dennispayne/DotReticulum/actions/runs/51028420246/job/157547742188#step:6:1>) | [Passed](<https://github.com/dennispayne/DotReticulum/actions/runs/51028420246/job/157547742355#step:9:1>) | [Passed](<https://github.com/dennispayne/DotReticulum/actions/runs/51028420246/job/157547742310#step:9:1>) | [Passed](<https://github.com/dennispayne/DotReticulum/actions/runs/51028420246/job/157547742186#step:9:1>) |
| [T018](<https://github.com/dennispayne/DotReticulum/blob/07f786f63078af48f0be9a5a3b7340f10d9104ee/tests/Compatibility/Claims/Identity.Tests.ps1#L30>) | Identity generation and management &gt; refuses to replace an existing identity while generating a new one | [Passed](<https://github.com/dennispayne/DotReticulum/actions/runs/51028420246/job/157547742188#step:6:1>) | [Passed](<https://github.com/dennispayne/DotReticulum/actions/runs/51028420246/job/157547742355#step:9:1>) | [Passed](<https://github.com/dennispayne/DotReticulum/actions/runs/51028420246/job/157547742310#step:9:1>) | [Passed](<https://github.com/dennispayne/DotReticulum/actions/runs/51028420246/job/157547742186#step:9:1>) |

## C011: import Reticulum identity in hex, base32 or base64 format

Citation: [docs/source/using.rst:459](<https://reticulum.network/manual/using.html#the-rnid-utility>)

| Test | Behavior | Upstream | Linux | macOS | Windows |
| --- | --- | --- | --- | --- | --- |
| [T020](<https://github.com/dennispayne/DotReticulum/blob/07f786f63078af48f0be9a5a3b7340f10d9104ee/tests/Compatibility/Claims/Identity.Tests.ps1#L54>) | Identity generation and management &gt; imports the independent public identity in hex, base32 and URL\-safe base64 formats | [Passed](<https://github.com/dennispayne/DotReticulum/actions/runs/51028420246/job/157547742188#step:6:1>) | [Passed](<https://github.com/dennispayne/DotReticulum/actions/runs/51028420246/job/157547742355#step:9:1>) | [Passed](<https://github.com/dennispayne/DotReticulum/actions/runs/51028420246/job/157547742310#step:9:1>) | [Passed](<https://github.com/dennispayne/DotReticulum/actions/runs/51028420246/job/157547742186#step:9:1>) |
| [T021](<https://github.com/dennispayne/DotReticulum/blob/07f786f63078af48f0be9a5a3b7340f10d9104ee/tests/Compatibility/Claims/Identity.Tests.ps1#L63>) | Identity generation and management &gt; imports private identities from file, base32 and URL\-safe base64 without changing the saved keys | [Passed](<https://github.com/dennispayne/DotReticulum/actions/runs/51028420246/job/157547742188#step:6:1>) | [Passed](<https://github.com/dennispayne/DotReticulum/actions/runs/51028420246/job/157547742355#step:9:1>) | [Passed](<https://github.com/dennispayne/DotReticulum/actions/runs/51028420246/job/157547742310#step:9:1>) | [Passed](<https://github.com/dennispayne/DotReticulum/actions/runs/51028420246/job/157547742186#step:9:1>) |
| [T022](<https://github.com/dennispayne/DotReticulum/blob/07f786f63078af48f0be9a5a3b7340f10d9104ee/tests/Compatibility/Claims/Identity.Tests.ps1#L81>) | Identity generation and management &gt; rejects malformed or short identity imports without creating key files | [Passed](<https://github.com/dennispayne/DotReticulum/actions/runs/51028420246/job/157547742188#step:6:1>) | [Passed](<https://github.com/dennispayne/DotReticulum/actions/runs/51028420246/job/157547742355#step:9:1>) | [Passed](<https://github.com/dennispayne/DotReticulum/actions/runs/51028420246/job/157547742310#step:9:1>) | [Passed](<https://github.com/dennispayne/DotReticulum/actions/runs/51028420246/job/157547742186#step:9:1>) |

## C012: Saves the public identity to a file.

Citation: [RNS/Identity.py:675](<https://reticulum.network/manual/reference.html#RNS.Identity.pub_to_file>)

| Test | Behavior | Upstream | Linux | macOS | Windows |
| --- | --- | --- | --- | --- | --- |
| [T019](<https://github.com/dennispayne/DotReticulum/blob/07f786f63078af48f0be9a5a3b7340f10d9104ee/tests/Compatibility/Claims/Identity.Tests.ps1#L40>) | Identity generation and management &gt; exports only public keys to the public file format and reloads the same identity | [Passed](<https://github.com/dennispayne/DotReticulum/actions/runs/51028420246/job/157547742188#step:6:1>) | [Passed](<https://github.com/dennispayne/DotReticulum/actions/runs/51028420246/job/157547742355#step:9:1>) | [Passed](<https://github.com/dennispayne/DotReticulum/actions/runs/51028420246/job/157547742310#step:9:1>) | [Passed](<https://github.com/dennispayne/DotReticulum/actions/runs/51028420246/job/157547742186#step:9:1>) |

## C013: Validates the signature of a signed message.

Citation: [RNS/Identity.py:930](<https://reticulum.network/manual/reference.html#RNS.Identity.validate>)

| Test | Behavior | Upstream | Linux | macOS | Windows |
| --- | --- | --- | --- | --- | --- |
| [T008](<https://github.com/dennispayne/DotReticulum/blob/07f786f63078af48f0be9a5a3b7340f10d9104ee/tests/Compatibility/Claims/Cryptography.Tests.ps1#L38>) | Cryptographic communication &gt; validates independent canonical and raw Ed25519 signatures using only the public identity | [Passed](<https://github.com/dennispayne/DotReticulum/actions/runs/51028420246/job/157547742188#step:6:1>) | [Passed](<https://github.com/dennispayne/DotReticulum/actions/runs/51028420246/job/157547742355#step:9:1>) | [Passed](<https://github.com/dennispayne/DotReticulum/actions/runs/51028420246/job/157547742310#step:9:1>) | [Passed](<https://github.com/dennispayne/DotReticulum/actions/runs/51028420246/job/157547742186#step:9:1>) |
| [T009](<https://github.com/dennispayne/DotReticulum/blob/07f786f63078af48f0be9a5a3b7340f10d9104ee/tests/Compatibility/Claims/Cryptography.Tests.ps1#L48>) | Cryptographic communication &gt; rejects a modified independent signature without modifying the signed file | [Passed](<https://github.com/dennispayne/DotReticulum/actions/runs/51028420246/job/157547742188#step:6:1>) | [Passed](<https://github.com/dennispayne/DotReticulum/actions/runs/51028420246/job/157547742355#step:9:1>) | [Passed](<https://github.com/dennispayne/DotReticulum/actions/runs/51028420246/job/157547742310#step:9:1>) | [Passed](<https://github.com/dennispayne/DotReticulum/actions/runs/51028420246/job/157547742186#step:9:1>) |
| [T010](<https://github.com/dennispayne/DotReticulum/blob/07f786f63078af48f0be9a5a3b7340f10d9104ee/tests/Compatibility/Claims/Cryptography.Tests.ps1#L59>) | Cryptographic communication &gt; rejects an independently signed message changed after signing | [Passed](<https://github.com/dennispayne/DotReticulum/actions/runs/51028420246/job/157547742188#step:6:1>) | [Passed](<https://github.com/dennispayne/DotReticulum/actions/runs/51028420246/job/157547742355#step:9:1>) | [Passed](<https://github.com/dennispayne/DotReticulum/actions/runs/51028420246/job/157547742310#step:9:1>) | [Passed](<https://github.com/dennispayne/DotReticulum/actions/runs/51028420246/job/157547742186#step:9:1>) |

## C020: Resources can auto\-compress data

Citation: [docs/source/understanding.rst:421](<https://reticulum.network/manual/understanding.html#resources>)

| Test | Behavior | Upstream | Linux | macOS | Windows |
| --- | --- | --- | --- | --- | --- |
| [T030](<https://github.com/dennispayne/DotReticulum/blob/07f786f63078af48f0be9a5a3b7340f10d9104ee/tests/Compatibility/Claims/Resources.Tests.ps1#L19>) | Bulk files and resources with a fixed upstream rncp peer &gt; persists exact multi\-megabyte upload bytes \(compressible=True\) | [Passed](<https://github.com/dennispayne/DotReticulum/actions/runs/51028420246/job/157547742188#step:6:1>) | [Passed](<https://github.com/dennispayne/DotReticulum/actions/runs/51028420246/job/157547742355#step:9:1>) | [Passed](<https://github.com/dennispayne/DotReticulum/actions/runs/51028420246/job/157547742310#step:9:1>) | [Passed](<https://github.com/dennispayne/DotReticulum/actions/runs/51028420246/job/157547742186#step:9:1>) |
| [T032](<https://github.com/dennispayne/DotReticulum/blob/07f786f63078af48f0be9a5a3b7340f10d9104ee/tests/Compatibility/Claims/Resources.Tests.ps1#L19>) | Bulk files and resources with a fixed upstream rncp peer &gt; persists exact multi\-megabyte receive bytes \(compressible=True\) | [Passed](<https://github.com/dennispayne/DotReticulum/actions/runs/51028420246/job/157547742188#step:6:1>) | [Passed](<https://github.com/dennispayne/DotReticulum/actions/runs/51028420246/job/157547742355#step:9:1>) | [Passed](<https://github.com/dennispayne/DotReticulum/actions/runs/51028420246/job/157547742310#step:9:1>) | [Passed](<https://github.com/dennispayne/DotReticulum/actions/runs/51028420246/job/157547742186#step:9:1>) |

## C021: Run rncp on the receiving system, specifying which identities are allowed to send files:

Citation: [docs/source/using.rst:622](<https://reticulum.network/manual/using.html#the-rncp-utility>)

| Test | Behavior | Upstream | Linux | macOS | Windows |
| --- | --- | --- | --- | --- | --- |
| [T035](<https://github.com/dennispayne/DotReticulum/blob/07f786f63078af48f0be9a5a3b7340f10d9104ee/tests/Compatibility/Claims/Resources.Tests.ps1#L100>) | Bulk files and resources with a fixed upstream rncp peer &gt; rejects an unauthorized candidate identity without writing a file then accepts a fresh authorized connection | [Passed](<https://github.com/dennispayne/DotReticulum/actions/runs/51028420246/job/157547742188#step:6:1>) | [Passed](<https://github.com/dennispayne/DotReticulum/actions/runs/51028420246/job/157547742355#step:9:1>) | [Passed](<https://github.com/dennispayne/DotReticulum/actions/runs/51028420246/job/157547742310#step:9:1>) | [Passed](<https://github.com/dennispayne/DotReticulum/actions/runs/51028420246/job/157547742186#step:9:1>) |

## C022: allow authenticated clients to fetch files

Citation: [docs/source/using.rst:676](<https://reticulum.network/manual/using.html#the-rncp-utility>)

| Test | Behavior | Upstream | Linux | macOS | Windows |
| --- | --- | --- | --- | --- | --- |
| [T034](<https://github.com/dennispayne/DotReticulum/blob/07f786f63078af48f0be9a5a3b7340f10d9104ee/tests/Compatibility/Claims/Resources.Tests.ps1#L70>) | Bulk files and resources with a fixed upstream rncp peer &gt; fetches both compressible and incompressible multi\-megabyte files from the same authorized upstream listener | [Passed](<https://github.com/dennispayne/DotReticulum/actions/runs/51028420246/job/157547742188#step:6:1>) | [Passed](<https://github.com/dennispayne/DotReticulum/actions/runs/51028420246/job/157547742355#step:9:1>) | [Passed](<https://github.com/dennispayne/DotReticulum/actions/runs/51028420246/job/157547742310#step:9:1>) | [Passed](<https://github.com/dennispayne/DotReticulum/actions/runs/51028420246/job/157547742186#step:9:1>) |
| [T036](<https://github.com/dennispayne/DotReticulum/blob/07f786f63078af48f0be9a5a3b7340f10d9104ee/tests/Compatibility/Claims/Resources.Tests.ps1#L133>) | Bulk files and resources with a fixed upstream rncp peer &gt; reports an absent upstream file without writing a file and recovers with a valid fetch on a fresh link | [Passed](<https://github.com/dennispayne/DotReticulum/actions/runs/51028420246/job/157547742188#step:6:1>) | [Passed](<https://github.com/dennispayne/DotReticulum/actions/runs/51028420246/job/157547742355#step:9:1>) | [Passed](<https://github.com/dennispayne/DotReticulum/actions/runs/51028420246/job/157547742310#step:9:1>) | [Passed](<https://github.com/dennispayne/DotReticulum/actions/runs/51028420246/job/157547742186#step:9:1>) |

## C030: When using \`\`\-R\`\` to query a remote transport instance, you must also specify \`\`\-i\`\` with the path to a management identity file that is authorized for remote management on the target system.

Citation: [docs/source/using.rst:381](<https://reticulum.network/manual/using.html#the-rnstatus-utility>)

| Test | Behavior | Upstream | Linux | macOS | Windows |
| --- | --- | --- | --- | --- | --- |
| [T054](<https://github.com/dennispayne/DotReticulum/blob/07f786f63078af48f0be9a5a3b7340f10d9104ee/tests/Compatibility/Claims/Requests.Tests.ps1#L66>) | Authenticated management requests to a fixed upstream transport &gt; denies a management query from an identity not authorized by the upstream transport | [Passed](<https://github.com/dennispayne/DotReticulum/actions/runs/51028420246/job/157547742188#step:6:1>) | [Passed](<https://github.com/dennispayne/DotReticulum/actions/runs/51028420246/job/157547742355#step:9:1>) | [Passed](<https://github.com/dennispayne/DotReticulum/actions/runs/51028420246/job/157547742310#step:9:1>) | [Passed](<https://github.com/dennispayne/DotReticulum/actions/runs/51028420246/job/157547742186#step:9:1>) |

## Result provenance

- [Compatibility / Upstream](<https://github.com/dennispayne/DotReticulum/actions/runs/51028420246/job/157547742188>) — run 51028420246, attempt 1
- [Reference retrieval \(linux\-x64\)](<https://github.com/dennispayne/DotReticulum/actions/runs/51028420246/job/157546269759>) — run 51028420246, attempt 1
- [Reference retrieval \(osx\-arm64\)](<https://github.com/dennispayne/DotReticulum/actions/runs/51028420246/job/157546269746>) — run 51028420246, attempt 1
- [Reference retrieval \(win\-x64\)](<https://github.com/dennispayne/DotReticulum/actions/runs/51028420246/job/157546269983>) — run 51028420246, attempt 1
- [Compatibility \(linux\-x64\)](<https://github.com/dennispayne/DotReticulum/actions/runs/51028420246/job/157547742355>) — run 51028420246, attempt 1
- [Compatibility \(osx\-arm64\)](<https://github.com/dennispayne/DotReticulum/actions/runs/51028420246/job/157547742310>) — run 51028420246, attempt 1
- [Compatibility \(win\-x64\)](<https://github.com/dennispayne/DotReticulum/actions/runs/51028420246/job/157547742186>) — run 51028420246, attempt 1


