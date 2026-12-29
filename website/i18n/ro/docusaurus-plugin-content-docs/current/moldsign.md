---
title: Semnătură electronică în Moldova — alternativă la MoldSign
description: Semnătură electronică cu cartea de identitate din Moldova. Instalează eSemnBun, alternativa gratuită la MoldSign, și semnează PDF-uri pe calculator sau telefon.
sidebar_label: Alternativă la MoldSign
---

# Semnătură electronică cu cartea de identitate: alternativă la MoldSign

**eSemnBun** este o aplicație gratuită, cu codul sursă deschis, pentru semnarea documentelor cu o carte de identitate electronică acceptată din Republica Moldova. Folosește un cititor USB sau apropie cardul de un telefon compatibil cu NFC. Poți asocia telefonul cu un calculator ca să semnezi și documentele de pe calculator.

Semnătura este creată cu cheia de pe card după autorizarea cu PIN-ul. Cheia privată rămâne pe cartea de identitate.

Semnătura leagă documentul de certificatul de semnare și permite detectarea modificărilor conținutului semnat. O imagine a semnăturii de mână sau o ștampilă vizibilă în PDF nu oferă singură această verificare criptografică. Consultă [semnarea și verificarea](./signing.md) pentru interpretarea rezultatului.

## Alege alternativa la MoldSign pentru dispozitivul tău

- [Alternativă MoldSign pentru Windows](./platforms/windows.md): instalare desktop, cititor USB și integrare cu browserul.
- [Alternativă MoldSign pentru Mac](./platforms/macos.md): ediții DMG și Mac App Store, cu instrumente CLI separate.
- [Alternativă MoldSign pentru Linux](./platforms/linux.md): aplicație GNOME, configurare PC/SC și linie de comandă.
- [MoldSign MCP pentru agenți AI](./mcp-moldsign.md): verificare locală și semnare PDF configurată explicit pe Windows, Mac și Linux.

Alege ediția din [Descărcări](/downloads/). Ghidul platformei precizează cerințele și funcțiile disponibile.

## Care este diferența dintre MoldSign, MSign și eSemnBun?

| Denumire | Ce reprezintă |
| --- | --- |
| MoldSign | Suita furnizorului: aplicația pentru calculator și serverul local de semnare |
| MSign | Serviciul de semnare de la [msign.gov.md](https://msign.gov.md/#/) |
| eSemnBun | Aplicație independentă pentru semnarea fișierelor și cereri locale compatibile |

eSemnBun este creat de Nicolae Ghimbovschi și nu este afiliat cu STISC. Nu emite certificate, nu activează cărți de identitate și nu înlocuiește furnizorul cardului. Acceptarea documentelor depinde de cerințele serviciului destinatar.

## De ce ai nevoie pentru semnare?

Pentru a semna ai nevoie de o carte de identitate electronică din Moldova acceptată, un certificat valabil și PIN-ul corect de semnare. Descarcă [eSemnBun pentru dispozitivul tău](/downloads/) și dezactivează modul demonstrativ. Pentru semnături cu marcă temporală, conectează-te la internet.

Poți semna fără să salvezi PIN-ul, să fotografiezi cardul sau să citești datele personale. Pentru a verifica un PDF ori XML semnat deschide **Verifică**, fără a conecta cardul.

## Cum semnezi un PDF cu cartea de identitate

1. Deschide **Semnează**, alege metoda și selectează documentul. Verifică titularul și toate numele de fișiere.
2. Pentru un PDF, păstrează **PAdES-T** ca să incluzi semnătura în fișier. Adaugă o ștampilă dacă este necesară. Pentru o semnătură XML detașată păstrează originalul nemodificat.
3. Aprobă doar fișierele verificate. Confirmă PIN-ul de semnare pe dispozitivul care citește cardul. Nu mișca cardul în timpul citirii.
4. Deschide fișierul semnat în **Documente**. Trimite PDF-ul sau XML-ul împreună cu originalul. [Formate, verificare și rezolvarea erorilor](./signing.md).

## Semnătură electronică pe macOS, Windows și Linux

Pe Mac, Windows sau Linux alege **Cititor de carduri sau token USB** pentru un card sau token conectat ori **Telefon** pentru un dispozitiv asociat. Verifică numele computerului și aprobă cererea pe telefon. PIN-ul de semnare rămâne pe telefon.

În aplicația desktop poți conecta browserul, asocia telefonul și verifica [cereri MCP](./integrations/mcp-agents.md). Pachetul separat pentru linia de comandă folosește un cititor local. [Alege platforma](./platforms.md) pentru instalare și capturi de ecran.

## Pot semna de pe iPhone sau Android?

Pe iPhone ori Android compatibil, selectează **NFC** și apropie cardul de antenă când ți se cere. Pe iPad, folosește un cititor USB compatibil. Poți folosi un [cititor USB și un adaptor](/devices/) și pe telefon.

## Cum folosești MSign și serviciile compatibile?

Deschide browserul integrat unde este disponibil sau activează conexiunea pentru browserul extern. Lasă eSemnBun pornit și verifică site-ul și cererea înainte de aprobare.

Dacă MoldSign Server folosește deja porturile locale, rezolvă conflictul înainte de pornirea conexiunii eSemnBun. Vezi [ghidul pentru servicii web](./browser.md).

## Întrebări frecvente

### Pot semna cu orice carte de identitate?

Ai nevoie de o [carte de identitate electronică din Moldova compatibilă](/devices/), cu certificat de semnare activ. Dacă ai cardul, dar nu ai PIN-ul de semnare, contactează emitentul.

### Pot semna fără cititor?

Da. Pe un iPhone ori un telefon Android compatibil poți folosi NFC. Pentru un PDF de pe computer, alege **Telefon** în aplicația desktop și apropie cardul de telefonul asociat. Ai nevoie de cardul fizic.

### Cum verific o semnătură electronică?

Alege fișierul PDF sau XML în **Verifică**. Pentru XAdES detașat, furnizează și originalul. Examinează integritatea documentului, semnătura și informațiile certificatului. Verificarea offline nu stabilește singură starea curentă de revocare.

### Ce fac dacă PIN-ul este greșit?

Oprește încercările și verifică PIN-ul și cardul selectat. Încercările greșite repetate pot bloca cardul. Vezi [soluțiile pentru probleme frecvente](./troubleshooting.md).
