"""Run the Unix SafeNet and ACS adapters against an in-memory PKCS#11 table, without a device or vendor SDK."""
from pathlib import Path
import subprocess
import sys
import tempfile
import unittest


class SafeNetClientTest(unittest.TestCase):
    @unittest.skipUnless(sys.platform in ("darwin", "linux"), "Unix PKCS#11 ABI")
    def test_unix_providers(self):
        kit = Path(__file__).resolve().parents[2] / "swift/MoldSignKit"
        with tempfile.TemporaryDirectory() as folder:
            executable = Path(folder) / "sac-test"
            subprocess.run(["cc", "-std=c11", "-Wall", "-Wextra", "-Werror", "-ISources/CPCSC/include",
                            "Tests/SafeNetClientLinuxTests.c", "-pthread", "-ldl", "-o", executable],
                           cwd=kit, check=True)
            subprocess.run([executable], check=True)


if __name__ == "__main__":
    unittest.main()
