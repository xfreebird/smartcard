# Synthetic Romanian CEI certificate

`ro-cei-test.der` is an original self-signed P-384/SHA-384 test certificate for
`C=RO, O=eSemnBun Test Fixtures, CN=SYNTHETIC RO CEI`.
The intentionally public private scalar is **1**, encoded as 47 zero bytes followed by `01`.
Tests import that scalar directly; there is no retained private-key file.
The certificate is not a Romanian government certificate or a trust anchor.
Its purpose is to exercise EC key parsing, card binding, CMS/PDF signatures and tamper rejection.
