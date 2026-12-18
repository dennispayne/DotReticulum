"""Probe verified upstream UDP ingress locally; no daemon or external network is used.

The real UDP receiver calls Transport.inbound synchronously. A minimal owner supplies
interface defaults, and inbound queueing is disabled so callback results are
observable before the adapter signals completion. Packet.MTU is explicitly raised
only when constructing oversized input, not when receiving it.
"""
import hashlib
import json
import os
from pathlib import Path
import queue
import socket
import sys
from types import SimpleNamespace

sys.dont_write_bytecode = True
from reference_environment import verify_reference

reference_revision = verify_reference()
import RNS
from RNS.Interfaces.UDPInterface import UDPInterface

RNS.loglevel = RNS.LOG_ERROR
reference_errors = []
RNS.logdest = RNS.LOG_CALLBACK
RNS.logcall = reference_errors.append
owner = RNS.Reticulum.__new__(RNS.Reticulum)
for name in (
    "ic_max_held_announces", "ic_burst_hold", "ic_burst_freq_new", "ic_burst_freq",
    "ic_pr_burst_freq_new", "ic_pr_burst_freq", "ic_new_time", "ic_burst_penalty",
    "ic_held_release_interval", "ec_pr_freq", "egress_control",
):
    setattr(owner, "_Reticulum__" + name, None)
RNS.Reticulum.get_instance = staticmethod(lambda: owner)
RNS.Reticulum._Reticulum__transport_enabled = False
RNS.Transport.owner = SimpleNamespace(is_connected_to_shared_instance=False)
RNS.Transport.identity = RNS.Identity()
RNS.Transport.ready = True
RNS.Transport.USE_INBOUND_QUEUE = False

completed = queue.Queue()


class UdpOwner:
    @staticmethod
    def inbound(data, interface):
        try:
            RNS.Transport.inbound(data, interface)
        finally:
            completed.put(len(data))


interface = UDPInterface(UdpOwner(), {
    "name": "local-ingress-probe", "listen_ip": "127.0.0.1", "listen_port": 0,
})
configuration_owner = SimpleNamespace(is_connected_to_shared_instance=False,
                                      _default_gravity=lambda: 0,
                                      ifac_salt=RNS.Reticulum.IFAC_SALT)
RNS.Reticulum._add_interface(configuration_owner, interface)
delivered = []
plain = RNS.Destination(None, RNS.Destination.IN, RNS.Destination.PLAIN, "ingressprobe", "data")
plain.set_packet_callback(lambda data, packet: delivered.append(bytes(data)))
announce_destination = RNS.Destination(RNS.Identity(), RNS.Destination.IN, RNS.Destination.SINGLE,
                                       "ingressprobe", "announce")


def build_data(length):
    payload = bytes([length % 251]) * (length - 19)
    packet = RNS.Packet(plain, payload)
    packet.MTU = length
    packet.pack()
    return bytes(packet.raw), payload


def build_announce(length):
    packet = announce_destination.announce(app_data=bytes(length - 19 - 148), send=False)
    packet.MTU = length
    packet.pack()
    raw = bytes(packet.raw)
    parsed = RNS.Packet(None, raw)
    unpacked = parsed.unpack()
    signature_valid = RNS.Identity.validate_announce(parsed, only_validate_signature=True) if unpacked else None
    return raw, unpacked, signature_valid


def make_frame(raw, protected):
    if not protected:
        return raw, None, None
    frame = RNS.Transport.handle_outgoing_ifac(interface, raw)
    valid, restored = RNS.Transport.handle_ifac(frame, interface)
    return frame, valid, restored == raw if restored is not None else None


def send(frame):
    before_bytes = interface.rxb
    observation = {"frame_length": len(frame), "sent_length": None, "received_length": None,
                   "received_byte_delta": None, "timed_out": False, "error": None}
    try:
        with socket.socket(socket.AF_INET, socket.SOCK_DGRAM) as sender:
            observation["sent_length"] = sender.sendto(frame, interface.server.server_address)
        observation["received_length"] = completed.get(timeout=5)
        observation["received_byte_delta"] = interface.rxb - before_bytes
    except queue.Empty:
        observation["timed_out"] = True
        observation["error"] = "Timed out waiting for the UDP ingress callback"
    except Exception as error:
        observation["error"] = f"{type(error).__name__}: {error}"
    return observation


