"""Execute pinned upstream packet and ingress APIs for path-request boundaries."""
from collections import deque
import hashlib
import json
import os
from pathlib import Path
from queue import Empty
import sys
from types import SimpleNamespace

sys.path.insert(0, str(Path("tests") / "Interop"))
from reference_environment import verify_reference, PINNED_RNS_SHA
verify_reference()
import RNS
from RNS.Interfaces.Interface import Interface
from RNS.Transport import InboundQueues

transport = RNS.Transport
destination = SimpleNamespace(type=RNS.Destination.PLAIN, hash=bytes.fromhex(
    "6b9f66014d9853faab220fba47d02761"), encrypt=lambda data: data)
transport.ready = True
transport.identity = object()
transport.owner = SimpleNamespace(is_connected_to_shared_instance=False)
transport.pr_destination_hash = destination.hash
transport.USE_INBOUND_QUEUE = True
cases = []
for length in (15, 16, 17, 48, 49):
    transport.packet_hashlist = set()
    transport.packet_hashlist_prev = set()
    transport.discovery_pr_tags = set()
    transport.discovery_pr_tags_prev = set()
    transport.inflight_path_requests = {}
    transport.inbound_queues = InboundQueues((8, 8, 8, 8), hw_mark=1)
    iface = Interface.__new__(Interface)
    iface.ifac_size = 0
    iface.HW_MTU = RNS.Reticulum.MTU
    iface.protocol_violations = 0
    iface.prxc = 0
    iface.prxb = 0
    iface.ip_freq_deque = deque(maxlen=48)
    iface.ingress_control = False
    iface.parent_interface = None
    packet = RNS.Packet(destination, bytes(range(length)))
    packet.pack()
    transport.preprocess_inbound(packet.raw, iface)
    try:
        queued = transport.inbound_queues.get(block=False)
    except Empty:
        queued = None
    tags = sorted(tag.hex() for tag in transport.discovery_pr_tags)
    first_violations = iface.protocol_violations
    if length == 49:
        transport.preprocess_inbound(packet.raw, iface)
        try:
            duplicate_queued = transport.inbound_queues.get(block=False) is not None
        except Empty:
            duplicate_queued = False
    else:
        duplicate_queued = None
    cases.append(dict(length=length, violations=first_violations,
        queued=queued is not None, uniqueTags=tags,
        violationsAfterDuplicate=iface.protocol_violations, duplicateQueued=duplicate_queued))

source = Path(os.environ["DOTRETICULUM_UPSTREAM"]) / "RNS" / "Transport.py"
output = Path("tests") / "DotReticulum.Transport.Tests" / "Fixtures" / "PathRequestIngress-vectors.json"
output.write_text(json.dumps(dict(pinned=PINNED_RNS_SHA, version=RNS.__version__,
    transportSha256=hashlib.sha256(source.read_bytes()).hexdigest(),
    method="RNS.Packet.pack and Transport.preprocess_inbound with actual Interface counters and actual InboundQueues (explicit hw_mark=1 to bypass missing upstream default constant); isolated interface, ingress limiting disabled; 49-byte input repeated",
    cases=cases), indent=2) + "\n", encoding="utf-8")
print(f"Wrote {output}: {len(cases)} cases, imported {RNS.__file__}")
