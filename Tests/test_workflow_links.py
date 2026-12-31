#!/usr/bin/env python3
"""Tests for scripts/mask_inputs.py and scripts/check_workflow_links.py."""
import os
import sys
import unittest

sys.path.insert(0, os.path.join(os.path.dirname(__file__), "..", "scripts"))
import mask_inputs  # noqa: E402

try:
    import check_workflow_links
except ImportError:  # PyYAML missing
    check_workflow_links = None


class MaskTests(unittest.TestCase):
    def test_masks_trimmed_link_and_escapes_percent(self):
        event = {"inputs": {"ipa_url": " https://x.test/a%20b?k=1 \n"}}
        self.assertEqual(mask_inputs.mask_commands(event, ["ipa_url"]), ["::add-mask::https://x.test/a%2520b?k=1"])

    def test_missing_or_empty_inputs(self):
        self.assertEqual(mask_inputs.mask_commands({}, ["ipa_url"]), [])
        self.assertEqual(mask_inputs.mask_commands({"inputs": {"ipa_url": ""}}, ["ipa_url"]), [])


@unittest.skipIf(check_workflow_links is None, "PyYAML not installed")
class LinkCheckTests(unittest.TestCase):
    USE = {"name": "Get", "env": {"IPA_URL": "${{ inputs.ipa_url }}"}, "run": "x"}

    def found(self, job):
        return len(check_workflow_links.problems({"jobs": {"a": job}}))

    def test_masking_through_env_is_reported(self):
        mask = {"env": {"IPA_URL": "${{ inputs.ipa_url }}"}, "run": 'echo "::add-mask::$IPA_URL"'}
        self.assertEqual(self.found({"steps": [mask, self.USE]}), 2)

    def test_mask_script_must_come_first(self):
        mask = {"run": "python3 scripts/mask_inputs.py ipa_url"}
        self.assertEqual(self.found({"steps": [mask, self.USE]}), 0)
        self.assertEqual(self.found({"steps": [self.USE, mask]}), 1)

    def test_reusable_workflow_needs_a_secret(self):
        self.assertEqual(self.found({"with": {"u": "${{ inputs.ipa_url }}"}}), 1)
        self.assertEqual(self.found({"secrets": {"U": "${{ inputs.ipa_url }}"}}), 0)


if __name__ == "__main__":
    unittest.main(verbosity=2)
