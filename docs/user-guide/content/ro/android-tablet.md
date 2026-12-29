---
title: Tabletă Android
sidebar_position: 5
---

import GuideScreenshot from '@site/src/components/GuideScreenshot';

# Tabletă Android

Alege NFC pe un dispozitiv compatibil sau conectează un cititor USB. Pentru semnare ai nevoie de cartea de identitate și de PIN-ul de semnare. Salvarea fotografiei este opțională. Poți verifica documente fără card.

Cercurile numerotate indică comenzile din fiecare parcurs. Atinge o imagine pentru mărire.

Fereastra largă a tabletei folosește navigarea în stânga și comenzile de semnare în conținut. Rotește în peisaj pentru mai mult spațiu. În ecran divizat sau fereastră îngustă, aplicația trece la navigare compactă; lărgește fereastra pentru revenire. Capturile sunt native de tabletă. Pentru navigarea compactă, vezi [ghidul telefonului](./android.md).

## Folosește NFC sau un cititor USB

Instalează [eSemnBun](/downloads/) și deschide **Semnează**. Poți alege metoda înainte să selectezi documentul.

În **Semnează**, alege **NFC** pentru un card fără contact. Alege mai întâi documentul. Verifică fișierele și confirmă PIN-ul, apoi ține cardul nemișcat lângă dispozitiv când ți se cere. O singură citire acoperă întregul lot. **Citește cardul** deschide fluxul opțional pentru fotografie și date.

<GuideScreenshot src="/img/guide/android-tablet/ro/nfc-sign.png" alt="Semnare prin NFC" caption="Semnare prin NFC" steps={[{"text": "Alege un document pentru a începe semnarea.", "x": 48, "y": 93}]} />

### Semnează cu un cititor USB

Pentru USB, conectează cititorul prin [adaptorul](/devices) potrivit, alege **Cititor de carduri sau token USB** în **Semnează** și introdu cardul. Dacă sunt mai multe carduri conectate, selectează titularul dorit înainte de a continua.

<GuideScreenshot src="/img/guide/android-tablet/ro/reader-sign.png" alt="Ecranul Semnează cu cititorul de carduri USB selectat" steps={[{"text": "Verifică titularul și apasă Vezi pentru a deschide datele salvate.", "x": 65, "y": 29}]} />

### Tokenuri USB în 0.2.28

Profilurile native ePass2003 și SafeNet eToken IDPrime compatibile, inclusiv dispozitivele Fusion compatibile, pot semna direct. Verifică [profilurile și limitele](/devices/); numele modelului nu confirmă suportul. În **Semnează**, alege **Cititor de carduri sau token USB**, conectează tokenul și selectează certificatul de semnare exact înainte de a continua.

Tokenurile USB folosesc această opțiune USB, nu NFC. Pe iPhone sau Android, NFC rămâne disponibil pentru un eID compatibil; pe iPad folosește o conexiune USB compatibilă. Lasă tokenul conectat până la finalizarea semnării.

## 2. Adaugă fișiere și pregătește un lot

### Alege cum semnezi

Alege **Cu telefonul · NFC** în **Semnează** și adaugă documentul. Apasă **Continuă**, verifică cererea și confirmă PIN-ul de semnare. Ține cardul lângă antena NFC a dispozitivului până când aplicația confirmă finalizarea. Pe Android trebuie să activezi NFC.

Pentru USB, conectează cititorul prin [adaptorul](/devices) potrivit, alege **Cititor de carduri sau token USB** în **Semnează** și introdu cardul. Dacă sunt mai multe carduri conectate, selectează titularul dorit înainte de a continua. Cu un cititor USB, lasă cititorul conectat și cardul introdus până se finalizează semnarea și aplicarea mărcii temporale.

Originalul rămâne separat de fișierul semnat. Poți distribui documente din Fișiere sau altă aplicație către eSemnBun.

<GuideScreenshot src="/img/guide/android-tablet/ro/sign.png" alt="Adaugă fișiere și pregătește un lot" steps={[{"text": "Verifică cititorul și titularul selectat.", "x": 17.3, "y": 68}, {"text": "Apasă Adaugă alt document pentru a selecta și alte fișiere.", "x": 47.4, "y": 52}, {"text": "Verifică rândurile extinse ale documentelor. Deschide meniul fiecărui fișier pentru format, ștampilă sau eliminare.", "x": 70, "y": 27}, {"text": "Apasă Continuă și verifică cererea înainte de a introduce PIN-ul.", "x": 66, "y": 93}]} />

## 3. Alege semnătura PDF sau XML

