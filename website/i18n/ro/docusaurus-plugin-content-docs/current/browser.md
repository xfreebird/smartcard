---
title: Servicii publice
---
# Folosește cardul pe site-uri compatibile

Deschide **Browser**, alege o dală sau introdu adresa unui site, apoi deschide pagina. Lista inițială include MSign, EVO, eVMS, MPay și [MPass](https://mpass.gov.md/).

## Salvează sau modifică un marcaj

1. Când pagina este deschisă în eSemnBun, alege **Marcaje → Salvează această pagină**. Verifică titlul, adresa și pictograma, apoi alege **Salvează**. Pentru o pagină salvată apare **Editează acest marcaj**.
2. Pentru a deschide alt site salvat, alege-l din **Marcaje**. **Pagina de pornire** te readuce la dale.
3. **Gestionează marcajele** deschide lista. Alege **Adaugă marcaj** pentru o adresă nouă sau editează o intrare existentă. Confirmă ștergerea pentru a elimina un marcaj. Dacă folosești un browser extern, copiază adresa paginii și adaug-o în eSemnBun.

## Alege unde se deschide site-ul

| Dispozitiv | Utilizare |
| --- | --- |
| iPhone | Site-urile se deschid în eSemnBun. Apasă indicatorul NFC sau Cititor de carduri de lângă Marcaje pentru a schimba metoda sau a verifica un avertisment. Câmpul de adresă se află deasupra filelor aplicației. |
| iPad și iPhone Duo deschis | Alege **În aplicație** sau **Alături de aplicație**. Pentru semnare în browserul extern, menține eSemnBun vizibilă lângă acesta. Adresa rămâne în bara de sus a browserului. |
| Android | Alege **În aplicație** pentru a te autentifica în MPass cu cartea de identitate electronică direct în eSemnBun. Opțiunea este disponibilă și în versiunea din Huawei AppGallery. Alege **Browser extern** pentru a deschide site-urile în browserul preferat. Controlezi separat conexiunea cu ajutorul comutatorului **Serviciu browser**. Dacă ți se cere, apasă **Pornește și deschide**. |
| macOS | Alege browserul integrat sau extern. Secțiunea Card din bara laterală afișează cititoarele și identitățile. Apasă **⌘L** pentru a selecta adresa în bara de instrumente de sus. |
| Windows | Alege browserul integrat sau implicit. Dacă serviciul este oprit, **Pornește și deschide** îl pornește înainte de a deschide site-ul. Apasă **Ctrl+L** pentru a selecta adresa în bara de instrumente de sus. |
| Linux | Site-urile se deschid în browserul implicit. Gestionează marcajele aplicației din Browser în eSemnBun. |

Lasă eSemnBun pornită când semnezi dintr-un browser extern. Verifică adresa site-ului, identitatea și cererea înainte de autorizare. Pentru setările conexiunii, consultă [configurarea browserului pe Mac](./platforms/macos/browser.md).

## Verifică semnatarul și ștampila

Pe telefoanele compatibile, schimbarea metodei sau a cardului NFC în Browser modifică și alegerea implicită din Semnează. Pe computer, opțiunea Telefon trimite cererea site-ului către telefonul asociat. Verifică site-ul, identitatea și acțiunea cerută înainte de aprobare.

Pentru a previzualiza ștampila la cererile PDF compatibile, activează opțiunea pentru site-uri în **Setări → Ștampilă**. Alege paginile și mută ștampila de pe text. Se aplică motivul standard de semnare. Autentificarea pe site nu necesită o ștampilă PDF.

## Salvarea PIN-urilor tokenurilor USB

În aplicațiile candidate de pe platformele acceptate, solicitarea de PIN din aplicație pentru cererile web ePass2003 native oferă salvare opțională când este disponibilă stocarea protejată, ca la semnarea PDF. Fiecare cerere web USB necesită în continuare consimțământ nou și acces protejat la PIN-ul salvat. Aplicația stochează un PIN nou introdus în browser doar după reușita operației corespunzătoare și verificarea semnăturii. Acceptanța dedicată pentru acest flux extins rămâne în așteptare.

Calea desktop SafeNet MPass rămâne o integrare candidată, încă indisponibilă într-o versiune lansată. Când este disponibilă stocarea protejată, salvarea opțională folosește o înregistrare separată de PIN-urile și rolurile PDF native, doar după o operație reușită a cărei semnătură este verificată de eSemnBun. Fiecare autentificare necesită în continuare consimțământ nou și acces protejat. SAC compatibil rămâne o instalare separată, cu activare explicită. iOS și Android nu pot folosi această integrare desktop.
