---
title: "Подпишите USB-токеном — Linux"
sidebar_label: "Подпишите USB-токеном"
sidebar_position: 3
description: "Используйте ePass2003 или SafeNet eToken для подписи документов и входа на сайты."
pagination_prev: "platforms/linux/signing"
pagination_next: "platforms/linux/phone"
---

import GuideScreenshot from '@site/src/components/GuideScreenshot';

# Подпишите USB-токеном

Используйте ePass2003 или SafeNet eToken для подписи документов и входа на сайты.

<div className="guide-needs">

**Что понадобится**

- Токен ePass2003 или SafeNet eToken (IDPrime) с сертификатом подписи
- PIN токена

</div>

<GuideScreenshot src="/img/guide/linux/ru/sign-token.png" alt="Подпишите USB-токеном" steps={[{"x": 36.3, "y": 6.8, "w": 27.3, "h": 25.5, "text": "Проверьте имя на токене. Если подключено несколько, переключайтесь стрелкой или свайпом."}, {"x": 87.5, "y": 92.8, "w": 12.0, "h": 5.9, "text": "Добавьте документ и нажмите **Подписать**, как и с картой."}]} />

С токеном можно:

- [Подписывать документы](./signing.md)
- [Входить через MPass и подписывать на сайтах](./browser.md)
- [Сохранить или сменить PIN](./pin.md)

## Токен не появляется
1. Откройте настройки USB-токенов и проверьте, что **USB-токены** включены.
2. Выньте токен, подождите несколько секунд и вставьте снова.
3. Проверьте, есть ли ваша модель в списке [поддерживаемых устройств](/devices/). Два токена с одинаковым названием могут работать по-разному.

<GuideScreenshot src="/img/guide/linux/ru/tokens.png" alt="Токен не появляется" steps={[{"x": 30, "y": 23.3, "w": 40, "h": 10.8, "text": "Включите поддержку USB-токенов."}]} />
