---
title: "Начало работы — Windows · Командная строка (CLI)"
sidebar_label: "Начало работы"
description: "Установите приложение, подключите считыватель и выберите карту."
pagination_prev: "platforms/windows-cli"
pagination_next: "platforms/windows-cli/signing"
---

import GuideScreenshot from '@site/src/components/GuideScreenshot';

# Начало работы — Windows · Командная строка (CLI)

[Все руководства платформы](../windows-cli.md)

Установите приложение, подключите считыватель и выберите карту.

## Установите и проверьте доступные возможности

Выберите пакет CLI на [странице загрузок](/downloads/). В примере используется Scoop.

<GuideScreenshot src="/img/guide/windows-cli/ru/install.svg" alt="Проверка установленной версии CLI" caption="Проверка установленной версии CLI" steps={[{"text": "Проверьте список доступных команд.", "x": 5, "y": 71.3}]} />

```powershell
scoop bucket add esemnbun https://github.com/xfreebird/homebrew-utils
scoop install esemnbun/esemnbun-cli
Get-Command esemnbun
esemnbun version
esemnbun capabilities --json
```

Для Chocolatey загрузите файл проекта `.nupkg` в пустую папку и выполните там `choco install esemnbun-cli --source . --yes`.

Для подписания на сайтах включите подключение браузера в приложении Windows.

## Найдите считыватель и проверьте сертификат

Вставьте карту и замените `Reader A` точным именем считывателя. Перед подписанием проверьте владельца, срок действия и отпечаток SHA-256. Команда `cert` читает открытый сертификат подписи без PIN.

<GuideScreenshot src="/img/guide/windows-cli/ru/reader.svg" alt="Выбор считывателя" caption="Выбор считывателя" steps={[{"text": "Укажите новое имя файла сертификата.", "x": 5, "y": 65.1}]} />

```powershell
esemnbun readers
esemnbun cert --reader "Reader A" --out leaf.der
```

### Чтение фотографии и данных карты

Этот шаг необязателен и не влияет на подписание. Команда `card` запрашивает номер документа, дату рождения и срок действия карты. Введите даты в формате `ДД ММ ГГГГ`. PIN для подписи не нужен. Используйте приватный терминал, поскольку результат содержит личные данные.

```powershell
esemnbun card --reader "Reader A" --photo-out portrait.bin
```

Чтобы пропустить экспорт, уберите `--photo-out`. Укажите новый файл. Изображение сохраняется в исходном формате JPEG или JPEG 2000. Для `--mrz-stdin` передайте три значения через стандартный ввод в том же порядке, каждое с новой строки.

### Если считыватель не отвечает

Выполните `esemnbun probe` для диагностики без изменений на карте. Параметр `--experimental-tokens` включает распознавание известных семейств USB-токенов. Само распознавание не включает подписание.
