# Contributing to Packet

## How to build

No local Flutter SDK is assumed. The APK is built by GitHub Actions:
pushing to `main` or a `v*` tag runs `.github/workflows/build-apk.yml`,
which builds the Flutter app and uploads the APK as the `packet-apk`
workflow artifact. Download that artifact to install or test a build.
See `DEVELOPMENT.md` for the build status and what is still verified
on a real device.

The PC companion scripts in `pc/` are Python; run their tests with
`pytest pc/tests -q` (see `DEVELOPMENT.md` for the exact setup).

## Pull requests

- Open a pull request against `main` with a short description of what
  changed and why. Keep each pull request to one coherent change.
- If a change alters behaviour, defaults, settings, or requirements,
  update `README.md` (and the relevant docs under `spec/` or
  `DEVELOPMENT.md`) in the same pull request so the docs keep
  describing what the code does.
- Do not merge your own pull request unless the maintainer has
  explicitly said to.

## Hard rules

These are not style preferences. Do not break them in any contribution.

- **Code only. Never commit work data.** No packets, documents, audio,
  transcripts, or anything from an employer system — in any file, in
  any commit. See `spec/BUILD-SPEC.md`, section 13.
- **Never commit secrets, credentials, or keystores.** No passwords,
  tokens, private keys, signing keystores, or `key.properties` files.
  Release-signing secrets live in GitHub Secrets, never in the repo.
  See `.gitignore` and `SECURITY.md`.
- **No provisioning or Device Owner steps.** Provisioning was withdrawn
  in v1.9 (Oct 22, 2026). Do not add, revive, or present as live any
  factory-reset, Device Owner, or device-lockdown procedure. The
  scripts under `provisioning/` remain in the repo for the record only
  and are not run.
- **Voice audio never leaves the tablet.** Returns contain text
  transcriptions only. Do not add any path — code, transport, or
  fallback — that sends audio anywhere. See `SECURITY.md`.
