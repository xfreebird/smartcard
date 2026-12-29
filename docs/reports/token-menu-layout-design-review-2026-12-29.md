# Token options, dates and layout review

The selected-device options now sit on the USB token itself. The existing artwork and app palette are retained. This review uses the owner's supplied screenshots as the starting reference and current fictional native fixtures for the changed states.

## Flow and findings

1. **Choose a USB token — good in the checked fixtures.** The on-face ellipsis uses a separate accessible control. Product name, artwork and the menu target reserve their own space. A nonselected or busy device cannot receive actions from a stale menu.
2. **Open token options — good in checked Android and GNOME widget fixtures.** Existing details/reread/guidance actions remain. The disabled **Change PIN — Not implemented** row clearly states the limitation and has no device-write callback. Duplicate controls below the token are removed where they previously existed.
3. **Read status and expiry — improved in checked fixtures; further Windows spacing pending.** The date follows the ID-card day/month/year format. Full date digits remain visible. Holder, organization and issuer occupy distinct fields; desktop status, count and signer remain separate.
4. **Approve browser signing and save a PIN on Linux — implementation checks passed.** The form identifies provider and credential scope. Saving is offered, happens only after the matching verified result, and uses certificate/provider/role-specific accounts. Deletion, disable, shutdown and uncertain writes revoke or roll back pending storage.
5. **Sign on the physical iPhone 11 Pro — passed.** The owner signed a PDF using the installed current development app and ePass2003. Independent checks accepted PDF/CMS and timestamp integrity and rejected tampering. This is separate from fictional layout evidence and does not prove saved-PIN reuse.

6. **Manage saved USB tokens — improved on Apple, Android and GNOME.** Device artwork, holder, provider/PIN role, fingerprint and neutral saved status are distinct. Descriptions use theme-aware foreground text. Windows illustrated rows/readability follow-up remains pending. Apple’s final original main-menu icon/gray-chevron source correction still needs a rebuild; the latest iOS saved-list fixture was interrupted.

## Current evidence

- [Apple shared macOS/iOS implementation and native fixture results](apple-token-menu-2026-12-29.md).
- [Android current menu, compact Russian and tablet captures](android-token-menu-2026-12-29.md).
- [GNOME menu/layout implementation and capture limits](linux-token-menu-2026-12-29.md).
- [Modern and legacy Windows menus, dates and native checks](windows-token-face-options-2026-12-29.md).
- [Linux browser saving, separate installed-client accounts and native checks](linux-browser-pin-completion-2026-12-29.md).
- [Physical iPhone ePass2003 signing and independent validation](ios-epass2003-device-check-2026-12-29.md).
- [Apple illustrated saved records and final main-menu correction](token-device-list-design-2026-12-29.md).
- [Android illustrated records/readability](android-token-records-2026-12-29.md).
- [GNOME illustrated records/readability](linux-token-settings-records-2026-12-29.md).

[<img src="token-menu-followup/apple/epass-288-ru.png" width="320" alt="Compact fictional Apple token face with reserved ellipsis and full date">](token-menu-followup/apple/epass-288-ru.png)

[<img src="token-menu-android-2026-12-29/token-menu-epass2003.png" width="280" alt="Current Russian Android token menu with disabled Not implemented PIN change">](token-menu-android-2026-12-29/token-menu-epass2003.png)

## Limits

Fixture labels, bounds and disabled actions are checked where documented. Real VoiceOver, TalkBack and desktop screen-reader announcements have not been measured. Native Apple popup interaction is separate from its closed-face hosted captures. The iOS simulator fixture run passed both selected checks with four accepted compact EN/RU captures. The native Windows build and all 24 legacy WPF menu combinations passed. Final modern interaction checks are recorded in the Windows report. The final GNOME captures use the production stylesheet. Earlier unstyled captures were superseded and are identified in the capture metadata. No accessibility compliance claim is made.

No real document, token PIN, hardware certificate, raw device trace or vendor binary belongs in the public evidence. Physical test artifacts remain in the ignored local workspace. No hosted CI or release was requested.
