---
title: "Начало работы — Linux · Командная строка (CLI)"
sidebar_label: "Начало работы"
description: "Установите приложение, подключите считыватель и выберите карту."
pagination_prev: "platforms/linux-cli"
pagination_next: "platforms/linux-cli/signing"
---

import GuideScreenshot from '@site/src/components/GuideScreenshot';

# Начало работы — Linux · Командная строка (CLI)

[Все руководства платформы](../linux-cli.md)

Установите приложение, подключите считыватель и выберите карту.

## Установите и проверьте доступные возможности

Готовый CLI собран для x86-64 и, начиная с версии 0.2.28.1, для ARM64. Он требует Ubuntu 24.04+ или Debian 13+ для DEB и Fedora 39+ для RPM. Архиву TAR.GZ нужны glibc 2.38+, libstdc++ с GLIBCXX 3.4.30+, OpenSSL 3, libxml2, zlib и pcsc-lite (`libpcsclite.so.1`). Это не сборка для Alpine/musl. У пакета из Arch-репозитория проекта свой минимум: glibc 2.39+.

Это самые старые версии библиотек, с которыми работают пакеты. Сборка из исходников может иметь другие требования.

Выберите пакет CLI на [странице загрузок](/downloads/). В примере используется APT.

Сначала подключите подписанный репозиторий. В Ubuntu установите `pcscd` и `libccid`. В Fedora установите `pcsc-lite` и `pcsc-lite-ccid`, используйте `dnf`. Включите `pcscd.socket`.

<GuideScreenshot src="/img/guide/linux-cli/ru/install.svg" alt="Проверка установленной версии CLI" caption="Проверка установленной версии CLI" steps={[{"text": "Проверьте список доступных команд.", "x": 5, "y": 71.3}]} />

```sh
sudo apt install esemnbun-cli
command -v esemnbun
esemnbun version
esemnbun capabilities --json
```

## Найдите считыватель и проверьте сертификат

Вставьте карту и замените `Reader A` точным именем считывателя. Перед подписанием проверьте владельца, срок действия и отпечаток SHA-256. Команда `cert` читает открытый сертификат подписи без PIN.

<GuideScreenshot src="/img/guide/linux-cli/ru/reader.svg" alt="Выбор считывателя" caption="Выбор считывателя" steps={[{"text": "Укажите новое имя файла сертификата.", "x": 5, "y": 65.1}]} />

```sh
esemnbun readers
esemnbun cert --reader "Reader A" --out leaf.der
```

### Чтение фотографии и данных карты

Этот шаг необязателен и не влияет на подписание. Команда `card` запрашивает номер документа, дату рождения и срок действия карты. Введите даты в формате `ДД ММ ГГГГ`. PIN для подписи не нужен. Используйте приватный терминал, поскольку результат содержит личные данные.

```sh
esemnbun card --reader "Reader A" --photo-out portrait.bin
```

Чтобы пропустить экспорт, уберите `--photo-out`. Укажите новый файл. Изображение сохраняется в исходном формате JPEG или JPEG 2000. Для `--mrz-stdin` передайте три значения через стандартный ввод в том же порядке, каждое с новой строки.

### Если считыватель не отвечает

Выполните `esemnbun probe` для диагностики без изменений на карте. Распознавание не подтверждает поддержку подписи; используйте селектор поддерживаемого профиля.

### USB-токены

Выберите токен с помощью `--epass2003` или `--safenet`. Сначала выведите его сертификаты командой `cert`, затем подпишите, указав точное имя считывателя и показанный отпечаток SHA-256. `--safenet` подходит для моделей SafeNet eToken IDPrime. Смотрите [поддерживаемые устройства](/devices/).

```sh
esemnbun cert --epass2003 --reader "Token Reader"
esemnbun sign Contract.pdf Signed.pdf --epass2003 --reader "Token Reader" \
  --signing-certificate "<64 hexadecimal digits from cert>"
```

Чтобы узнать число оставшихся попыток или сменить PIN токена, используйте те же параметры:

```sh
esemnbun pin status --safenet --reader "Token Reader" \
  --signing-certificate "<64 hexadecimal digits from cert>"
esemnbun pin change --safenet --reader "Token Reader" \
  --signing-certificate "<64 hexadecimal digits from cert>"
```

Для токена SafeNet IDPrime используйте `--safenet` и при выводе сертификатов, и при подписи. Разрешён только один селектор токена. CLI запрашивает PIN токена скрытым вводом или принимает явный `--pin-stdin`; он игнорирует `MSIGN_PIN` для токенов и не использует сохранённые PIN настольного приложения. При ошибке или неопределённом результате остановитесь; автоматического повтора нет.

Необязательные пути SafeNet Java и ACS CryptoMate64 с установленными клиентами остаются экспериментальными: используйте `--safenet-client` или `--cryptomate-client` вместе с явным `--experimental-tokens` в каждой команде сертификата или подписи. Совместимое ПО должно быть уже установлено. Проверьте [профили и ограничения платформ](/devices/).
