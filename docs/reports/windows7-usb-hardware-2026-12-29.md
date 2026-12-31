# Windows 7 USB token acceptance

Attempted on the existing Windows 7 Enterprise SP1 x64 guest, build 7601. The current integration net461 x64 CLI and WPF app built with zero warnings or errors. Source and private runtime media digests are held in the ignored win7-usb-20261229 workspace. No publication.

## PIN-free baseline

The first guest session ran QEMU with its initial USB claim made as administrator, then dropped to the normal Mac user. Windows reported two Microsoft USBCCID readers with device error code zero, and Smart Card service running. Both the current eSemnBun CLI and independent Windows certutil reported empty slots for FS USB Token and SafeNet eToken Fusion. No credential was submitted.

Firefox 115.47.0 is installed. The metadata script ran in Windows PowerShell 2 and could not select its TLS 1.2 enumeration. That probe did not make an HTTPS connection and cannot establish the app or browser's HTTPS capability.

A clean restart with QEMU retaining administrator access was explicitly authorized to isolate the passthrough privilege question. The second session retained UID 0. Both readers still reported empty, so retaining administrator access alone did not resolve it.

## Acceptance still to complete

Read each exact token certificate, sign a synthetic PDF once, verify the PDF and signature independently, and test ePass2003 MPass sign-in and sign-out in the Windows 7 browser. A failed or unknown PIN operation ends the attempt. No PIN changes or recovery operations are part of this test.

## USB configuration comparison

Reattached ePass2003 and SafeNet individually in the same administrator session with QEMU's default guest-reset behavior. ePass2003 was still empty on the subsequent current-CLI query. Subsequent raw probes returned removed-card errors for both devices. No credential was submitted. This establishes a test-environment transport problem requiring further investigation, without establishing its root cause or a physical Windows 7 compatibility result.

The browser console misrouted mouse and shortcut events. The native TigerVNC console also did not provide reliable automated key input. The owner was asked to launch the local metadata-only probe to retrieve native return codes and CLR 4 HTTPS results. No changes to token protocols or application authentication were made.

## Native return codes

A separate x64 net461 probe ran under CLR 4.0.30319.42000. SCardEstablishContext and reader enumeration succeeded. For each token, SCardConnect with shared T=0/T=1 returned `0x80100069` (SCARD_W_REMOVED_CARD), while a direct reader connection succeeded. No APDU or credential was sent. The CLR 4 HTTPS requests to MPass and MSign both failed with “Could not create SSL/TLS secure channel”. This applies to these native requests. Firefox's separate HTTPS implementation has not been established by this result.

The owner was asked to power-cycle each physical token once by unplugging and reconnecting, then repeat the same metadata probe. The administrator QEMU session is configured to recapture each VID/PID automatically. The non-sequential first result was followed by the separate checks below.

The first physical-cycle result repeated removed-card errors for both devices, but the owner clarified that the unplug/reconnect operations were not performed separately. Repeat the comparison with only ePass2003 cycled, a 15-second settling period and one probe, then only SafeNet cycled and a second probe. Preserve these as distinct numbered runtime reports.

Controller investigation was limited to this running guest. The ICH9 EHCI and OHCI models rejected runtime hotplug. A generic empty EHCI controller was added and removed without moving either token. A companion-controller attempt was rejected before attachment. Neither token's native protocol implementation was changed.

## Final result of this session

The owner repeated unplugging and reconnecting one token at a time, with a settling interval and a separate probe after each. Both numbered reports again showed shared card connection `0x80100069` and successful direct reader connections for both devices. No successful certificate discovery or PIN submission occurred. PDF signing and real ePass2003 MPass login on Windows 7 remain blocked before authentication. No test of the PIN, signing algorithm or portal challenge succeeded or failed in this session. The root cause remains unresolved. The next transport comparison would need a fresh VM boot with a different supported USB controller or a physical Windows 7 installation. Do not record this as Windows 7 token acceptance.

The synthetic probe and receiver are local test tools. Received reports and the source/media digests remain private. The app's card-presence and authentication checks were kept in place. No PIN change, unblock, initialization, certificate-validation bypass or application release was performed. The guest shut down cleanly. Both tokens returned to the host. The test receiver and loopback proxy were stopped.

After the clean shutdown, the host native CLI reported both SafeNet IDPrime and ePass2003 as card present. This host check was PIN-free. The private shutdown receipt confirms no remaining test guest process or QMP socket.