Semnătura PDF (PAdES-T) este inclusă în PDF. XAdES creează XML: păstrează originalul împreună cu semnătura detașată. Formatele cu marcă temporală sau date de validare au nevoie de serviciile de încredere. Ștampila vizibilă este opțională și nu înlocuiește semnătura digitală.

<GuideScreenshot src="/img/guide/android-tablet/ro/format.png" alt="Alege semnătura PDF sau XML" steps={[{"text": "Deschide meniul cu trei puncte al fișierului. Alege formatul semnăturii sau elimină fișierul adăugat greșit.", "x": 84.9, "y": 34}, {"text": "Pentru PDF, activează ștampila vizibilă dacă vrei să o poziționezi înainte de aprobare. Semnarea XML produce aici o semnătură detașată; păstrează originalul.", "x": 70, "y": 53}]} />

## 4. Poziționează ștampila vizibilă

Editorul de poziționare se deschide înainte de solicitarea PIN-ului, când ștampila este activată. Nu acoperi textul important.

Etichetele ștampilei urmează limba aplicației aleasă în setările General.

<GuideScreenshot src="/img/guide/android-tablet/ro/stamp.png" alt="Poziționează ștampila vizibilă" steps={[{"text": "Trage ștampila pe pagină; ajustează dimensiunea cu mânerele din colțuri.", "x": 38, "y": 57}, {"text": "Alege o singură pagină, toate paginile sau anumite pagini.", "x": 46.2, "y": 80}, {"text": "Alege dacă poziția se aplică tuturor PDF-urilor din lot și atinge Aplică. Anulează revine fără aprobarea semnării.", "x": 93.6, "y": 96}]} />

### Pagini de dimensiuni diferite

Alege o pagină, toate paginile sau un interval. Dacă PDF-ul conține pagini verticale și orizontale, verifică fiecare pagină selectată în previzualizare. Mută ștampila de pe text și redimensioneaz-o din colț. Imaginea își păstrează proporțiile. [Alege o imagine proprie](./android-tablet/preferences.md) în setări. Ștampila vizibilă singură nu dovedește cine a semnat.

Ca să muți ștampila pe o singură pagină din cele selectate, dezactivează **Același loc pe fiecare pagină**. Deschide pagina și mută ștampila. Lasă opțiunea activată dacă vrei să muți toate ștampilele împreună.

## 5. Verifică și autorizează

Verifică titularul, numele documentelor, formatul și site-ul solicitant, dacă apare. Poți reutiliza un PIN salvat pentru cardul selectat când este disponibilă autentificarea pe dispozitiv. Nu trimite PIN-ul într-o cerere de suport.

<GuideScreenshot src="/img/guide/android-tablet/ro/pin.png" alt="Verifică și autorizează" steps={[{"text": "Introdu PIN-ul de semnare al cardului selectat în câmpul protejat. Aprobarea acoperă numai cererea afișată.", "x": 31.8, "y": 54}, {"text": "Atinge Semnează. Păstrează aplicația și cititorul disponibile până se termină lotul. Anulează o cerere neașteptată.", "x": 58.4, "y": 63}]} />

## Urmărește progresul semnării

Cardul de progres arată etapa activă: conectare, autentificare, citirea certificatului, verificarea PIN-ului, semnare, marcă temporală, informații de revocare sau scrierea rezultatului. Unele etape pot dura cât răspunde serviciul extern.

<GuideScreenshot src="/img/guide/android-tablet/ro/sign-progress.png" alt="Urmărește progresul semnării" steps={[{"text": "După aprobare, urmărește etapa și păstrează cititorul conectat. Așteaptă rezultatul final înainte de deschidere sau distribuire.", "x": 8.0, "y": 16}, {"text": "Dacă apare o eroare, urmează mesajul afișat. Nu introduce PIN-ul repetat și nu porni alt lot cât cererea actuală este activă."}]} />

## Rezolvă eroarea unui fișier

Eroarea aparține fișierului afectat. Verifică celelalte rânduri și rezultatele finalizate; o eroare nu înseamnă că toate documentele au eșuat. Exemplul arată o eroare a serviciului de marcă temporală pentru un fișier dintr-un lot mixt.

<GuideScreenshot src="/img/guide/android-tablet/ro/sign-failure.png" alt="Rezolvă eroarea unui fișier" steps={[{"text": "Citește mesajul de sub fișier. Pentru rețea sau marca temporală, restabilește conexiunea ori așteaptă serviciul. Pentru un fișier ilizibil, folosește un original valid.", "x": 45.2, "y": 33}, {"text": "Păstrează rezultatele reușite, corectează cauza și pornește intenționat o nouă semnare doar pentru fișierele necesare. PIN-ul nu se reîncearcă automat; după avertizarea de PIN greșit, oprește-te și verifică titularul și PIN-ul înainte de altă încercare."}]} />

