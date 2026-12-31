---
title: "Сохраните или смените PIN — Windows"
sidebar_label: "Сохраните или смените PIN"
sidebar_position: 8
description: "Подписывайте, не вводя PIN каждый раз, или смените PIN карты или токена."
pagination_prev: "platforms/windows/browser"
pagination_next: "platforms/windows/saved-cards"
---

import GuideScreenshot from '@site/src/components/GuideScreenshot';
import GuideAnimation from '@site/src/components/GuideAnimation';

# Сохраните или смените PIN

Подписывайте, не вводя PIN каждый раз, или смените PIN карты или токена.

<div className="guide-needs">

**Что понадобится**

- Текущий PIN

</div>

<GuideAnimation src="/img/guide/windows/ru/pin.gif" alt="Подписывайте, не вводя PIN каждый раз, или смените PIN карты или токена." />

## Сохраните PIN на этом устройстве
При подписании включите **Запомнить PIN-код (Windows Hello)** перед подтверждением. В следующий раз подтвердите отпечатком, лицом или паролем устройства.

<GuideScreenshot src="/img/guide/windows/ru/pin.png" alt="Сохраните PIN на этом устройстве" steps={[{"x": 5, "y": 72.7, "w": 58, "h": 7.4, "text": "Сохраните PIN на этом устройстве под защитой."}]} />

Сохранение PIN здесь не меняет его на карте. Удалить его можно в любой момент в [сохранённых картах](./saved-cards.md) или в настройках USB-токенов.

## Смените PIN
Подключите карту или токен, откройте его меню **⋯** и выберите смену PIN.

<GuideScreenshot src="/img/guide/windows/ru/pin-change.png" alt="Смените PIN" steps={[{"x": 32.3, "y": 33.3, "w": 35.2, "h": 7.3, "text": "Введите PIN, который используете сейчас."}, {"x": 32.3, "y": 41.5, "w": 35.2, "h": 7.3, "text": "Введите новый PIN и повторите его."}, {"x": 32.4, "y": 80.8, "w": 17.7, "h": 4.7, "text": "Подтвердите и не отключайте карту или токен до конца."}]} />

<GuideScreenshot src="/img/guide/windows/ru/pin-changed.png" alt="Смените PIN" steps={[]} />

| Устройство | Новый PIN |
| --- | --- |
| Удостоверение личности | Ровно 8 цифр |
| Токен ePass2003 или SafeNet | От 8 до 16 цифр |

Если PIN был сохранён здесь, eSemnBun удалит старый. Сохраните новый, когда приложение предложит.

## Забыли PIN или он заблокирован?
eSemnBun не может разблокировать PIN. Не угадывайте: каждая неверная попытка приближает блокировку карты.
- **Удостоверение личности:** обратитесь в центр государственных услуг, который выдаёт удостоверения.
- **USB-токен:** обратитесь в компанию, которая его выдала.
