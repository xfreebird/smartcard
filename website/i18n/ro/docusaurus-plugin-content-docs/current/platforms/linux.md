---
title: "Alternativă MoldSign pentru Linux — semnătură electronică"
description: "Folosește cartea de identitate din Moldova cu eSemnBun pentru Linux. Semnează prin cititor sau telefon, verifică semnături și gestionează cardurile salvate și cererile MCP."
sidebar_label: "Linux"
hide_table_of_contents: true
pagination_prev: null
pagination_next: "platforms/linux/setup"
---

import GuideDirectory from '@site/src/components/GuideDirectory';
import GuideAnchorRedirect from '@site/src/components/GuideAnchorRedirect';

# Alternativă MoldSign pentru Linux — semnătură electronică

**eSemnBun este o alternativă independentă la MoldSign pentru Linux.** Semnează cu un cititor sau cu un [telefon asociat](./linux/signing.md). În [Carduri salvate](./linux/saved-cards.md) poți verifica certificatul sau adăuga fotografia. Aplicația desktop gestionează [cererile MCP](../integrations/mcp-agents.md). Pentru terminal instalează separat [CLI pentru Linux](./linux-cli.md). eSemnBun nu este afiliat cu STISC.

Alege ce vrei să faci. Fiecare activitate are un ghid ilustrat separat.

<GuideDirectory platform="linux" />
<GuideAnchorRedirect platform="linux" />

## Înainte de a începe

Pentru semnare ai nevoie de cartea de identitate și de PIN-ul de semnare. Salvarea fotografiei este opțională. Poți verifica documente fără card.

Instalează pachetul desktop x86-64 pentru distribuția ta din [Descărcări](/downloads/), apoi deschide eSemnBun din meniul de aplicații. Pachetele desktop DEB/RPM/Flatpak deschid aplicația grafică; depozitele și arhivele CLI instalează instrumentele de terminal. Consultă [ghidul CLI Linux](./linux-cli.md) pentru comenzile din terminal. Folosește un cititor USB compatibil sau un [telefon asociat](./linux/signing.md) cu NFC. Cheia privată rămâne pe card.

Sistemul necesită PC/SC și un driver CCID. Ubuntu: `sudo apt install pcscd libccid`. Fedora: `sudo dnf install pcsc-lite pcsc-lite-ccid`. Activează socketul cu `sudo systemctl enable --now pcscd.socket`. Rulează aplicația în sesiunea grafică; politica de acces prin SSH poate fi diferită.

**Cerințe minime pentru descărcările 0.2.21 x86-64**

| Ediție | Sistem sau mediu de execuție minim |
| --- | --- |
| Aplicație desktop DEB nativă | Ubuntu 24.04+ / Debian 13+; GTK 4.14+, libadwaita 1.5+ și WebKitGTK 6.0 |
| Aplicație desktop RPM nativă | Fedora 40+ |
| CLI DEB / RPM | Ubuntu 24.04+ / Debian 13+ (DEB); Fedora 39+ (RPM) |
| CLI TAR.GZ | glibc 2.38+, libstdc++ cu GLIBCXX 3.4.30+, OpenSSL 3, zlib și pcsc-lite (`libpcsclite.so.1`); nu este pentru Alpine/musl |
| Depozitul Arch pentru CLI al proiectului | glibc 2.39+ |
| Aplicație desktop Flatpak | Flatpak și mediul de execuție GNOME 51, plus PC/SC pe gazdă. Versiunea minimă a distribuției gazdă nu a fost verificată. |

Toate descărcările Linux publicate sunt doar x86-64. Acestea sunt cerințele pachetelor și bibliotecilor verificate în descărcările publicate 0.2.21, nu o listă de teste pentru fiecare versiune de distribuție. Compilarea din surse poate avea alte cerințe.
