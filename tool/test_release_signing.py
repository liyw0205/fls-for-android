"""Exercise CI signing boundaries using fixture bytes, never real signing keys."""

import base64
import os
from pathlib import Path
import stat
import subprocess
import tempfile
import unittest


ROOT = Path(__file__).resolve().parent.parent
PREPARE = ROOT / "tool" / "prepare_release_signing.sh"
VERIFY = ROOT / "tool" / "verify_release_signer.sh"
EXPECTED = "cd44b4ce544e5390e56240892955410c2aac2e3092bdfc044989114fe7e70347"


class ReleaseSigningTest(unittest.TestCase):
    def setUp(self):
        self.temp = tempfile.TemporaryDirectory(prefix="signing fixture ")
        self.addCleanup(self.temp.cleanup)
        self.root = Path(self.temp.name)
        self.output = self.root / "actions-output"
        self.output.touch()
        self.env = {
            name: value
            for name, value in os.environ.items()
            if not name.startswith(("ANDROID_KEY", "FLS_RELEASE_"))
        }
        self.env.update(RUNNER_TEMP=str(self.root), GITHUB_OUTPUT=str(self.output))
        self.fixture = b"not-a-private-key\x00fixture\xff"
        self.inputs = {
            "ANDROID_KEYSTORE_BASE64": base64.b64encode(self.fixture).decode(),
            "ANDROID_KEYSTORE_PASSWORD": "store password '$` fixture",
            "ANDROID_KEY_ALIAS": "fixture alias",
            "ANDROID_KEY_PASSWORD": "entry password `$(fixture)'",
        }

    def prepare(self, values=None, required="false"):
        return subprocess.run(
            ["bash", str(PREPARE)],
            env={**self.env, **(values or {}), "FLS_RELEASE_SIGNING_REQUIRED": required},
            capture_output=True,
            text=True,
        )

    def assert_private(self, result):
        visible = result.stdout + result.stderr + self.output.read_text()
        for value in self.inputs.values():
            self.assertNotIn(value, visible)

    def assert_no_store(self):
        self.assertEqual(list(self.root.glob("fls-release-signing.*")), [])

    def test_unconfigured_development_build_is_explicit(self):
        result = self.prepare()
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertEqual(self.output.read_text(), "enabled=false\n")
        self.assertIn("development APK", result.stdout)
        self.assert_no_store()

    def test_required_build_rejects_missing_configuration(self):
        result = self.prepare(required="true")
        self.assertNotEqual(result.returncode, 0)
        self.assertEqual(self.output.read_text(), "")
        self.assert_no_store()

    def test_partial_configuration_cannot_fall_back_to_debug(self):
        for missing in self.inputs:
            with self.subTest(missing=missing):
                values = {key: value for key, value in self.inputs.items() if key != missing}
                result = self.prepare(values)
                self.assertNotEqual(result.returncode, 0)
                self.assertEqual(self.output.read_text(), "")
                self.assert_private(result)
                self.assert_no_store()

    def test_fixture_bytes_are_private_and_outputs_contain_no_secrets(self):
        result = self.prepare(self.inputs, required="true")
        self.assertEqual(result.returncode, 0, result.stderr)
        outputs = dict(line.split("=", 1) for line in self.output.read_text().splitlines())
        self.assertEqual(outputs["enabled"], "true")
        self.assertEqual(set(outputs), {"enabled", "store_file"})
        store = Path(outputs["store_file"])
        self.assertEqual(store.parent, self.root)
        self.assertEqual(store.read_bytes(), self.fixture)
        self.assertEqual(stat.S_IMODE(store.stat().st_mode), 0o600)
        self.assert_private(result)

    def test_invalid_or_empty_base64_cleans_partial_file(self):
        for encoded in ("Zm9v%%%invalid", "\n"):
            with self.subTest(encoded=encoded):
                result = self.prepare({**self.inputs, "ANDROID_KEYSTORE_BASE64": encoded})
                self.assertNotEqual(result.returncode, 0)
                self.assertEqual(self.output.read_text(), "")
                self.assert_private(result)
                self.assert_no_store()

    def test_failed_output_write_cleans_prepared_file(self):
        self.env["GITHUB_OUTPUT"] = str(self.root / "missing" / "output")
        result = self.prepare(self.inputs)
        self.assertNotEqual(result.returncode, 0)
        self.assert_private(result)
        self.assert_no_store()

    def test_required_flag_rejects_typo_instead_of_disabling_check(self):
        result = self.prepare(required="tru")
        self.assertNotEqual(result.returncode, 0)
        self.assertEqual(self.output.read_text(), "")
        self.assert_no_store()

    def test_runner_path_cannot_inject_an_actions_output(self):
        self.env["RUNNER_TEMP"] = str(self.root) + "\nenabled=false"
        result = self.prepare(self.inputs)
        self.assertNotEqual(result.returncode, 0)
        self.assertEqual(self.output.read_text(), "")
        self.assert_no_store()

    def verify(self, certs, exit_code=0):
        signer = self.root / "fake apksigner"
        signer.write_text(
            '#!/usr/bin/env bash\n'
            'printf "%s\\n" "$FIXTURE_CERTS"\n'
            'exit "$FIXTURE_EXIT"\n'
        )
        signer.chmod(0o700)
        return subprocess.run(
            ["bash", str(VERIFY), str(self.root / "fixture.apk")],
            env={**self.env, "APKSIGNER": str(signer), "FIXTURE_CERTS": certs,
                 "FIXTURE_EXIT": str(exit_code)},
            capture_output=True,
            text=True,
        )

    def test_pinned_single_signer_passes(self):
        result = self.verify(f"Signer #1 certificate SHA-256 digest: {EXPECTED}")
        self.assertEqual(result.returncode, 0, result.stderr)

    def test_debug_or_missing_signer_is_rejected(self):
        for certs in ("", "Signer #1 certificate SHA-256 digest: " + "a" * 64):
            with self.subTest(certs=certs):
                self.assertNotEqual(self.verify(certs).returncode, 0)

    def test_multiple_signers_cannot_match_pinned_single_signer(self):
        certs = "\n".join(
            f"Signer #{number} certificate SHA-256 digest: {EXPECTED}"
            for number in (1, 2)
        )
        self.assertNotEqual(self.verify(certs).returncode, 0)

    def test_invalid_apk_is_rejected_even_with_expected_digest_output(self):
        result = self.verify(f"Signer #1 certificate SHA-256 digest: {EXPECTED}", exit_code=1)
        self.assertNotEqual(result.returncode, 0)


if __name__ == "__main__":
    unittest.main()
