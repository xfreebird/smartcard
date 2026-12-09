---
title: "Semnează pe site-uri — Telefon Android"
sidebar_label: "Semnează pe site-uri"
description: "Conectează un serviciu, verifică cererile și gestionează sesiunile web."
pagination_prev: "platforms/android/documents"
pagination_next: "platforms/android/preferences"
---

import GuideScreenshot from '@site/src/components/GuideScreenshot';

# Semnează pe site-uri — Telefon Android

[Ghidurile platformei](../android.md) · [Primii pași](./setup.md)

Conectează un serviciu, verifică cererile și gestionează sesiunile web.

## Semnează pe un site

Deschide **Browser** și alege o dală salvată (inclusiv MPass) sau introdu adresa site-ului. Alege **În aplicație** sau **Browser extern** înainte de a deschide site-ul. Poți porni sau opri serviciul direct din Browser. Dacă serviciul este oprit, alege **Pornește și deschide** pentru a continua către adresa aleasă. Indicatorul de lângă Marcaje arată metoda activă. Apasă-l pentru a alege NFC sau cititorul. Semnul exclamării indică o problemă cu metoda aleasă. Pentru NFC, citește sau selectează o identitate. Pentru cititor, conectează-l și introdu cardul.

Folosește doar un serviciu cu adresă și cerere cunoscute. Aplicația este independentă de Guvernul Republicii Moldova; sursele oficiale sunt în Browser și Despre. Aspectul site-urilor poate varia.

<GuideScreenshot src="/img/guide/android-phone/ro/browser.png" alt="Semnează pe un site" caption="Aspectul anterior al browserului" steps={[{"text": "Pe dispozitivele compatibile, deschide Autentificare pentru a alege NFC sau un cititor de carduri.", "x": 26.6, "y": 13.8}, {"text": "Deschide Browser și activează Conexiunea cu browserul pentru un serviciu în browserul extern al aceluiași dispozitiv. Permite notificările când se solicită.", "x": 35.0, "y": 24.2}, {"text": "Alternativ, atinge Deschide în browserul aplicației. Introdu adresa sau alege serviciul din Servicii. Browserul integrat folosește afișarea desktop pentru autentificarea compatibilă.", "x": 50.0, "y": 49.0}, {"text": "Activează ștampilele vizibile pentru site-uri dacă este necesar. Verifică în fiecare aprobare cardul și site-ul solicitant, apoi introdu PIN-ul."}]} />

<GuideScreenshot src="/img/guide/android-phone/ro/browser-authentication.png" alt="Pe dispozitivele compatibile, deschide Autentificare pentru a alege NFC sau un cititor de carduri." steps={[{"text": "Alege NFC sau Cititor de carduri. Rândul albastru este selectat.", "x": 21.5, "y": 40.8}, {"text": "Alege un card cunoscut și verifică numărul său de serie.", "x": 30.7, "y": 60.1}, {"text": "Folosește Citește cardul NFC pentru a identifica alt card. Acest pas nu cere PIN-ul.", "x": 53.9, "y": 69.8}]} />

## Folosește comenzile browserului și serviciile

Deschide **Browser** și alege o dală salvată (inclusiv MPass) sau introdu adresa site-ului. Pe pagina deschisă, **Marcaje → Salvează această pagină** completează titlul și adresa. Verifică pictograma și salvează. Dacă pagina este deja salvată, alege **Editează acest marcaj**. Din browserul extern, copiază adresa și adaug-o în eSemnBun.

<GuideScreenshot src="/img/guide/android-phone/ro/browser-menu.png" alt="Folosește comenzile browserului și serviciile" caption="Aspectul anterior al browserului" steps={[{"text": "Folosește Servicii pentru un serviciu predefinit sau un marcaj salvat.", "x": 50.8, "y": 37.3}, {"text": "Închide meniul, introdu o adresă HTTPS completă și atinge Accesează. Folosește Înapoi, Înainte și Reîncarcă; Închide revine la ecranul Browser."}]} />

## Adaugă un marcaj util

Pe pagina deschisă, **Marcaje → Salvează această pagină** completează titlul și adresa. Verifică pictograma și salvează. Dacă pagina este deja salvată, alege **Editează acest marcaj**. Din browserul extern, copiază adresa și adaug-o în eSemnBun.

<GuideScreenshot src="/img/guide/android-phone/ro/bookmark.png" alt="Adaugă un marcaj util" steps={[{"text": "Introdu titlul și adresa serviciului.", "x": 18.8, "y": 35.2}, {"text": "Alege pictograma, apoi Salvează. Anulează păstrează marcajele existente.", "x": 14.9, "y": 49.1}]} />

## Editează sau elimină marcaje

**Gestionează marcajele** deschide lista. **Adaugă marcaj** deschide un formular gol. Alege o intrare existentă pentru a o edita. Confirmă ștergerea pentru a o elimina.

<GuideScreenshot src="/img/guide/android-phone/ro/bookmarks.png" alt="Editează sau elimină marcaje" steps={[{"text": "Atinge rândul unui marcaj pentru titlu, adresă sau pictogramă și salvează."}, {"text": "Folosește coșul pentru eliminare sau Adaugă marcaj pentru un marcaj nou. Închide revine la navigare.", "x": 55.4, "y": 67.2}]} />

## Resetează sesiunea unui site

Deschide Servicii → Șterge datele de navigare. Ștergerea cookie-urilor te deconectează. Cookie-urile sau istoricul închid pagina curentă; documentele aplicației rămân salvate.

<GuideScreenshot src="/img/guide/android-phone/ro/browser-data.png" alt="Resetează sesiunea unui site" steps={[{"text": "Selectează cache, cookie-uri și/sau istoricul browserului, după necesitate.", "x": 20.8, "y": 53.2}, {"text": "Atinge Șterge datele selectate sau Anulează pentru păstrarea sesiunii.", "x": 43.4, "y": 65.6}]} />
