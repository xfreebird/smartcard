---
title: "Сохраните или смените PIN — Планшет Android"
sidebar_label: "Сохраните или смените PIN"
sidebar_position: 8
description: "Подписывайте, не вводя PIN каждый раз, или смените PIN карты или токена."
pagination_prev: "platforms/android-tablet/browser"
pagination_next: "platforms/android-tablet/saved-cards"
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

<GuideAnimation src="/img/guide/android-tablet/ru/pin.gif" alt="Подписывайте, не вводя PIN каждый раз, или смените PIN карты или токена." />

## Сохраните PIN на этом устройстве
При подписании включите **Запомнить PIN-код** перед подтверждением. В следующий раз подтвердите отпечатком, лицом или паролем устройства.

<GuideScreenshot src="/img/guide/android-tablet/ru/pin.png" alt="Сохраните PIN на этом устройстве" steps={[{"x": 29, "y": 58.7, "w": 42, "h": 7.7, "text": "Сохраните PIN на этом устройстве под защитой."}]} />

Сохранение PIN здесь не меняет его на карте. Удалить его можно в любой момент в [сохранённых картах](./saved-cards.md) или в настройках USB-токенов.

## Смените PIN
Подключите карту или токен, откройте его меню **⋯** и выберите смену PIN.

<GuideScreenshot src="/img/guide/android-tablet/ru/pin-change.png" alt="Смените PIN" steps={[{"x": 30.81, "y": 30, "w": 6.4, "h": 1.67, "text": "Введите PIN, который используете сейчас."}, {"x": 30.66, "y": 39.92, "w": 5.69, "h": 2.01, "text": "Введите новый PIN и повторите его."}, {"x": 55.17, "y": 87.64, "w": 14.51, "h": 4.11, "text": "Подтвердите и не отключайте карту или токен до конца."}]} />

<GuideScreenshot src="/img/guide/android-tablet/ru/pin-changed.png" alt="Смените PIN" steps={[]} />

| Устройство | Новый PIN |
| --- | --- |
| Удостоверение личности | Ровно 8 цифр |
| Токен ePass2003 или SafeNet | От 8 до 16 цифр |

Если PIN был сохранён здесь, eSemnBun удалит старый. Сохраните новый, когда приложение предложит.

## Забыли PIN или он заблокирован?
eSemnBun не может разблокировать PIN. Не угадывайте: каждая неверная попытка приближает блокировку карты.
- **Удостоверение личности:** обратитесь в центр государственных услуг, который выдаёт удостоверения.
- **USB-токен:** обратитесь в компанию, которая его выдала.
