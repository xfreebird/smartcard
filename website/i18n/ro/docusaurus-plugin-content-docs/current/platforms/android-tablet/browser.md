---
title: "Semnează pe site-uri — Tabletă Android"
sidebar_label: "Semnează pe site-uri"
description: "Conectează un serviciu, verifică cererile și gestionează sesiunile web."
pagination_prev: "platforms/android-tablet/documents"
pagination_next: "platforms/android-tablet/preferences"
---

import GuideScreenshot from '@site/src/components/GuideScreenshot';

# Semnează pe site-uri — Tabletă Android

[Ghidurile platformei](../android-tablet.md) · [Primii pași](./setup.md)

Conectează un serviciu, verifică cererile și gestionează sesiunile web.

## Semnează pe un site

Deschide **Browser** și alege o dală salvată (inclusiv MPass) sau introdu adresa site-ului. Alege **În aplicație** sau **Browser extern** înainte de a deschide site-ul. Poți porni sau opri serviciul direct din Browser. Dacă serviciul este oprit, alege **Pornește și deschide** pentru a continua către adresa aleasă. Indicatorul de lângă Marcaje arată metoda activă. Apasă-l pentru a alege NFC sau cititorul. Semnul exclamării indică o problemă cu metoda aleasă. Pentru NFC, citește sau selectează o identitate. Pentru cititor, conectează-l și introdu cardul.

Folosește doar un serviciu cu adresă și cerere cunoscute. Aplicația este independentă de Guvernul Republicii Moldova; sursele oficiale sunt în Browser și Despre. Aspectul site-urilor poate varia.

<GuideScreenshot src="/img/guide/android-tablet/ro/browser.png" alt="Semnează pe un site" steps={[{"text": "Apasă pictograma metodei pentru a trece de la NFC la cititor sau invers.", "x": 91, "y": 8}, {"text": "Activează serviciul pentru browser ca să semnezi din alt browser de pe acest dispozitiv.", "x": 73, "y": 14}, {"text": "Alege În aplicație și introdu adresa sau deschide un marcaj.", "x": 59, "y": 19}, {"text": "Pentru a include ștampila la semnarea pe site-uri, deschide Setări → Ștampilă. Verifică site-ul și cardul înainte de aprobare."}]} />

<GuideScreenshot src="/img/guide/android-tablet/ro/browser-authentication.png" alt="Pe dispozitivele compatibile, deschide Autentificare pentru a alege NFC sau un cititor de carduri." steps={[{"text": "Alege NFC sau Cititor de carduri. Rândul albastru este selectat.", "x": 35, "y": 50}, {"text": "Alege un card cunoscut și verifică numărul său de serie.", "x": 38, "y": 69}, {"text": "Folosește Citește cardul NFC pentru a identifica alt card. Acest pas nu cere PIN-ul.", "x": 51, "y": 77}]} />

Dacă schimbi aici metoda de semnare sau cardul NFC, alegerea se aplică și în **Semnează**. Verifică titularul înainte să aprobi.

### Salvarea PIN-urilor tokenurilor USB

În aplicațiile candidate de pe platformele acceptate, solicitarea de PIN din aplicație pentru cererile web ePass2003 native oferă salvare opțională când este disponibilă stocarea protejată, ca la semnarea PDF. Fiecare cerere web USB necesită în continuare consimțământ nou și acces protejat la PIN-ul salvat. Aplicația stochează un PIN nou introdus în browser doar după reușita operației corespunzătoare și verificarea semnăturii. Acceptanța dedicată pentru acest flux extins rămâne în așteptare.

## Folosește comenzile browserului și serviciile

Deschide **Browser** și alege o dală salvată (inclusiv MPass) sau introdu adresa site-ului. Pe pagina deschisă, **Marcaje → Salvează această pagină** completează titlul și adresa. Verifică pictograma și salvează. Dacă pagina este deja salvată, alege **Editează acest marcaj**. Din browserul extern, copiază adresa și adaug-o în eSemnBun.

<GuideScreenshot src="/img/guide/android-tablet/ro/browser-menu.png" alt="Folosește comenzile browserului și serviciile" steps={[{"text": "Deschide un serviciu salvat din meniul de marcaje.", "x": 94, "y": 31}, {"text": "Închide meniul, introdu o adresă HTTPS completă și atinge Accesează. Folosește Înapoi, Înainte și Reîncarcă; Închide revine la ecranul Browser."}]} />

## Adaugă un marcaj util

Pe pagina deschisă, **Marcaje → Salvează această pagină** completează titlul și adresa. Verifică pictograma și salvează. Dacă pagina este deja salvată, alege **Editează acest marcaj**. Din browserul extern, copiază adresa și adaug-o în eSemnBun.

<GuideScreenshot src="/img/guide/android-tablet/ro/bookmark.png" alt="Adaugă un marcaj util" steps={[{"text": "Introdu titlul și adresa serviciului.", "x": 38, "y": 40}, {"text": "Alege pictograma, apoi Salvează. Anulează păstrează marcajele existente.", "x": 44, "y": 54}]} />

## Editează sau elimină marcaje

**Gestionează marcajele** deschide lista. **Adaugă marcaj** deschide un formular gol. Alege o intrare existentă pentru a o edita. Confirmă ștergerea pentru a o elimina.

<GuideScreenshot src="/img/guide/android-tablet/ro/bookmarks.png" alt="Editează sau elimină marcaje" steps={[{"text": "Atinge rândul unui marcaj pentru titlu, adresă sau pictogramă și salvează.", "x": 38, "y": 44}, {"text": "Folosește coșul pentru eliminare sau Adaugă marcaj pentru un marcaj nou. Închide revine la navigare.", "x": 62, "y": 69}]} />

## Resetează sesiunea unui site

Deschide Marcaje → Șterge datele de navigare. Ștergerea cookie-urilor te deconectează. Cookie-urile sau istoricul închid pagina curentă; documentele aplicației rămân salvate.

<GuideScreenshot src="/img/guide/android-tablet/ro/browser-data.png" alt="Resetează sesiunea unui site" steps={[{"text": "Selectează cache, cookie-uri și/sau istoricul browserului, după necesitate.", "x": 36, "y": 51}, {"text": "Atinge Șterge datele selectate sau Anulează pentru păstrarea sesiunii.", "x": 61, "y": 60}]} />
