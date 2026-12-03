# Security Policy

## Do not post secrets or work data

Never include secrets, credentials, tokens, private keys, keystores,
passwords, or work data (packets, documents, audio, transcripts, or
anything from an employer system) in an issue, pull request, comment,
or commit. This repository is code only. If you accidentally post
sensitive material, contact the maintainer privately right away so it
can be removed; do not just edit the comment and leave the history
in place.

## Reporting a security concern

Report a security concern privately — do not open a public issue for
it. Use GitHub's private vulnerability reporting for this repository
if it is available, or contact the maintainer privately, and describe
the concern without including any secret, credential, or work data.
Include enough detail to reproduce the issue using only code and
configuration already in the repository.

## How Packet handles voice audio

Voice recordings never leave the tablet. Transcription runs on-device
only, and return packages contain text transcriptions only — no audio
file is ever sent to the PC, to a server, or anywhere else. There is
no setting that changes this. If you find a code path that could send
audio anywhere, report it privately as above.
