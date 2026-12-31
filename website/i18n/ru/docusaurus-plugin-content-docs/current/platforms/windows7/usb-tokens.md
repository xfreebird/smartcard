---
title: "Подпишите USB-токеном — Windows 7, 8 и 8.1"
sidebar_label: "Подпишите USB-токеном"
sidebar_position: 3
description: "Используйте ePass2003 или SafeNet eToken для подписи документов и входа на сайты."
pagination_prev: "platforms/windows7/signing"
pagination_next: "platforms/windows7/phone"
---

import GuideScreenshot from '@site/src/components/GuideScreenshot';

# Подпишите USB-токеном

Используйте ePass2003 или SafeNet eToken для подписи документов и входа на сайты.

<div className="guide-needs">

**Что понадобится**

- Токен ePass2003 или SafeNet eToken (IDPrime) с сертификатом подписи
- PIN токена

</div>

> **SafeNet в Windows 7 требует свой драйвер.** Если его нет, приложение сообщит об этом и даст ссылку для загрузки.

<GuideScreenshot src="/img/guide/windows7/ru/sign-token.png" alt="Подпишите USB-токеном" steps={[{"x": 43.9, "y": 17.3, "w": 30.7, "h": 26.2, "text": "Проверьте имя на токене. Если подключено несколько, переключайтесь стрелкой или свайпом."}, {"x": 81, "y": 92.2, "w": 16.3, "h": 5.4, "text": "Добавьте документ и нажмите **Подписать**, как и с картой."}]} />

С токеном можно:

- [Подписывать документы](./signing.md)
- [Входить через MPass и подписывать на сайтах](./browser.md)
- [Сохранить или сменить PIN](./pin.md)

## Токен не появляется
1. Откройте настройки USB-токенов и проверьте, что **USB-токены** включены.
2. Выньте токен, подождите несколько секунд и вставьте снова.
3. Проверьте, есть ли ваша модель в списке [поддерживаемых устройств](/devices/). Два токена с одинаковым названием могут работать по-разному.

<GuideScreenshot src="/img/guide/windows7/ru/tokens.png" alt="Токен не появляется" steps={[{"x": 25.7, "y": 26.2, "w": 64.8, "h": 9.2, "text": "Включите поддержку USB-токенов."}]} />