## 6. Deschide, salvează sau distribuie rezultatul

Pe Android 10 și ulterior, rezultatele obișnuite se salvează în Downloads/eSemnBun. Pentru XAdES detașat, păstrează XML-ul și originalul. Dacă un fișier eșuează, citește eroarea și verifică rezultatele finalizate înainte de un nou lot.

<GuideScreenshot src="/img/guide/android-tablet/ro/results.png" alt="Deschide, salvează sau distribuie rezultatul" steps={[{"text": "Apasă butonul de semnături de lângă fișier pentru a verifica semnăturile.", "x": 66, "y": 23}, {"text": "Atinge pictograma Distribuie de lângă nume pentru a trimite o copie.", "x": 70, "y": 23}, {"text": "Alege Vezi în Documente pentru a deschide biblioteca.", "x": 48.5, "y": 43}]} />

## 7. Verifică un document semnat

Verificarea nu necesită card sau PIN. Rezultatul verde privește verificările afișate, nu numele fișierului sau prezența ștampilei vizibile.

<GuideScreenshot src="/img/guide/android-tablet/ro/verify-current.png" alt="Ecranul Verifică" steps={[{"text": "Alege un PDF sau XML semnat. Verifică verdictul, semnatarul și rezultatele verificărilor.", "x": 3.0, "y": 19}, {"text": "Extinde Detalii tehnice pentru a consulta raportul. Atinge din nou pentru a-l restrânge.", "x": 53.0, "y": 48}, {"text": "Folosește butonul de jos pentru a alege alt document semnat.", "x": 53.0, "y": 93}, {"text": "Folosește Șterge rezultatele din bara de navigare pentru a goli sesiunea de verificare.", "x": 97.5, "y": 8}]} />

## Înțelege semnătura invalidă

Invalid înseamnă că verificarea integrității ori a semnăturii criptografice a eșuat. Documentul poate fi modificat sau semnătura deteriorată/incorectă. Ștampila vizibilă, numele cunoscut ori autorul nu schimbă verdictul.

<GuideScreenshot src="/img/guide/android-tablet/ro/verify-invalid.png" alt="Înțelege semnătura invalidă" steps={[{"text": "Citește Semnătură invalidă și verificarea eșuată. Nu considera această copie verificată.", "x": 3.0, "y": 21}, {"text": "Extinde Detalii tehnice, compară cu rezultatul semnat original al expeditorului și cere o copie intactă dacă este necesar. Verifică fiecare semnătură dacă sunt mai multe.", "x": 53.0, "y": 51}]} />

## Înțelege lanțul de încredere neconfirmat

Nu poate fi confirmată diferă de Semnătură invalidă. În exemplu, semnătura și integritatea trec verificarea, dar certificatul nu aparține lanțului MDQSign recunoscut. Lipsa originalelor poate produce tot un rezultat neconfirmat, cu altă explicație.

<GuideScreenshot src="/img/guide/android-tablet/ro/verify-unconfirmed.png" alt="Înțelege lanțul de încredere neconfirmat" steps={[{"text": "Citește motivul de sub Nu poate fi confirmată și verifică separat Integritate, Semnătură și Lanț de încredere.", "x": 3.0, "y": 21}, {"text": "Consultă certificatul pentru titular și emitent. Confirmă nivelul de încredere necesar cu expeditorul sau serviciul destinatar. Verificarea offline a integrității nu stabilește starea curentă a revocării și nu garantează acceptarea juridică.", "x": 53.0, "y": 45}]} />

## Recunoaște un fișier nesemnat sau neacceptat

Nicio semnătură înseamnă că aplicația nu a găsit în fișier o semnătură pe care o poate citi. Poate fi originalul nesemnat ori un format neacceptat. O imagine a semnăturii nu este semnătură electronică.

<GuideScreenshot src="/img/guide/android-tablet/ro/verify-none.png" alt="Recunoaște un fișier nesemnat sau neacceptat" steps={[{"text": "Citește Nicio semnătură și verifică dacă ai selectat PDF-ul semnat final sau semnătura XML, nu originalul nesemnat.", "x": 3.0, "y": 21}, {"text": "Alege rezultatul semnat corect și verifică din nou. Cere expeditorului o semnătură PDF/XML acceptată dacă rezultatul rămâne neschimbat.", "x": 53.0, "y": 93}]} />

