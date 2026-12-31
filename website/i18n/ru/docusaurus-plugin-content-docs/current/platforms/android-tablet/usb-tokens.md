---
title: "Подпишите USB-токеном — Планшет Android"
sidebar_label: "Подпишите USB-токеном"
sidebar_position: 3
description: "Используйте ePass2003 или SafeNet eToken для подписи документов и входа на сайты."
pagination_prev: "platforms/android-tablet/signing"
pagination_next: "platforms/android-tablet/computer"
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
Android попросит разрешение на использование токена. Разрешите.

<GuideScreenshot src="/img/guide/android-tablet/ru/sign-token.png" alt="Подпишите USB-токеном" steps={[{"x": 38.5, "y": 56.3, "w": 31.0, "h": 31.0, "text": "Проверьте имя на токене. Если подключено несколько, переключайтесь стрелкой или свайпом."}, {"x": 31, "y": 90.5, "w": 45.5, "h": 9.0, "text": "Добавьте документ и нажмите **Продолжить**, как и с картой."}]} />

С токеном можно:

- [Подписывать документы](./signing.md)
- [Входить через MPass и подписывать на сайтах](./browser.md)
- [Сохранить или сменить PIN](./pin.md)

## Токен не появляется
1. Откройте настройки USB-токенов и проверьте, что **USB-токены** включены.
2. Выньте токен, подождите несколько секунд и вставьте снова.
3. Проверьте, есть ли ваша модель в списке [поддерживаемых устройств](/devices/). Два токена с одинаковым названием могут работать по-разному.

<GuideScreenshot src="/img/guide/android-tablet/ru/tokens.png" alt="Токен не появляется" steps={[{"x": 30.5, "y": 21, "w": 46.0, "h": 9.5, "text": "Включите поддержку USB-токенов."}]} />
