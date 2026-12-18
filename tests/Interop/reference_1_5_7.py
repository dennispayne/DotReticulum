"""Reproduce the 1.5.7 vectors without following the moving Compatibility pin."""
from reference_environment import RNS_1_5_7_SHA as PINNED_RNS_SHA
from reference_environment import verify_reference as verify_imported_reference


def verify_reference(require_lxmf=False):
    return verify_imported_reference(require_lxmf, expected_revision=PINNED_RNS_SHA)