## 8. Consultă certificatul și detaliile tehnice

O semnătură invalidă diferă de un lanț de încredere neconfirmat. Lipsa originalelor sau a informațiilor de încredere poate împiedica un verdict complet. Consultă verificările separate.

<GuideScreenshot src="/img/guide/android-tablet/ro/certificate.png" alt="Consultă certificatul și detaliile tehnice" steps={[{"text": "Extinde Detalii certificat pentru titular, emitent, număr de serie, cheie publică și amprentă. Derulează dacă este necesar.", "x": 53.0, "y": 45}, {"text": "Extinde Detalii tehnice pentru verificările care susțin verdictul și restrânge secțiunea după consultare.", "x": 53.0, "y": 58.9}]} />

<GuideScreenshot src="/img/guide/android-tablet/ro/verify-technical.png" alt="Detalii tehnice extinse" steps={[{"text": "În acest exemplu, liniile în engleză indică verificarea offline a amprentei documentului și a lanțului de certificate. Atinge din nou Detalii tehnice pentru a restrânge raportul.", "x": 38.4, "y": 50}]} />

## 9. Furnizează originalul pentru XML detașat

XML-ul detașat conține o referință la document. Verificarea amprentei necesită octeții originali ai fișierului.

<GuideScreenshot src="/img/guide/android-tablet/ro/original.png" alt="Furnizează originalul pentru XML detașat" steps={[{"text": "Atinge Alege documentul semnat și selectează originalul exact indicat în mesaj.", "x": 3.0, "y": 33}, {"text": "Așteaptă rezultatul actualizat. Un original modificat sau alt fișier nu va corespunde semnăturii. Distribuie XML-ul împreună cu originalul potrivit."}]} />

## 10. Găsește documentele semnate

În **Documente semnate** găsești și fișiere criptate sau decriptate. Selectează un fișier semnat pentru detaliile semnăturii. Un fișier criptat oferă decriptarea; conținutul criptat nu este trimis la verificarea semnăturii. Fișierele decriptate își păstrează tipul rezultatului și pot fi deschise sau exportate.

Documente conține biblioteca rezultatelor semnate și un istoric separat. Intrarea din bibliotecă este o referință la fișier, nu o copie de siguranță.

<GuideScreenshot src="/img/guide/android-tablet/ro/documents.png" alt="Găsește documentele semnate" steps={[{"text": "Apasă pictograma de semnături pentru a verifica documentul semnat.", "x": 64, "y": 21}, {"text": "Alege Distribuie direct pe rândul fișierului sau deschide Mai multe acțiuni pentru a deschide, verifica, cripta ori salva o copie.", "x": 71, "y": 21}]} />

## 11. Consultă detaliile fără a pierde lista

Verdictul din fereastră este o verificare actuală, nu doar eticheta istorică „semnat”. Un fișier indisponibil afișează o eroare de acces; selectează din nou un fișier mutat în Verifică.

<GuideScreenshot src="/img/guide/android-tablet/ro/details.png" alt="Consultă detaliile fără a pierde lista" steps={[{"text": "Citește rezultatul verificării și extinde Detalii tehnice pentru a vedea verificările.", "x": 29.1, "y": 65}, {"text": "Sub rezultat poți deschide sau distribui fișierul. Atinge Închide pentru a reveni la listă.", "x": 31.2, "y": 73}]} />

## 12. Curăță istoricul păstrând documentele

Istoricul listează operațiile cu documente și cererile site-urilor. Curățarea lui nu golește Documente semnate și nu șterge fișierele de pe dispozitiv.

<GuideScreenshot src="/img/guide/android-tablet/ro/history.png" alt="Curăță istoricul păstrând documentele" steps={[{"text": "Alege Istoric pentru a vedea numele fișierului, rezultatul și data fiecărei operații.", "x": 42.4, "y": 14}, {"text": "Șterge lista de activități pentru a curăța istoricul și a păstra documentele salvate.", "x": 69.3, "y": 14}]} />

## 13. Semnează pe un site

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

## 14. Consultă sau recitește cardul

Alege un card în [**Setări → Carduri și dispozitive**](./android-tablet/saved-cards.md) pentru a verifica certificatul, a adăuga fotografia sau a gestiona PIN-ul salvat. Poți sări peste fotografie și să semnezi imediat.

<GuideScreenshot src="/img/guide/android-tablet/ro/card.png" alt="Certificat de semnare" caption="Certificat de semnare" steps={[{"text": "Verifică data expirării certificatului.", "x": 16, "y": 80}]} />

