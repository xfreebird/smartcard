---
title: "Проверьте подпись — Mac · Командная строка (CLI)"
sidebar_label: "Проверьте подпись"
description: "Проверьте подпись PDF или XML без подключения к сети и узнайте код завершения."
pagination_prev: "platforms/macos-cli/signing"
pagination_next: "platforms/macos-cli/mcp"
---

import GuideScreenshot from '@site/src/components/GuideScreenshot';

# Проверьте подпись — Mac · Командная строка (CLI)

[Все руководства платформы](../macos-cli.md) · [Установка и подключение считывателя](./setup.md)

Проверьте подпись PDF или XML без подключения к сети и узнайте код завершения.

## Проверьте документ и результат

Для отделённой подписи XML укажите папку с неизменённым оригиналом. Автономная проверка использует доступные сертификаты и не устанавливает текущий статус отзыва.

<GuideScreenshot src="/img/guide/macos-cli/ru/verify.svg" alt="Автономная проверка" caption="Автономная проверка" steps={[{"text": "Проверьте статус в результате JSON.", "x": 5, "y": 71.3}]} />

```sh
esemnbun verify Signed.pdf
esemnbun verify Declaration.xml Originals
esemnbun verify --json Signed.pdf
```

<GuideScreenshot src="/img/guide/macos-cli/ru/unsigned.svg" alt="Пример PDF без подписи" caption="Пример PDF без подписи" steps={[{"text": "Подпись не найдена.", "x": 5, "y": 65.1}]} />

Проверьте `data.status`, даже если `ok` равно true. Для `valid` и `unconfirmed` код выхода равен 0. Во втором случае доверие не подтверждено. Для `invalid`, `incomplete` и `no_recognized_signature` код равен 2. При `incomplete` сначала проверьте оригиналы. Код 1 означает ошибку ввода или выполнения.
