"""Keep legacy validation isolated from credentials and automatic publication."""
from pathlib import Path
import re
import unittest

from select_jobs import workflow_sections

ROOT = Path(__file__).resolve().parents[2]


class WindowsLegacyContracts(unittest.TestCase):
    def test_supported_builder_is_secret_free_and_required_by_aggregate(self):
        sections = workflow_sections((ROOT / ".github/workflows/ci.yml").read_text())
        legacy = sections["windows-legacy"]
        self.assertIn("runs-on: windows-2022", legacy)
        self.assertIn("timeout-minutes: 40", legacy)
        self.assertIn("if: needs.changes.outputs.windows == 'true'", legacy)
        self.assertNotIn("secrets.", legacy)
        self.assertNotIn("-BridgeIdentity", legacy)
        self.assertNotIn("contents: write", legacy)
        self.assertRegex(sections["result"], r"needs: \[[^\]]*windows-legacy[^\]]*\]")
        for pin in re.findall(r"uses: [^@\s]+@([^\s]+)", legacy):
            self.assertRegex(pin, r"^[0-9a-f]{40}$")

    def test_unsigned_inputs_have_no_release_or_store_entrypoint(self):
        job = workflow_sections((ROOT / ".github/workflows/ci.yml").read_text())["windows-legacy"]
        for forbidden in ("gh release", "release.yml", "windows-build.yml", "MSSTORE", "WINDOWS_MSI_CERTIFICATE", "-PreparedKit"):
            self.assertNotIn(forbidden, job)
        self.assertIn("windows-legacy-unsigned-", job)
        self.assertIn("build-provenance.json", job)
        release = (ROOT / ".github/workflows/release.yml").read_text()
        self.assertNotIn("windows/legacy/package.ps1", release)
        self.assertNotIn("esemnbun-windows-legacy", release)

    def test_signed_payload_requires_original_manifest_and_cert_bound_verification(self):
        driver = (ROOT / "windows/legacy/package.ps1").read_text()
        branch = driver.split("if ($PSCmdlet.ParameterSetName -eq 'SignedPayload') {", 1)[1].split("} else {", 1)[0]
        self.assertIn("$provenance.prepared_inputs_sha256", branch)
        self.assertIn("'verify', '--kit'", branch)
        self.assertIn("'signed', $ExpectedSignerSha256", branch)
        self.assertIn("signed_payload_unsigned_msi", branch)
        self.assertIn("@('out', 'work')", branch)
        self.assertNotIn("Invoke-Tool 'dotnet'", branch)
        verify = (ROOT / "windows/legacy/Installer/verify-signatures.ps1").read_text()
        self.assertIn("$signature.Status -ne 'Valid'", verify)
        self.assertIn("$signature.TimeStamperCertificate", verify)
        self.assertIn("$fingerprint -ne $ExpectedSignerSha256", verify)


if __name__ == "__main__":
    unittest.main()
