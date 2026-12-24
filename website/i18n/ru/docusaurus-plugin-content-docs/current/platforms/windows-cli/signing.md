---
title: "Подпишите документы — Windows · Командная строка (CLI)"
sidebar_label: "Подпишите документы"
description: "Подпишите PDF с видимым штампом или без него либо создайте подпись XML."
pagination_prev: "platforms/windows-cli/setup"
pagination_next: "platforms/windows-cli/verification"
---

import GuideScreenshot from '@site/src/components/GuideScreenshot';

# Подпишите документы — Windows · Командная строка (CLI)

[Все руководства платформы](../windows-cli.md) · [Установка и подключение считывателя](./setup.md)

Подпишите PDF с видимым штампом или без него либо создайте подпись XML.

## Подписание PDF и создание подписи XML

Проверьте исходный файл и выберите новое имя для результата. Введите PIN подписи в терминале. Цифры не отображаются. Формат подписи PDF — PAdES-T. Если путь для результата не указан, CLI добавляет `-semnat.pdf` к имени без расширения.

<GuideScreenshot src="/img/guide/windows-cli/ru/sign.svg" alt="Два способа подписания" caption="Два способа подписания" steps={[{"text": "Сохраните оригинал вместе с отделённой подписью XML.", "x": 5, "y": 65.1}]} />

```powershell
esemnbun sign Contract.pdf Signed.pdf --stamp all --stamp-at 0.1,0.8,0.3
esemnbun xades XAdES-T Declaration.txt Declaration.xml
```

Для XML выберите `XAdES-BES`, `XAdES-T` с меткой времени или `XAdES-C` со ссылками на сертификаты и сведения об отзыве. Для T и C нужен интернет. Чтобы включить оригинал в XML, добавьте `--enveloping`. По умолчанию используется SHA-256.

### Расположение штампа

```powershell
esemnbun sign Contract.pdf Marked.pdf --stamp 1,3-5 --stamp-at-page 3,0.15,0.7,0.32 --stamp-emblem logo.png --stamp-language ru
```

Для `--stamp` укажите `all`, `last` или номера страниц начиная с 1. `--stamp-at` задаёт x, y и необязательную ширину в долях размеров страницы от верхнего левого угла. Для каждой отдельной позиции повторите `--stamp-at-page`, указав сначала номер страницы. На альбомных страницах пропорции штампа сохраняются. Выберите `coat-of-arms`, `none` или файл PNG, JPEG либо простой SVG. `--stamp-no-app-name` скрывает название приложения. Параметр `--reason` принимает `standard`, `approved`, `endorsed` или свой текст.
