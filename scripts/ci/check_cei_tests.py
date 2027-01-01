"""Require the simulated CEI journeys in the existing platform suites."""
import argparse
import re
from pathlib import Path
from xml.etree import ElementTree


REQUIRED = {
    "core": {
        "testContactSignatureAndPDFRoundTripWithoutMDServicesOrTrustClaim",
        "testHUBUsesOnlyAuthenticationKeyAndConsumesOneAttempt",
        "testNFCSignatureUsesPACEAndBindsCertificateBeforeProtectedPIN",
        "testWrongCertificateStopsBeforePINAndConsumesOperation",
    },
    "apple": {"testRomanianCANPreservesLeadingZerosAndRejectsAmbiguity"},
    "gnome": {
        "testRomanianCEIProfileIsOptionalAndSwitchesQueuedPDFsWithoutUsingMD",
        "testRomanianCEISettingsAndSigningPIN",
    },
    "windows": {
        "Contact_signs_and_verifies_without_Moldovan_services",
        "Card_swap_after_approval_stops_before_VERIFY",
        "Wrong_PIN_is_never_retried",
    },
}
REQUIRED["macos-core"] = REQUIRED["core"] | {"testHUBRenegotiationSignsOnceAfterGETAndRejectsUntrustedServer"}


def missing_cases(suite, report):
    if suite == "windows":
        passed = {
            result.get("testName", "").rsplit(".", 1)[-1]
            for result in ElementTree.fromstring(report).iterfind(".//{*}UnitTestResult")
            if result.get("outcome") == "Passed" and ".RomanianCEITests." in result.get("testName", "")
        }
    else:
        # XCTest prints Objective-C selectors on macOS and dotted test names on Linux.
        passed = set(re.findall(r"^Test Case '.*[. ](test\w+)\]?' passed \(", report, re.MULTILINE))
    return REQUIRED[suite] - passed


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("suite", choices=REQUIRED)
    parser.add_argument("report", type=Path)
    args = parser.parse_args()
    missing = missing_cases(args.suite, args.report.read_text(encoding="utf-8-sig"))
    if missing:
        raise SystemExit("Missing passing CEI cases: " + ", ".join(sorted(missing)))
    print(f"Verified {len(REQUIRED[args.suite])} simulated CEI cases in {args.suite}.")


if __name__ == "__main__":
    main()
