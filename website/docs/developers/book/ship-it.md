---
title: "11. Ship it"
description: From a green commit to signed installers and five stores, and which secrets, numbers and waiting times to plan for.
sidebar_label: 11. Ship it
---

# 11. Ship it

**Goal:** a stranger can install your app, and you can do it again next month.

## Start small

Do not begin with five stores. A good order for one developer:

1. The command line, as a zip on GitHub. No signing needed, first users in a day.
2. The desktop app for your own system, signed.
3. One store.
4. The next platform, when the first one is boring.

![Release pipeline: one commit feeds three lanes for downloads, Apple and Android. All end in a check of the published files.](/img/developers/release-pipeline.svg)

## What "signed" means here

The installer needs a signature too, but from you, not from a citizen's card. Without it, systems warn or refuse.

| Platform | You need | Yearly cost, roughly |
| --- | --- | --- |
| Apple | Developer account, certificates, notarization | About 100 dollars |
| Android | A key that you make yourself. **If you lose it, you cannot update** | One small fee |
| Windows | A code signing certificate, or the Microsoft Store signs | Zero to a few hundred |
| Linux | A GPG key for your package lists | Nothing |

Keep these keys in the secret store of your build service, and one copy offline. Never in the repository.

## Let a machine build

Builds on your laptop work until your laptop changes. Write the steps down as a workflow:

- check every change with tests, without any secret;
- build a release only when a person starts it;
- keep the checksum of each file, and check it again after the upload.

Separate *building*, *uploading* and *asking for review*. If one fails, repeat only that one. [Release pipeline](../release-pipeline.md) shows the real workflow with every step.

## Numbers that only go up

A version like `1.4.0` is for people. Stores also want a build number that is higher than all earlier ones, also than the failed ones. Reserve it in one place. Two builds with the same number are a wasted afternoon.

## Stores ask questions

Reviewers do not have a Moldovan identity card. Give them:

- a **demo mode** with made-up cards, reachable without a login;
- a short video of a real signature;
- a privacy text that says what stays on the device, and what goes to the timestamp server.

Plan for some days of review, and never for a release on a Friday.

## After the release

| Check | Because |
| --- | --- |
| Download each file as a stranger and compare the checksum | Uploads break |
| Install over the previous version | Most people update |
| Open the app without a card | Many people do that first |
| Look at the store page in each language | Texts get lost |

## In the repository

`.github/workflows/`, `scripts/package-*.sh`, `docs/11` and `docs/14`, `fastlane/`, `distribution/`. Commands: [Release and store delivery](../releasing.md).

**Next:** [12. Maintain it](maintain-it.md)
