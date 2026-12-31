---
title: "Подпишите USB-токеном — iPhone"
sidebar_label: "Подпишите USB-токеном"
sidebar_position: 3
description: "Используйте ePass2003 или SafeNet eToken для подписи документов и входа на сайты."
pagination_prev: "platforms/ios/signing"
pagination_next: "platforms/ios/computer"
---

import GuideScreenshot from '@site/src/components/GuideScreenshot';

# Подпишите USB-токеном

Используйте ePass2003 или SafeNet eToken для подписи документов и входа на сайты.

<div className="guide-needs">

**Что понадобится**

- Токен ePass2003 или SafeNet eToken (IDPrime) с сертификатом подписи
- PIN токена

</div>

Подключите токен к порту USB, при необходимости через переходник, и выберите **Картридер или USB-токен** в разделе **Подписать**.

<GuideScreenshot src="/img/guide/iphone/ru/sign-token.png" alt="Подпишите USB-токеном" steps={[{"x": 6, "y": 57, "w": 88, "h": 6.5, "text": "Проверьте имя на токене. Если подключено несколько, переключайтесь стрелкой или свайпом."}, {"x": 6, "y": 82, "w": 88, "h": 7, "text": "Добавьте документ и нажмите **Продолжить**, как и с картой."}]} />

С токеном можно:

- [Подписывать документы](./signing.md)
- [Входить через MPass и подписывать на сайтах](./browser.md)
- [Сохранить или сменить PIN](./pin.md)

## Токен не появляется
1. Откройте настройки USB-токенов и проверьте, что **USB-токены** включены.
2. Выньте токен, подождите несколько секунд и вставьте снова.
3. Проверьте, есть ли ваша модель в списке [поддерживаемых устройств](/devices/). Два токена с одинаковым названием могут работать по-разному.

<GuideScreenshot src="/img/guide/iphone/ru/tokens.png" alt="Токен не появляется" steps={[{"x": 6, "y": 19.5, "w": 88, "h": 11.5, "text": "Включите поддержку USB-токенов."}]} />
