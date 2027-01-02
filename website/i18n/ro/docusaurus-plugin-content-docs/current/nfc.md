---
title: Semnare prin NFC
description: "Semnează cu telefonul și cartea de identitate, fără cititor de carduri: ce îți trebuie, pașii, unde ții cardul și ce faci când citirea se întrerupe."
---

# Semnează prin NFC

Prin NFC semnezi cu telefonul și cartea de identitate. Nu ai nevoie de cititor de carduri și nici de cablu: introduci PIN-ul, apoi apropii cardul de telefon.

## Ce îți trebuie

- O carte de identitate electronică a Republicii Moldova. Cipul ei răspunde prin NFC.
- Un iPhone cu iOS 17 sau mai nou ori un telefon Android cu NFC și Android 8 sau mai nou.
- PIN-ul de semnare al cardului.
- Conexiune la internet, pentru marca temporală.

iPad nu poate citi carduri prin NFC: folosește un [cititor USB](/devices/). Un token USB (ePass2003, SafeNet) nu are NFC: conectează-l la telefon. Pe un telefon fără NFC, aplicația pornește cu **Cititor de carduri sau token USB**.

## Semnează un document

1. Deschide **Semnează** și adaugă documentul. Poți adăuga mai multe.
2. Verifică dacă metoda este **NFC**. Apasă **Schimbă** pentru a alege alt card sau cititorul de carduri.
3. Apasă **Continuă** și verifică lista încă o dată.
4. Introdu PIN-ul cardului. Dacă l-ai salvat, deblochează-l cu Face ID, amprenta sau codul dispozitivului.
5. Apropie cardul de telefon și nu-l mișca până se închide fereastra NFC.
6. Copia semnată apare în **Documente**. Numele ei se termină în **-semnat**.

Mai întâi PIN-ul, apoi cardul: așa apropii cardul o singură dată. Pașii cu imagini sunt în [Semnează un document pe iPhone](./platforms/ios/signing.md) și [Semnează un document pe Android](./platforms/android/signing.md).

## Unde ții cardul

| Telefon | Loc |
| --- | --- |
| iPhone | Lângă partea de sus a iPhone-ului. |
| Android | Lipit de spatele telefonului, lângă antena NFC. La multe telefoane ea este la mijloc sau aproape de cameră. |

Ține cardul lipit de telefon, pe toată suprafața. Dacă nu se întâmplă nimic, mișcă-l încet până când telefonul reacționează, apoi nu-l mai mișca. O husă groasă sau metalică poate opri citirea: scoate-o. Apropie un singur card, fără alt card fără contact în spatele lui.

## Mai multe documente

O singură citire semnează toate documentele alese. Telefonul arată câte au fost semnate, de exemplu **Semnat 1 din 3. Ține cardul pe loc pentru următorul document.** Nu ridica cardul între documente. Fiecare document primește semnătura și marca lui temporală, așa că o listă lungă ține cardul mai mult timp lângă telefon.

## Cardul cu care semnezi

Aplicația arată ce card așteaptă. Pentru un card pe care îl cunoaște deja folosește numele și PIN-ul salvat ale acelui card. Alege **Folosește alt card** (iPhone) sau **Alt card** (Android) pentru un card pe care aplicația nu l-a văzut și tastează PIN-ul lui.

Înainte ca PIN-ul să ajungă la card, aplicația citește certificatul cardului și îl compară cu cel al cardului ales. Dacă apropii alt card, vezi **Ai apropiat un alt card. PIN-ul nu a fost trimis.**

Un PIN salvat aparține cardului, nu felului în care îl citești: același PIN salvat este folosit prin NFC și prin cititor, iar ștergerea lui se aplică ambelor metode.

## Dacă citirea se întrerupe

Aplicația nu repetă niciodată singură un PIN. Trei încercări greșite la rând blochează cardul.

| Ce vezi | Ce faci |
| --- | --- |
| Conexiunea NFC s-a întrerupt | Uită-te întâi în **Documente**: copia semnată poate exista deja. Apoi apasă din nou **Semnează** și ține cardul pe loc până se închide fereastra. |
| Nu s-a găsit un card | Apasă din nou **Semnează** și mișcă încet cardul lângă antenă. Scoate husa. |
| Activează NFC în setările telefonului | Pe Android, pornește NFC din setările sistemului, apoi încearcă din nou. |
| Ai apropiat un alt card | Apropie cardul ales sau alege întâi celălalt card. PIN-ul nu a fost trimis. |
| Acest card nu acceptă conexiunea NFC necesară pentru semnare | Folosește cardul într-un [cititor USB](/devices/). |
| O citire NFC este deja în curs | Așteaptă să se termine. |

Dacă citirea se întrerupe chiar când cardul verifică PIN-ul, telefonul nu are cum să știe dacă acea încercare a fost numărată de card. Introdu PIN-ul din nou numai dacă ești sigur de el.

## Site-uri

În **Browser**, site-uri precum MSign și MPass pot folosi cardul prin NFC. Alege acolo metoda **NFC**. **Citește cardul NFC** arată site-ului al cui este cardul și nu cere PIN. Când site-ul îți cere să te autentifici sau să semnezi, confirmi cererea, introduci PIN-ul și apropii cardul. Pe Android, cu un browser din afara eSemnBun, deschide notificarea eSemnBun pentru aceiași pași. Detalii în [Servicii publice](./browser.md).

## Semnează pe computer cu telefonul

Un telefon asociat poate fi cardul computerului tău. Pe computer alege **Telefon**. Pe telefon alege **Card prin NFC**, aprobă cererea cu PIN-ul și apropie cardul. PIN-ul îl introduci pe telefon și nu ajunge niciodată la computer. Vezi pagina despre semnarea pe computer cu acest dispozitiv pentru [iPhone](./platforms/ios/computer.md) sau [Android](./platforms/android/computer.md).

## Fotografia și datele

Un card salvat își poate arăta fotografia și datele. Deschide cardul, scanează cele trei rânduri de pe spatele lui, apoi alege **Citește prin NFC** și ține cardul până apare fotografia. Pasul nu folosește PIN-ul de semnare și nu semnează nimic. Vezi Păstrează cardurile în aplicație pentru [iPhone](./platforms/ios/saved-cards.md) sau [Android](./platforms/android/saved-cards.md).

## Ce nu face NFC

- **Nu schimbă PIN-ul cardului.** Pentru asta cardul trebuie să fie într-un cititor USB.
- **Nu trece singur la cititor.** Cu NFC ales, aplicația așteaptă cardul lângă telefon. Alege **Cititor de carduri sau token USB** pentru a folosi un cititor.
- **Nu funcționează de la distanță.** Cardul trebuie să atingă telefonul pe toată durata citirii.

## Confidențialitate

Cheia de semnare nu părăsește niciodată cardul. PIN-ul ajunge la card printr-o conexiune criptată cu cardul și nu este păstrat, decât dacă alegi să îl salvezi în spațiul protejat al telefonului. Documentul rămâne pe telefon: cererea de marcă temporală conține o amprentă, nu documentul.
