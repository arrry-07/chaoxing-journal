#!/usr/bin/env python3
"""Keep Justfile verification recipes aligned with the canonical local gate."""

from __future__ import annotations

from pathlib import Path
import unittest


class JustfileVerificationContractTests(unittest.TestCase):
    def test_gate_recipes_use_current_verify_local_gate_interface(self) -> None:
        justfile = (Path(__file__).resolve().parents[1] / "Justfile").read_text(
            encoding="utf-8",
        )

        self.assertIn(
            "scripts/verify_local_gate.py --mode quick --skip-flutter-tests",
            justfile,
        )
        self.assertIn("scripts/verify_local_gate.py --mode full", justfile)
        self.assertNotIn("scripts/verify_local_gate.py --quick", justfile)


if __name__ == "__main__":
    unittest.main()
