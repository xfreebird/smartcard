---
title: "Сохраните или смените PIN — Телефон Android"
sidebar_label: "Сохраните или смените PIN"
sidebar_position: 8
description: "Подписывайте, не вводя PIN каждый раз, или смените PIN карты или токена."
pagination_prev: "platforms/android/browser"
pagination_next: "platforms/android/saved-cards"
---

import GuideScreenshot from '@site/src/components/GuideScreenshot';
import GuideAnimation from '@site/src/components/GuideAnimation';

# Сохраните или смените PIN

Подписывайте, не вводя PIN каждый раз, или смените PIN карты или токена.

<div className="guide-needs">

**Что понадобится**

- Текущий PIN
- Для смены PIN: карта в USB-считывателе, не через NFC

</div>

<GuideAnimation src="/img/guide/android-phone/ru/pin.gif" alt="Подписывайте, не вводя PIN каждый раз, или смените PIN карты или токена." />

## Сохраните PIN на этом устройстве
При подписании включите **Запомнить PIN-код** перед подтверждением. В следующий раз подтвердите отпечатком, лицом или паролем устройства.

<GuideScreenshot src="/img/guide/android-phone/ru/pin.png" alt="Сохраните PIN на этом устройстве" steps={[{"x": 7.5, "y": 57, "w": 85.0, "h": 8.3, "text": "Сохраните PIN на этом устройстве под защитой."}]} />

Сохранение PIN здесь не меняет его на карте. Удалить его можно в любой момент в [сохранённых картах](./saved-cards.md) или в настройках USB-токенов.

## Смените PIN
Подключите карту или токен, откройте его меню **⋯** и выберите смену PIN.

<GuideScreenshot src="/img/guide/android-phone/ru/pin-change.png" alt="Смените PIN" steps={[{"x": 9.35, "y": 42.44, "w": 19.35, "h": 1.45, "text": "Введите PIN, который используете сейчас."}, {"x": 9.33, "y": 51.09, "w": 15.87, "h": 1.46, "text": "Введите новый PIN и повторите его."}, {"x": 51.37, "y": 93.02, "w": 38.24, "h": 3.81, "text": "Подтвердите и не отключайте карту или токен до конца."}]} />

<GuideScreenshot src="/img/guide/android-phone/ru/pin-changed.png" alt="Смените PIN" steps={[]} />

| Устройство | Новый PIN |
| --- | --- |
| Удостоверение личности | Ровно 8 цифр |
| Токен ePass2003 или SafeNet | От 8 до 16 цифр |

Если PIN был сохранён здесь, eSemnBun удалит старый. Сохраните новый, когда приложение предложит.

## Забыли PIN или он заблокирован?
eSemnBun не может разблокировать PIN. Не угадывайте: каждая неверная попытка приближает блокировку карты.
- **Удостоверение личности:** обратитесь в центр государственных услуг, который выдаёт удостоверения.
- **USB-токен:** обратитесь в компанию, которая его выдала.
