"""Require the simulated CEI journeys in the existing platform suites."""
import argparse
import re
from pathlib import Path
from xml.etree import ElementTree


REQUIRED = {
    "core": {
        "testHUBUsesPairedNameAndReturnsOnlyAnOfficialRedirectWithoutASigningCard",
        "testHUBRenegotiationSignsOnceAfterGETAndRejectsUntrustedServer",
        "testContactSignatureAndPDFRoundTripWithoutMDServicesOrTrustClaim",
        "testHUBUsesOnlyAuthenticationKeyAndConsumesOneAttempt",
        "testHUBNFCRefusesSwappedIdentityBeforePIN",
        "testHUBHandoffRequiresOriginalActiveTabAndDiscardsCookies",
        "testMalformedSuccessDoesNotRepeatSigningOrPIN",
        "testNFCSignatureUsesPACEAndBindsCertificateBeforeProtectedPIN",
        "testWrongCertificateStopsBeforePINAndConsumesOperation",
        "testDisplayedSignatureRequiresOneBoundedJPEG",
        "testRomanianImagesBindHandwritingToTheSigningCertificate",
        "testRomanianImagesRejectAlteredOrMissingSignedDataAndAllowAnOptionalDG7",
        "testACardThatKeepsItsImagesForNFCSaysSoThroughAReaderAndIsNotAskedAPIN",
        "testAProtectedAnswerThatWaitsInTheCardIsFetchedThroughAReader",
        "testRomanianStampUsesItsOwnArtwork",
        "testCardInAReaderIsRecognizedWithoutASettingOrAPIN",
        "testACardThatSaysItIsRomanianNeverGetsTheMoldovanSession",
        "testAMoldovanCardIsNotAskedWhetherItIsRomanian",
        "testTheStandardSigningPathSignsABatchOnAReaderAndAsksNoTimestampService",
        "testTheSigningPINMayBeLongerThanSixAndHoldLetters",
        "testACardThatRefusesAFormIsAskedTheNextWithThePINItJustAccepted",
        "testAPINRefusedOnTheSecondAskOrAForeignSignatureStopsAtOnce",
        "testOneNFCPresentationSignsSeveralDocumentsOverOneChannel",
        "testAnNFCCardIsIdentifiedWithoutAnyoneChoosingACountry",
    },
    "apple": {
        "testRomanianCANPreservesLeadingZerosAndRejectsAmbiguity",
        "testNewCardCameraPrefersCheckedRowsAndNeverSwitchesAChosenCard",
        "testProfileIsBoundToRegisteredCardAndRemovedWithIt",
    },
    "gnome": {
        "testHUBLoginRequiresAnInsertedCEIAndAnApprovedAuthenticationPIN",
        "testHUBDropsPendingLoginOnReloadOrCardRemoval",
        "testHUBWrongPINStopsAndShowsRemainingAttempts",
        "testARomanianCardInAReaderIsRecognisedWithoutASetting",
        "testTheCardInTheReaderDecidesWhatTheQueueOffersWithoutASetting",
        "testRomanianCEISettingsAndSigningPIN",
        "testARomanianCardSignsThroughTheStandardDocumentSigner",
        "testARomanianCardSignsABatchWithOneSixDigitPINThatCanBeSaved",
        "testARomanianCardSignsABatchWithoutAskingTheTimestampService",
        "testARomanianCardsPicturesDialogReadsThemThroughTheReaderAndSavesTheSignature",
        "testARomanianCardThatRefusesItsPicturesThroughTheReaderGetsTheSentenceAboutThePhoneAndNoPIN",
        "testAKeptHandwrittenSignatureIsPlacedOnAPDFAndSignedByTheCard",
    },
    "android-tls": {"hubRequestsTheAuthenticationSignatureOnlyAfterGet"},
    "android-phone": {"hubLoginUsesOnlyThePairedNameAndAnOfficialDestination"},
    "android-core": {
        "hubUsesAuthenticationIdentityOnceOverUsbAndNfc",
        "hubRejectsForeignRedirectsAndUntrustedCard",
        "imagesAndTheHandwrittenSignatureOverBothTransports",
        "alteredImagesAndAWrongAccessNumberNeverReachAPin",
        "aCardInAReaderIsRecognisedWithoutASettingOrAPin",
        "aCardThatSaysItIsRomanianNeverGetsTheMoldovanSession",
        "aMoldovanCardIsNotAskedWhetherItIsRomanian",
        "theStandardSigningPathSignsABatchOnAReaderAndAsksNoTimestampService",
        "theSigningPinMayBeLongerThanSixAndHoldLetters",
        "aCardThatRefusesAFormIsAskedTheNextWithThePinItJustAccepted",
        "aPinRefusedOnTheSecondAskOrAForeignSignatureStopsAtOnce",
        "aCardThatDoesNotGiveItsPhotoThroughTheReaderSaysSoAndIsSentNoPin",
        "aWrongNumberALostCardAndAlteredPicturesThroughAReaderStayWhatTheyAre",
        "aProtectedAnswerThatWaitsInTheCardIsFetchedThroughAReader",
        "oneNfcPresentationSignsSeveralDocumentsOverOneChannel",
        "anNfcCardIsIdentifiedWithoutAnyoneChoosingACountry",
    },
    "android-ui": {"romanianCANPreservesZerosAndRejectsAmbiguousCandidates", "newCardAcceptsOnlyStandaloneAccessNumbers"},
    "android-wallet": {
        "registerRomanianCardFromTheEmptyWalletWithoutSigningOrSavingImages",
        "pairedHubNamesTheComputerAndWaitsForACardBeforeAskingForAPin",
    },
    "windows": {
        "HubAuthenticationBindsTheCardAndUsesOnlyOnePinAttempt",
        "HubHandoffAcceptsOnlyOneOfficialRedirect",
        "Contact_signs_and_verifies_without_Moldovan_services",
        "Card_swap_after_approval_stops_before_VERIFY",
        "Wrong_PIN_is_never_retried",
        "Card_that_takes_no_form_got_the_PIN_once_and_signed_nothing",
        "Chip_images_are_verified_and_bound_before_signing",
        "Protected_chip_read_rejects_invalid_MAC_and_changed_certificate",
        "Card_is_recognised_without_a_setting_or_a_PIN",
        "Card_that_says_it_is_Romanian_without_a_readable_certificate_stops_there",
        "Moldovan_card_that_names_itself_is_asked_nothing_else",
        "Batch_asks_for_the_PIN_once_and_verifies_it_for_every_document",
        "Signs_a_PDF_without_a_timestamp_and_asks_no_timestamp_service",
        "Signing_PIN_may_be_longer_than_six_and_hold_letters",
        "Card_that_refuses_a_form_is_asked_the_next_with_the_PIN_it_just_accepted",
        "PIN_refused_on_the_second_ask_stops_at_once",
        "Foreign_signature_or_a_lost_connection_stops_without_another_form",
        "Read_through_a_reader_gives_a_signature_that_is_saved_placed_and_signed_with_no_PIN_for_the_read",
        "Card_that_refuses_the_travel_application_through_a_reader_says_so_and_is_sent_no_PIN",
        "Wrong_number_through_a_reader_stays_a_wrong_number",
        "Answer_that_waits_in_the_card_is_asked_for_and_is_not_a_refusal",
    },
}
REQUIRED["macos-core"] = REQUIRED["core"]


def missing_cases(suite, report):
    if suite.startswith("android-"):
        name = {
            "android-tls": "md.moldsign.core.RomanianHubTlsTest",
            "android-phone": "md.moldsign.core.phonesigner.PhoneSignerPhoneSessionTest",
            "android-core": "md.moldsign.core.RomanianCEITest",
            "android-ui": "md.moldsign.app.ui.IdentityScanTest",
            "android-wallet": "md.moldsign.app.ui.RomanianCardUiTest",
        }[suite]
        passed = {
            result.get("name", "") for result in ElementTree.fromstring(report).iter("testcase")
            if result.get("classname") == name and not any(result.find(tag) is not None for tag in ("failure", "error", "skipped"))
        }
    elif suite == "windows":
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
