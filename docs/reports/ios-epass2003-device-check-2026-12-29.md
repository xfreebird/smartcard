# iPhone 11 Pro ePass2003 signing check

**Passed on the tested device and token.** The owner completed a real PDF signature in the current development app. Independent local checks accepted the resulting PDF, detached CMS and timestamp and rejected a tampered copy.

The owner reported that ePass2003 PDF signing did not work in the App Store app and requested the current development app on the physical iPhone 11 Pro. The installed App Store version was 0.2.27 build 227. This test establishes the current development path, without identifying the exact cause of the older app's failure.

## Device and application

- Physical iPhone 11 Pro, iOS 27.3.1.
- Current integration source, 0.2.28 local Debug build 1, using existing development profiles. Signature verification passed. No store submission.
- Installed without uninstalling or resetting app data. A synthetic test PDF was also copied into Documents; the owner selected a different PDF for the actual signature. Its contents, name and certificate details remain private.
- The initial launch was refused because the phone was locked. After unlock, the normal foreground launch succeeded. The owner completed the normal signing flow and reported success. No automated PIN entry, PIN change or reset occurred.

## Independent validation

The returned signed PDF passed all of these checks using pikepdf, pypdf, OpenSSL and ASN.1 parsing outside the application signing implementation.

- PDF structure opened without syntax warnings and both independent readers agreed on the page count.
- The final signature covers the complete file and excludes exactly its own Contents value.
- OpenSSL accepted the detached CMS over the signed byte ranges.
- Changing one signed byte caused signature verification to fail.
- The CMS includes the same certificate as the previously verified physical ePass2003 baseline.
- OpenSSL accepted the RFC3161 timestamp signature. Its SHA-256 message imprint matches the document signature.

Certificate-chain trust and revocation were not evaluated in this check. Protected PIN reuse and other iOS devices/token profiles remain separate acceptance work.

Build, installation, launch results, the signed PDF and verification artifacts are private under `.local/token-menu-followup/`. The build used a private copy of the Xcode project with target-specific development profile settings, leaving the tracked project and distribution configuration unchanged. No private document, certificate, keychain material or provisioning file is included in this report.