## 15. Limbă, aspect, demonstrație și suport

Alege un card în [**Setări → Carduri și dispozitive**](./android-tablet/saved-cards.md) pentru a verifica certificatul, a adăuga fotografia sau a gestiona PIN-ul salvat. Poți sări peste fotografie și să semnezi imediat.

Lângă **Metodă implicită**, undele indică NFC, iar pictograma cardului indică cititorul. Apasă pe pictogramă ca să schimbi metoda. **Semnează** și **Browser** folosesc aceeași alegere. Schimbă cardul implicit în **Carduri salvate**.

<GuideScreenshot src="/img/guide/android-tablet/ro/cards-current.png" alt="Setări de semnare" caption="Setări de semnare" steps={[{"text": "Găsești cardurile salvate în secțiunea Semnare.", "x": 17, "y": 26}]} />

Schimbă limba și aspectul în Setări. În **Setări**, activează **Mod demonstrativ** și confirmă pentru a încerca aplicația cu carduri fictive și documente de exemplu. Rezultatele sunt simulări și nu reprezintă semnături valide. Dezactivează-l înainte de a semna cu propriul card.

### Personalizează ștampila

Deschide secțiunea **Ștampilă** din setări. Alege stema, opțiunea fără imagine sau o imagine personalizată. Selectează un fișier PNG, JPEG ori SVG simplu și verifică previzualizarea. Alege motivul semnării și dacă apare numele aplicației. Cererile de pe site-uri folosesc motivul standard.

### Verifică cititorul

În **Diagnosticare**, folosește raportul dispozitivului ca să verifici un cititor sau token fără PIN. Raportul identifică dispozitivele; semnarea necesită un profil acceptat și un certificat eligibil. Verifică raportul înainte de a-l trimite.

Dacă problema apare doar uneori, activează **Jurnal de diagnosticare** în aceeași secțiune, reproduce problema o dată și oprește înregistrarea. Verifică jurnalul înainte să îl trimiți. Îl poți șterge tot aici.

<GuideScreenshot src="/img/guide/android-tablet/ro/settings.png" alt="Diagnosticare și ajutor" caption="Diagnosticare și ajutor" steps={[{"text": "Verifică opțiunile de diagnosticare.", "x": 19, "y": 69}]} />

### Tokenuri USB în 0.2.28

Deschide **Setări → Carduri și dispozitive → Tokenuri USB**. Opțiunea stabilă **Tokenuri USB** controlează profilurile native separat de clienții instalați opționali. Este activă la o instalare nouă și păstrează o dezactivare explicită anterioară după actualizare. ePass2003 și IDPrime native nu necesită opțiunea experimentală.

## Rezolvarea problemelor

| Problemă | Ce poți face |
| --- | --- |
| Cititorul lipsește | Verifică suportul OTG/USB host, adaptorul și cablul; reconectează și permite accesul USB. |
| Card gol sau ilizibil | Reintrodu cardul, așteaptă și folosește Recitește după pregătirea cititorului. |
| PIN greșit sau avertizare de încercări | Oprește-te și verifică cardul și PIN-ul. Încercările repetate pot bloca cardul. |
| Eroare de rețea sau marcă temporală | Verifică conexiunea și eroarea serviciului, apoi rezultatele finalizate înainte de reluare. |
| Fișier mutat sau doar în cloud | Descarcă-l local și selectează-l din nou în Verifică. |
| Probleme la autentificare/descărcare web | Verifică adresa și conexiunea. Descărcările autentificate pot necesita browser extern. |

Pentru explicația rezultatelor, vezi [Semnare și verificare](/docs/signing). Pentru cititoare și adaptoare, vezi [Dispozitive](/devices).

<!-- file-protection-guides -->

Dacă sesiunea NFC se întrerupe, ține cardul lângă antenă până se închide fereastra de scanare. Verifică cardul și PIN-ul selectate înainte de a reîncerca după un PIN greșit. Poți alege un cititor USB compatibil în Semnează.

## Criptează un fișier cu parolă

Deschide **Documente**, apoi alege **Mai multe acțiuni → Protejează fișiere** în bara de sus. Alege **Criptează** sau **Decriptează**, apoi un fișier accesibil.

Nu ai nevoie de card. Creează o parolă pentru fișier și transmite-o destinatarului printr-un canal de încredere separat. Nu este PIN-ul cardului. Criptarea creează un rezultat separat; păstrează originalul până verifici rezultatul.

