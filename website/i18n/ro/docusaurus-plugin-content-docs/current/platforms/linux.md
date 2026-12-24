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

Instalează pachetul desktop pentru distribuția și arhitectura ta din [Descărcări](/downloads/), apoi deschide eSemnBun din meniul de aplicații. Pachetele desktop DEB/RPM/Flatpak deschid aplicația grafică; depozitele și arhivele CLI instalează instrumentele de terminal. Consultă [ghidul CLI Linux](./linux-cli.md) pentru comenzile din terminal. Ubuntu 24.04/Fedora sunt platforme desktop acceptate; verifică cerințele pachetului. Folosește un cititor USB compatibil sau un [telefon asociat](./linux/signing.md) cu NFC. Cheia privată rămâne pe card.

Sistemul necesită PC/SC și un driver CCID. Ubuntu: `sudo apt install pcscd libccid`. Fedora: `sudo dnf install pcsc-lite pcsc-lite-ccid`. Activează socketul cu `sudo systemctl enable --now pcscd.socket`. Rulează aplicația în sesiunea grafică; politica de acces prin SSH poate fi diferită.
