# USB token platform status

Current 0.2.28 candidate, unpublished. This is a source and acceptance checkpoint, recorded on 2026-12-29.

**Passed** means a real-device test succeeded in the stated app or CLI. **Implemented** means code exists, with hardware acceptance still open. **WIP** means unfinished. **Owner confirmed** records the owner's observation. Results apply to the supported tested profiles, not every device sold under the same product name.

| Feature | macOS | Windows 10/11 | Windows 7–8.1 | Linux | iOS | Android |
|---|---|---|---|---|---|---|
| ePass2003 PDF signing | Passed CLI | Passed CLI on Win11 | Blocked in Win7 | Passed CLI | Implemented | Implemented |
| SafeNet PDF signing | Passed app + CLI | Passed CLI on Win11 | Blocked in Win7 [1] | Passed CLI | Owner confirmed | Owner confirmed |
| ePass2003 MPass login | Passed real login | Implemented | Blocked in Win7 | Implemented | Implemented | Implemented |
| SafeNet MPass login | SAC adapter implemented, live acceptance unresolved | SAC adapter implemented, live acceptance open [2] | Adapter implemented, acceptance open | Adapter implemented, acceptance open | Unsupported | Unsupported |
| Local token PIN saving/reuse | Implemented | Implemented | Implemented | Implemented | Implemented | Implemented |
| Browser PIN saving/reuse | Implemented, simulated tests passed | Implemented, tests passed | Implemented, tests passed | WIP | Implemented, physical acceptance open | WIP — 2 failing tests |
| Separate installed-client PIN accounts | Implemented | Implemented | Implemented | WIP | Not applicable | Not applicable |
| USB-token settings and saved-PIN management | Implemented | Implemented | Implemented | Implemented | Implemented | Implemented |
| PIN-entry UI improvements | Implemented | Implemented | Implemented | Implemented | Implemented | Implemented |
| Consistent dates and improved layout | Implemented, visually checked | Implemented, native visuals pending | Implemented, builds passed | Implemented, native visuals pending | Implemented, tests passed | Implemented, visually checked |
| USB support enabled by default | Yes | Yes | Yes | Yes | Yes | Yes |
| Device attachment / app opening | Implemented, acceptance open | Implemented, acceptance open | Acceptance open | Running-app detection, closed-app limitation | iOS limitations | Implemented, acceptance open |
| USB PIN change inside eSemnBun | Paused | Paused | Paused | Paused | Paused | Paused |
| Options “…” on token face | Paused | Paused | Paused | Paused | Paused | Paused |
| Client download/resource links | Added | Added | Added | Added | Not applicable | Not applicable |

[1] Legacy SafeNet x86/x64 binaries signed successfully on Windows 11. Actual Windows 7 reports both cards removed before PIN entry. Windows 8/8.1 remain untested.

[2] SafeNet MPass passed using official MoldSign on Windows. Successful eSemnBun acceptance remains open. Desktop MPass adapters require compatible, separately installed SafeNet software. It is not bundled. Native ePass2003 and supported IDPrime PDF signing use the built-in drivers.

| Delivery item | Status |
|---|---|
| EN/RO/RU app translations | Updated |
| Website guides | Updated locally, unpublished |
| Current Mac test build | Available |
| Current legacy Windows x86/x64 builds | Build successfully |
| Final cross-platform validation and CI | Incomplete |
| 0.2.28 release | On hold |

Remaining work before release

- Complete real SafeNet MPass acceptance through eSemnBun and real ePass2003 login checks on the remaining supported platforms. Mobile SafeNet MPass needs a native solution.
- Resolve the two Android remote browser-save failures and finish the Linux provider/browser PIN-saving implementation and tests.
- Validate physical Keychain, biometric, Windows Hello, DPAPI and Secret Service reuse and deletion.
- Resolve the Windows 7 VM card-connection failure and complete PDF/login acceptance. Test Windows 8/8.1 separately.
- Complete current WinUI builds and native desktop visual checks, the latest Linux build, and remaining attachment-launch checks.
- Resume token PIN changes and the on-face menu only when requested. Both are paused.
- Reconcile release notes and guides against actual acceptance, then complete release validation and publication.

No new test suite or CI run is requested for this draft checkpoint. Earlier test results are historical evidence and do not establish that the entire current tree passes.

See [the detailed resume notes](../../PLAN.md#usb-resume-20261229), [Windows 7 results](windows7-usb-hardware-2026-12-29.md), [browser acceptance](token-web-login-acceptance-plan-2026-12-29.md), and [UI evidence](token-pin-ux-audit/review/README.md).
