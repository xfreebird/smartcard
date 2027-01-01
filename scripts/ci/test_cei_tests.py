import unittest

from check_cei_tests import REQUIRED, missing_cases


class CEIReportTests(unittest.TestCase):
    def test_swift_dialects_require_actual_passing_cases(self):
        for suite in ("core", "macos-core", "apple", "gnome"):
            for pattern in ("-[Tests.Example {}]", "Example.{}"):
                report = "\n".join(f"Test Case '{pattern.format(name)}' passed (0.1 seconds)." for name in REQUIRED[suite])
                self.assertFalse(missing_cases(suite, report))
                self.assertEqual(missing_cases(suite, report.replace("passed", "skipped")), REQUIRED[suite])

    def test_android_requires_actual_junit_passes(self):
        for suite, name in (("android-phone", "md.moldsign.core.phonesigner.PhoneSignerPhoneSessionTest"),
                            ("android-tls", "md.moldsign.core.RomanianHubTlsTest"),
                            ("android-core", "md.moldsign.core.RomanianCEITest"),
                            ("android-ui", "md.moldsign.app.ui.IdentityScanTest"),
                            ("android-wallet", "md.moldsign.app.ui.RomanianCardUiTest")):
            cases = "".join(f'<testcase classname="{name}" name="{case}"/>' for case in REQUIRED[suite])
            report = f"<testsuite>{cases}</testsuite>"
            self.assertFalse(missing_cases(suite, report))
            for tag in ("failure", "error", "skipped"):
                failed = report.replace("/>", f"><{tag}/></testcase>")
                self.assertEqual(missing_cases(suite, failed), REQUIRED[suite])

    def test_windows_trx_must_include_the_right_class_and_outcome(self):
        cases = "".join(
            f'<UnitTestResult testName="MoldSign.Core.Tests.RomanianCEITests.{name}" outcome="Passed"/>'
            for name in REQUIRED["windows"]
        )
        report = f'<TestRun xmlns="urn:trx"><Results>{cases}</Results></TestRun>'
        self.assertFalse(missing_cases("windows", report))
        self.assertEqual(missing_cases("windows", report.replace("Passed", "NotExecuted")), REQUIRED["windows"])
        self.assertEqual(missing_cases("windows", report.replace("RomanianCEITests", "OtherTests")), REQUIRED["windows"])
