"""Execute upstream local_hops_delta outbound handling (Transport._outbound/should_apply_delta/mangle_hops) at the verified pin."""
import hashlib
import json
import os
from pathlib import Path
import sys
from types import SimpleNamespace
from unittest.mock import patch

sys.path.insert(0, str(Path("tests") / "Interop"))
from reference_environment import verify_reference, PINNED_RNS_SHA
verify_reference()
import RNS
from RNS.Transport import Transport, IDX_PT_RVCD_IF, IDX_PT_HOPS, IDX_PT_NEXT_HOP, IDX_PT_TIMESTAMP
from RNS.Interfaces.Interface import Interface

# Test-only key material (not a secret): X25519 private bytes then Ed25519 seed, as in Identity.from_bytes.
TRANSPORT_PRIVATE = bytes(range(64))
DESTINATION_PRIVATE = bytes(range(64, 128))
NEXT_HOP = bytes([0x22]) * 16
FOREIGN_TRANSPORT = bytes([0x33]) * 16

destination_identity = RNS.Identity.from_bytes(DESTINATION_PRIVATE)
destination_hash = RNS.Destination.hash(destination_identity, "dotreticulum", "hopsdelta")
Transport.identity = RNS.Identity.from_bytes(TRANSPORT_PRIVATE)
types = {"single": RNS.Destination.SINGLE, "group": RNS.Destination.GROUP,
         "plain": RNS.Destination.PLAIN, "link": RNS.Destination.LINK}


def raw(flags, hops=0, transport=None, context=0, payload=b"hops-delta-oracle"):
    return bytes([flags, hops]) + (transport or b"") + destination_hash + bytes([context]) + payload


def interface(**extra):
    iface = SimpleNamespace(OUT=True, online=True, mode=Interface.MODE_FULL, bitrate=None,
                            sent_announce=lambda size: None, sent_path_request=lambda size: None)
    for key, value in extra.items():
        setattr(iface, key, value)
    return iface


def run(name, packet_raw, destination_type, delta=5, path_hops=None, iface_kind="plain", shared_client=False):
    iface = interface(is_local_shared_instance=True) if iface_kind == "shared-instance" else interface()
    flags = packet_raw[0]
    packet = SimpleNamespace(raw=packet_raw, flags=flags, hops=packet_raw[1], header_type=(flags & 0b01000000) >> 6,
                             packet_type=flags & 0b00000011, destination=SimpleNamespace(type=types[destination_type], status=RNS.Link.ACTIVE, attached_interface=iface),
                             destination_hash=destination_hash, context=packet_raw[-len(b"hops-delta-oracle") - 1],
                             create_receipt=False, attached_interface=iface if destination_type == "link" else None, packet_hash=hashlib.sha256(packet_raw).digest(),
                             is_outbound_pr=False)
    path_table = {}
    if path_hops is not None:
        entry = [None] * 7
        entry[IDX_PT_TIMESTAMP], entry[IDX_PT_NEXT_HOP], entry[IDX_PT_HOPS], entry[IDX_PT_RVCD_IF] = 0, NEXT_HOP, path_hops, iface
        path_table[destination_hash] = entry
    transmitted = []
    with patch.object(Transport, "owner", SimpleNamespace(is_connected_to_shared_instance=shared_client), create=True), \
         patch.object(Transport, "local_hops_delta", delta), \
         patch.object(Transport, "interfaces", [iface]), \
         patch.object(Transport, "local_client_interfaces", [iface] if iface_kind == "local-client" else []), \
         patch.object(Transport, "path_table", path_table), \
         patch.object(Transport, "destinations_map", {destination_hash: object()}), \
         patch.object(Transport, "add_packet_hash", lambda packet_hash: None), \
         patch.object(RNS.Reticulum, "get_instance", lambda: SimpleNamespace(shared_instance_interface=None)), \
         patch.object(Transport, "transmit", lambda target, data: transmitted.append(bytes(data))):
        Transport._outbound(packet)
        applies = Transport.should_apply_delta(packet, iface)
    return dict(name=name, delta=delta, destinationType=destination_type, pathHops=path_hops, interfaceKind=iface_kind,
                sharedClient=shared_client, shouldApplyDelta=applies, input=packet_raw.hex(),
                transmitted=[item.hex() for item in transmitted])


cases = [
    run("direct-single", raw(0x00), "single", path_hops=1),
    run("transport-insert-single", raw(0x00), "single", path_hops=3),
    run("broadcast-single", raw(0x00), "single"),
    run("broadcast-link", raw(0x0C), "link"),
    run("broadcast-link-request", raw(0x02), "single"),
    run("announce-header1-insert", raw(0x01), "single"),
    run("announce-header1-context-flag-insert", raw(0x21), "single"),
    run("announce-header2-mangle", raw(0x51, transport=FOREIGN_TRANSPORT), "single"),
    run("excluded-plain", raw(0x08), "plain"),
    run("excluded-group", raw(0x04), "group"),
    run("excluded-nonzero-hops", raw(0x00, hops=1), "single"),
    run("excluded-local-client", raw(0x00), "single", iface_kind="local-client"),
    run("excluded-shared-instance-interface", raw(0x00), "single", iface_kind="shared-instance"),
    run("excluded-shared-client", raw(0x00), "single", shared_client=True),
    run("excluded-delta-zero", raw(0x00), "single", delta=0),
]

path = Path(os.environ["DOTRETICULUM_UPSTREAM"]) / "RNS" / "Transport.py"
output = Path("tests") / "DotReticulum.Transport.Tests" / "Fixtures" / "hops-delta-vectors.json"
output.write_text(json.dumps(dict(pinned=PINNED_RNS_SHA, version=RNS.__version__, module=str(Path(RNS.__file__).resolve()),
    sourceSha256=hashlib.sha256(path.read_bytes()).hexdigest(),
    method="Direct unmodified Transport._outbound, should_apply_delta and mangle_hops with stub packets/interfaces; "
           "Transport.transmit captured, add_packet_hash and Reticulum.get_instance stubbed, owner/path_table/interfaces/local_client_interfaces patched",
    transportPrivateKey=TRANSPORT_PRIVATE.hex(), transportHash=Transport.identity.hash.hex(),
    destinationPrivateKey=DESTINATION_PRIVATE.hex(), destinationHash=destination_hash.hex(), nextHop=NEXT_HOP.hex(),
    cases=cases), indent=2) + "\n", encoding="utf-8")
print(f"Wrote {output}: {len(cases)} cases")