Alege **Parolă** și selectează AES-128, AES-192 sau AES-256. Opțiunea implicită este AES-256. Pentru a cripta pentru un destinatar, alege **Certificat RSA** și selectează certificatul său public de criptare (.cer sau .der). Implicit, folosește un certificat destinat criptării. **Compatibilitate cu cheia publică a cardului** permite explicit cheia RSA publică a cardului. Exportul sau criptarea reușită nu dovedesc că acel card poate decripta; cardul corespunzător trebuie să permită operația necesară cu cheia privată.

<GuideScreenshot src="/img/guide/android-tablet/ro/protect-menu-light.png" alt="Deschide protecția fișierelor" steps={[{"text": "În Documente, deschide meniul cu trei puncte și alege Protejează fișiere.", "x": 89.3, "y": 15}]} />

<GuideScreenshot src="/img/guide/android-tablet/ro/protect-password-light.png" alt="Criptează un fișier cu parolă" steps={[{"text": "Alege Criptează și selectează fișierul sursă.", "x": 45.7, "y": 28}, {"text": "Alege Parolă și dimensiunea cheii AES. Inițial este selectat AES-256.", "x": 60.0, "y": 46}, {"text": "Introdu și confirmă parola fișierului, apoi alege Criptează.", "x": 30.6, "y": 55}]} />

<GuideScreenshot src="/img/guide/android-tablet/ro/protect-certificate-light.png" alt="Criptează pentru un destinatar RSA" steps={[{"text": "Pentru un destinatar cu o cheie de criptare RSA, alege Certificat RSA.", "x": 59.3, "y": 37}, {"text": "Selectează certificatul public .cer sau .der al destinatarului. Pentru propriul card, conectează cititorul și alege Citește cardul meu.", "x": 39.2, "y": 52}, {"text": "Folosește Compatibilitate cu cheia publică a cardului doar când fluxul cere cheia RSA publică a cardului.", "x": 48.4, "y": 43}]} />

<GuideScreenshot src="/img/guide/android-tablet/ro/protect-complete-light.png" alt="Fișier criptat salvat" steps={[{"text": "Verifică numele fișierului salvat. Rezultatul este deja în Documente.", "x": 29.6, "y": 29}, {"text": "Alege Salvează ca… numai dacă dorești și o copie în alt loc.", "x": 45.5, "y": 84}, {"text": "Alege Închide pentru a reveni în aplicație. Fișierul salvat rămâne în Documente.", "x": 46.8, "y": 89}]} />

Alege **Criptează** sau **Decriptează**. Rezultatul este salvat automat în spațiul privat al aplicației și apare în **Documente → Documente semnate**. Alege **Închide** la final sau **Salvează ca…** pentru a-l exporta prin selectorul de fișiere Android. Originalul este păstrat.

Lista **Documente semnate** include și fișiere criptate sau decriptate. Identifică rezultatul după numele fișierului și eticheta operațiunii. Criptarea nu creează o semnătură digitală; fișierele criptate trebuie decriptate înainte de deschiderea sau verificarea conținutului.

## Decriptează un fișier primit

Deschide **Documente**, apoi alege **Mai multe acțiuni → Protejează fișiere** în bara de sus. Alege **Criptează** sau **Decriptează**, apoi un fișier accesibil.

Pentru un fișier criptat cu parolă, cere parola expeditorului printr-un canal de încredere separat. Fișierul specifică dimensiunea cheii AES. Pentru fișierele RSA, conectează cardul care conține cheia de criptare a destinatarului, citește cardul și autorizează decriptarea cu PIN-ul său.

<GuideScreenshot src="/img/guide/android-tablet/ro/protect-menu-light.png" alt="Deschide protecția fișierelor" steps={[{"text": "În Documente, deschide meniul cu trei puncte și alege Protejează fișiere.", "x": 89.3, "y": 15}]} />

<GuideScreenshot src="/img/guide/android-tablet/ro/protect-decrypt-light.png" alt="Decriptează un fișier primit" steps={[{"text": "Alege Decriptează și selectează fișierul criptat primit.", "x": 42.5, "y": 28}, {"text": "Introdu parola primită de la expeditor în câmpul Parolă.", "x": 30.6, "y": 44}, {"text": "Alege Decriptează. Rezultatul nou este salvat în Documente.", "x": 45.9, "y": 94}]} />