results = []
failure = None
try:
    modes = (("default", 16, False), ("unprotected_8", 8, False),
             ("unprotected_32", 32, False), ("zero_allowance", 0, False),
             ("ifac_8", 8, True), ("ifac_16", 16, True), ("ifac_32", 32, True))
    for mode, allowance, protected in modes:
        if mode != "default":
            keys = {"ifac_netname": "mtu-test", "ifac_netkey": "synthetic"} if protected else {}
            RNS.Reticulum._add_interface(configuration_owner, interface, ifac_size=allowance, **keys)
        actual_allowance = interface.ifac_size
        limit = interface.HW_MTU + actual_allowance
        for length in sorted({500, 501, 1064, 1065, limit, limit + 1}):
            raw, expected = build_data(length)
            frame, ifac_valid, ifac_roundtrip_matches = make_frame(raw, protected)
            previous = len(delivered)
            violations = interface.protocol_violations
            ifac_violations = interface.ifac_violations
            errors_before = len(reference_errors)
            observation = send(frame)
            new_deliveries = delivered[previous:]
            payload_matches = [data == expected for data in new_deliveries]
            results.append({"mode": mode, "type": "data", "requested_length": length,
                            "decoded_length": len(raw), "requested_ifac_size": None if mode == "default" else allowance,
                            "ifac_size": actual_allowance, "ifac_enabled": getattr(interface, "ifac_identity", None) is not None,
                            "ifac_valid": ifac_valid, "ifac_roundtrip_matches": ifac_roundtrip_matches,
                            **observation, "deliveries": len(new_deliveries),
                            "delivered_lengths": [len(data) for data in new_deliveries],
                            "payload_matches": payload_matches,
                            "violations": interface.protocol_violations - violations,
                            "ifac_violations": interface.ifac_violations - ifac_violations,
                            "reference_errors": reference_errors[errors_before:]})
            if observation["error"]:
                raise RuntimeError(observation["error"])
            if (observation["sent_length"] != len(frame) or observation["received_length"] != len(frame)
                    or observation["received_byte_delta"] != len(frame) or False in payload_matches):
                raise RuntimeError("UDP data observation mismatch; see the last case")
        for length in (500, 501):
            raw, unpacked, signature_valid = build_announce(length)
            frame, ifac_valid, ifac_roundtrip_matches = make_frame(raw, protected)
            before = interface.arxc
            violations = interface.protocol_violations
            ifac_violations = interface.ifac_violations
            errors_before = len(reference_errors)
            observation = send(frame)
            results.append({"mode": mode, "type": "signed_announce", "requested_length": length,
                            "decoded_length": len(raw), "requested_ifac_size": None if mode == "default" else allowance,
                            "ifac_size": actual_allowance, "ifac_enabled": getattr(interface, "ifac_identity", None) is not None,
                            "ifac_valid": ifac_valid, "ifac_roundtrip_matches": ifac_roundtrip_matches,
                            **observation, "unpacked": unpacked, "signature_valid": signature_valid,
                            "received_announces": interface.arxc - before,
                            "violations": interface.protocol_violations - violations,
                            "ifac_violations": interface.ifac_violations - ifac_violations,
                            "reference_errors": reference_errors[errors_before:]})
            if observation["error"]:
                raise RuntimeError(observation["error"])
            if (observation["sent_length"] != len(frame) or observation["received_length"] != len(frame)
                    or observation["received_byte_delta"] != len(frame)):
                raise RuntimeError("UDP announce observation mismatch; see the last case")
except Exception as error:
    failure = f"{type(error).__name__}: {error}"
finally:
    interface.server.shutdown()
    interface.server.server_close()

print(json.dumps({"revision": reference_revision, "rns_version": RNS.__version__,
                  "module": str(Path(RNS.__file__).resolve()),
                  "source_sha256": {
                      path: hashlib.sha256((Path(os.environ["DOTRETICULUM_UPSTREAM"]) / path).read_bytes()).hexdigest()
                      for path in ("RNS/Transport.py", "RNS/Interfaces/UDPInterface.py",
                                   "RNS/Reticulum.py", "RNS/Identity.py", "RNS/Packet.py")
                  },
                  "hardware_mtu": interface.HW_MTU,
                  "mtu_discovery": interface.AUTOCONFIGURE_MTU or interface.FIXED_MTU,
                  "error": failure, "reference_errors": reference_errors, "cases": results}))
if failure or reference_errors:
    sys.exit(1)
