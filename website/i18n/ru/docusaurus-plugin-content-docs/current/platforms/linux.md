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

Установите настольный пакет x86-64 для вашей системы из раздела [Загрузки](/downloads/), затем откройте приложение из меню. Настольные DEB/RPM/Flatpak запускают графическое приложение; репозитории и архивы CLI устанавливают терминальные инструменты. См. [руководство Linux CLI](./linux-cli.md) для работы в терминале. Используйте совместимый USB-считыватель или [подключённый телефон](./linux/signing.md) с NFC. Закрытый ключ остаётся на карте.

Нужны PC/SC и драйвер CCID. Ubuntu: `sudo apt install pcscd libccid`. Fedora: `sudo dnf install pcsc-lite pcsc-lite-ccid`. Включите сокет: `sudo systemctl enable --now pcscd.socket`. Запускайте приложение в графической сессии; политика доступа через SSH может отличаться.

**Минимальные требования для загрузок 0.2.21 x86-64**

| Пакет | Минимальная система или среда |
| --- | --- |
| Нативное настольное приложение DEB | Ubuntu 24.04+ / Debian 13+; GTK 4.14+, libadwaita 1.5+ и WebKitGTK 6.0 |
| Нативное настольное приложение RPM | Fedora 40+ |
| CLI DEB / RPM | Ubuntu 24.04+ / Debian 13+ (DEB); Fedora 39+ (RPM) |
| CLI TAR.GZ | glibc 2.38+, libstdc++ с GLIBCXX 3.4.30+, OpenSSL 3, zlib и pcsc-lite (`libpcsclite.so.1`); не для Alpine/musl |
| CLI-пакет из Arch-репозитория проекта | glibc 2.39+ |
| Настольное приложение Flatpak | Flatpak и среда выполнения GNOME 51, а также PC/SC в основной системе. Минимальная версия основной системы не проверена. |

Все опубликованные загрузки Linux доступны только для x86-64. Это требования пакетов и библиотек, проверенные в опубликованных загрузках 0.2.21, а не тестовая матрица всех версий дистрибутивов. Сборка из исходников может иметь другие требования.