<GuideScreenshot src="/img/guide/android-tablet/ro/protect-rsa-decrypt-light.png" alt="Decriptează cu cardul destinatarului" steps={[{"text": "Selectează fișierul criptat. Aplicația identifică formatul cu certificat RSA.", "x": 29.6, "y": 28}, {"text": "Conectează cardul care conține cheia privată a destinatarului. Citește cardul, apoi autorizează decriptarea cu PIN-ul său.", "x": 36.6, "y": 52}]} />

<GuideScreenshot src="/img/guide/android-tablet/ro/protect-decrypt-complete-light.png" alt="Fișier decriptat salvat" steps={[{"text": "Verifică numele fișierului salvat. Rezultatul este deja în Documente.", "x": 29.6, "y": 29}, {"text": "Alege Salvează ca… numai dacă dorești și o copie în alt loc.", "x": 45.5, "y": 84}, {"text": "Alege Închide pentru a reveni în aplicație. Fișierul salvat rămâne în Documente.", "x": 46.8, "y": 89}]} />

Deschide și verifică rezultatul salvat înainte de utilizare. Criptarea compatibilă MoldSign nu autentifică conținutul: decriptarea reușită nu dovedește singură integritatea sau parola corectă.

Alege **Criptează** sau **Decriptează**. Rezultatul este salvat automat în spațiul privat al aplicației și apare în **Documente → Documente semnate**. Alege **Închide** la final sau **Salvează ca…** pentru a-l exporta prin selectorul de fișiere Android. Originalul este păstrat.

Lista **Documente semnate** include și fișiere criptate sau decriptate. Identifică rezultatul după numele fișierului și eticheta operațiunii. Criptarea nu creează o semnătură digitală; fișierele criptate trebuie decriptate înainte de deschiderea sau verificarea conținutului.

## Semnează pe un computer

Tableta ta poate fi cititorul de carduri al unui computer pe care rulează eSemnBun pe macOS, Windows sau Linux. Computerul trimite doar ce este necesar pentru o semnătură: numele documentelor, site-ul, dacă cererea vine de la unul, și un hash criptografic. Documentele rămân pe computer, iar PIN-ul rămâne pe această tabletă.

1. Pe computer, deschide eSemnBun, apoi **Semnează**, alege **Telefon** și **Conectează un telefon…**. Computerul afișează un cod de conectare.
2. Pe această tabletă, deschide **Setări → Semnează pe un computer → Conectează un computer**. Aplicația explică faptul că folosește camera doar pentru a citi codul, apoi Android cere accesul la cameră. Îndreaptă camera spre cod. Nicio imagine nu este salvată sau trimisă. Un cod deschis din aplicația Cameră a dispozitivului ajunge în același loc.
3. În **Conectezi acest telefon la ‹computer›?** alege **Conectează**. Prima dată, Android cere **Dispozitive din apropiere**, numele său pentru accesul la Bluetooth: eSemnBun îl folosește doar pentru a primi cereri de semnare de la computerele conectate de tine. Conectează doar un computer pe care îl folosești chiar acum.
4. Tastează cele șase cifre pe care computerul le afișează acum.
5. **Cardul folosit** arată cardul cu care va semna computerul: cardul ales pentru semnare pe această tabletă. Cu NFC, dacă nu este afișat niciunul, alege **Citește cardul** și apropie cardul de tabletă. Cu un cititor USB, introdu cardul.
6. Ține eSemnBun deschis cât semnezi pe computer. Fiecare lot deschide foaia de PIN cu computerul, documentele și titularul cardului. Anulează pentru a refuza sau introdu PIN-ul (un PIN salvat este oferit ca de obicei), apoi apropie cardul de tabletă pentru fiecare document sau lasă-l în cititorul USB. PIN-ul este cerut o singură dată pentru un lot.

Un computer poate ajunge la această tabletă doar cât eSemnBun este deschis pe ecran. Când părăsești aplicația, legătura se încheie și PIN-ul lotului este uitat. Un PIN greșit nu este reîncercat automat niciodată; computerul află câte încercări au rămas. Conectarea unui computer nu este disponibilă în Modul demonstrativ.

Ce s-a semnat apare în istoricul aplicației ca **Semnat pentru ‹computer›**. Pentru a nu mai avea încredere într-un computer, deschide **Setări → Semnează pe un computer** și alege **Uită** în dreptul lui. Când uiți ultimul computer, se șterge și cheia de conectare de pe această tabletă.

### Trimite datele cardului pe computer

Ca să afișezi pe computer o fotografie salvată, selectează cardul respectiv pe acest dispozitiv. În aplicația desktop, alege **Telefon** și solicită datele cardului. Verifică numele computerului pe acest dispozitiv. Alege **Trimite o singură dată** și deblochează copia doar dacă vrei să îi trimiți fotografia și toate datele salvate, inclusiv IDNP-ul și adresa, dacă există. Computerul poate păstra o copie. Pentru acest transfer nu introduci PIN-ul de semnare și nu semnezi nimic.

