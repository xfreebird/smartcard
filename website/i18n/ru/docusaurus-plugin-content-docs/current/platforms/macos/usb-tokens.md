---
title: "Подпишите USB-токеном — Mac"
sidebar_label: "Подпишите USB-токеном"
sidebar_position: 3
description: "Используйте ePass2003 или SafeNet eToken для подписи документов и входа на сайты."
pagination_prev: "platforms/macos/signing"
pagination_next: "platforms/macos/phone"
---

import GuideScreenshot from '@site/src/components/GuideScreenshot';

# Подпишите USB-токеном

Используйте ePass2003 или SafeNet eToken для подписи документов и входа на сайты.

<div className="guide-needs">

**Что понадобится**

- Токен ePass2003 или SafeNet eToken (IDPrime) с сертификатом подписи
- PIN токена

</div>

<GuideScreenshot src="/img/guide/macos/ru/sign-token.png" alt="Подпишите USB-токеном" steps={[{"x": 41.5, "y": 10.1, "w": 35.8, "h": 30.1, "text": "Проверьте имя на токене. Если подключено несколько, переключайтесь стрелкой или свайпом."}, {"x": 84.9, "y": 92.7, "w": 13.4, "h": 5.5, "text": "Добавьте документ и нажмите **Подписать**, как и с картой."}]} />

С токеном можно:

- [Подписывать документы](./signing.md)
- [Входить через MPass и подписывать на сайтах](./browser.md)
- [Сохранить или сменить PIN](./pin.md)

## Токен не появляется
1. Откройте настройки USB-токенов и проверьте, что **USB-токены** включены.
2. Выньте токен, подождите несколько секунд и вставьте снова.
3. Проверьте, есть ли ваша модель в списке [поддерживаемых устройств](/devices/). Два токена с одинаковым названием могут работать по-разному.

<GuideScreenshot src="/img/guide/macos/ru/tokens.png" alt="Токен не появляется" steps={[{"x": 5.36, "y": 13.69, "w": 13.93, "h": 1.64, "text": "Включите поддержку USB-токенов."}]} />
