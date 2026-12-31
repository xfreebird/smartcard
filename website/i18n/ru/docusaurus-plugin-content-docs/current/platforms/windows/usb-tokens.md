---
title: "Подпишите USB-токеном — Windows"
sidebar_label: "Подпишите USB-токеном"
sidebar_position: 3
description: "Используйте ePass2003 или SafeNet eToken для подписи документов и входа на сайты."
pagination_prev: "platforms/windows/signing"
pagination_next: "platforms/windows/phone"
---

import GuideScreenshot from '@site/src/components/GuideScreenshot';

# Подпишите USB-токеном

Используйте ePass2003 или SafeNet eToken для подписи документов и входа на сайты.

<div className="guide-needs">

**Что понадобится**

- Токен ePass2003 или SafeNet eToken (IDPrime) с сертификатом подписи
- PIN токена

</div>

<GuideScreenshot src="/img/guide/windows/ru/sign-token.png" alt="Подпишите USB-токеном" steps={[{"x": 43.3, "y": 18.8, "w": 30.6, "h": 28.4, "text": "Проверьте имя на токене. Если подключено несколько, переключайтесь стрелкой или свайпом."}, {"x": 82.8, "y": 93.8, "w": 14.8, "h": 4.8, "text": "Добавьте документ и нажмите **Подписать**, как и с картой."}]} />

С токеном можно:

- [Подписывать документы](./signing.md)
- [Входить через MPass и подписывать на сайтах](./browser.md)
- [Сохранить или сменить PIN](./pin.md)

## Токен не появляется
1. Откройте настройки USB-токенов и проверьте, что **USB-токены** включены.
2. Выньте токен, подождите несколько секунд и вставьте снова.
3. Проверьте, есть ли ваша модель в списке [поддерживаемых устройств](/devices/). Два токена с одинаковым названием могут работать по-разному.

<GuideScreenshot src="/img/guide/windows/ru/tokens.png" alt="Токен не появляется" steps={[{"x": 25.7, "y": 19.2, "w": 12.0, "h": 8.0, "text": "Включите поддержку USB-токенов."}]} />