## Cardul, fotografia și PIN-ul

Poți semna fără a scana versoul cardului. Pentru citirea fotografiei și a datelor personale nu ai nevoie de PIN-ul de semnare.

Deschide **Setări → Carduri și dispozitive**. După o semnare reușită, aplicația înregistrează cardul chiar dacă nu salvezi PIN-ul. Ca să adaugi un card fără să semnezi, apasă **Adaugă un card** dacă lista este goală sau **+** pentru încă un card. Pentru un card deja înregistrat, alege cardul și deschide **Fotografie și date**.

<GuideScreenshot src="/img/guide/android-tablet/ro/saved-cards.png" alt="Carduri salvate" caption="Carduri salvate" steps={[{"text": "Alege un card ca să vezi ce ai salvat pe dispozitiv.", "x": 18, "y": 16}]} />

### Citește și salvează

Scanează toate cele trei rânduri din partea de jos a versoului. Poți alege și o fotografie sau introduce manual cele trei valori de pe fața cardului. Verifică numărul documentului, data nașterii și **data expirării documentului**. Certificatul de semnare poate expira la altă dată.

**NFC.** Alege **Citește prin NFC** și ține cardul nemișcat lângă dispozitiv. Dacă aplicația cere să citească certificatul de semnare, apropie din nou același card. Certificatul asociază copia cu acel card de semnare.

**Cititor de carduri.** Conectează cititorul, introdu același card și alege **Citește prin cititor**. Lasă cardul în cititor până apare rezultatul.

Verifică previzualizarea. Apasă **Salvează cardul** pentru a păstra o copie protejată pe dispozitiv. **Închide** iese fără a salva. După salvare, deblochează copia ca să o vezi fără cardul fizic, să copiezi o valoare sau să exporți fotografia în Fișiere ori Poze. Fotografia exportată rămâne în afara aplicației.

<GuideScreenshot src="/img/guide/android-tablet/ro/identity.png" alt="Fotografia și datele documentului" caption="Fotografia și datele documentului" steps={[{"text": "Compară data expirării documentului cu data de pe card.", "x": 79, "y": 34}]} />

### Alege cardul și gestionează PIN-ul

Primul card cu certificat de semnare devine implicit. Deschide alt card înregistrat și apasă **Setează implicit**. **Semnează** și **Browser** folosesc aceeași metodă și același card. La semnare ai nevoie de cardul fizic.

După înregistrarea certificatului, deschide **PIN** și alege **Setează PIN-ul** pentru a salva PIN-ul de semnare pe care îl ai deja. PIN-ul de pe card rămâne neschimbat. Cardul îl verifică la semnare.

După actualizare, verifică lista înainte să adaugi din nou cardul. Dacă o copie mai veche nu are certificat de semnare, citește același card pentru a le asocia. Numele titularului nu identifică singur cardul.

Dacă ștergi PIN-ul salvat, păstrezi cardul și fotografia. Ștergerea copiei salvate elimină fotografia și datele personale. Dacă elimini cardul, ștergi și PIN-ul salvat și toate datele asociate de pe dispozitiv. Documentele semnate și fotografiile exportate rămân unde le-ai salvat.

### PIN-uri de token USB salvate

Când este disponibilă stocarea protejată, salvarea PIN-ului unui token nativ este opțională și rămâne dezactivată până o alegi. Datele salvate aparțin tokenului, certificatului și rolului PIN exact: **PIN utilizator** și **PIN de semnare** rămân separate chiar dacă valorile coincid. Verifică rolul și certificatul înainte de aprobare. Un PIN separat de semnare permite un document per operație. Gestionează sau șterge PIN-urile tokenurilor din pagina **Tokenuri USB** a setărilor, inclusiv cu tokenul deconectat. Ștergerea unui PIN salvat nu schimbă PIN-ul tokenului.

PIN-ul se salvează doar după o semnătură reușită. Reutilizarea necesită autentificarea pe dispozitiv când este disponibilă.

### Schimbă PIN-ul eID

Pentru un eID eligibil aflat într-un cititor conectat la acest dispozitiv, deschide **Opțiuni card → Schimbă PIN-ul** pentru cardul selectat. Acțiunea este disponibilă și din setările sau detaliile sale. Schimbarea PIN-ului tokenurilor nu este disponibilă în eSemnBun.
