---
title: "Альтернатива MoldSign для Linux — электронная подпись"
description: "eSemnBun для Linux и ID-карты Молдовы. Подписывайте PDF через считыватель или телефон, проверяйте подписи, управляйте картами и запросами MCP."
sidebar_label: "Linux"
hide_table_of_contents: true
pagination_prev: null
pagination_next: "platforms/linux/setup"
---

import GuideDirectory from '@site/src/components/GuideDirectory';
import GuideAnchorRedirect from '@site/src/components/GuideAnchorRedirect';

# Альтернатива MoldSign для Linux — электронная подпись

**eSemnBun — независимая альтернатива MoldSign для Linux.** Подписывайте через считыватель или [сопряжённый телефон](./linux/signing.md). В разделе [сохранённых карт](./linux/saved-cards.md) можно проверить сертификат или добавить фотографию. [Запросы MCP](../integrations/mcp-agents.md) принимает настольное приложение. Для терминала отдельно установите [CLI для Linux](./linux-cli.md). eSemnBun не связан со STISC.

Выберите задачу. Для каждой есть отдельное краткое иллюстрированное руководство.

<GuideDirectory platform="linux" />
<GuideAnchorRedirect platform="linux" />

## Перед началом

Для подписания нужны ID-карта и PIN подписи. Сохранять фотографию необязательно. Проверять документы можно без карты.

Установите настольный пакет для вашей системы и архитектуры из раздела [Загрузки](/downloads/), затем откройте приложение из меню. Настольные DEB/RPM/Flatpak запускают графическое приложение; репозитории и архивы CLI устанавливают терминальные инструменты. См. [руководство Linux CLI](./linux-cli.md) для работы в терминале. Ubuntu 24.04/Fedora — поддерживаемые настольные системы; проверяйте требования пакета. Используйте совместимый USB-считыватель или [подключённый телефон](./linux/signing.md) с NFC. Закрытый ключ остаётся на карте.

Нужны PC/SC и драйвер CCID. Ubuntu: `sudo apt install pcscd libccid`. Fedora: `sudo dnf install pcsc-lite pcsc-lite-ccid`. Включите сокет: `sudo systemctl enable --now pcscd.socket`. Запускайте приложение в графической сессии; политика доступа через SSH может отличаться.
