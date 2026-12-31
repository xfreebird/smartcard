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

<GuideScreenshot src="/img/guide/macos/ru/sign-token.png" alt="Подпишите USB-токеном" steps={[{"text": "Проверьте имя на токене. Если подключено несколько, переключайтесь стрелкой или свайпом."}, {"x": 6.94, "y": 1.15, "w": 12.21, "h": 4.44, "text": "Добавьте документ и нажмите Подписать, как и с картой."}]} />

С токеном можно:

- [Подписывать документы](./signing.md)
- [Входить через MPass и подписывать на сайтах](./browser.md)
- [Сохранить или сменить PIN](./pin.md)

## Токен не появляется
1. Откройте настройки USB-токенов и проверьте, что **USB-токены** включены.
2. Выньте токен, подождите несколько секунд и вставьте снова.
3. Проверьте, есть ли ваша модель в списке [поддерживаемых устройств](/devices/). Два токена с одинаковым названием могут работать по-разному.

1. Включите поддержку USB-токенов.
