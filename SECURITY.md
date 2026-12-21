# Security Policy

## Reporting a vulnerability

Please **do not open a public issue** for security problems.

If this project is hosted on GitHub, report it privately through the repository's **Security** tab
→ **Report a vulnerability**. Include what you found, how to reproduce it, and the impact you expect.

This is a personal project maintained in spare time. You can expect an acknowledgement within a
week, and fixes as soon as practical.

## Supported versions

Only the latest version on the `main` branch receives security fixes.

## Threat model

### Assets

The user's data and settings, and anything kept in the Keychain.

### Untrusted input

Files the user opens or drops, pasted text and network responses.

### Trust boundaries

Sandboxed app ↔ user-chosen files and the network.

### Top risks

A crafted file crashing the parser or reading outside what the user picked: parse defensively.
