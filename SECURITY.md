# Security policy

JustDive controls your mouse and keyboard and can see your screen, so security reports are taken seriously.

## Reporting a vulnerability

Please **do not open a public issue**. Use GitHub's private reporting instead: on this repository, go to **Security → Report a vulnerability**. Include the steps to reproduce it and what an attacker could do. You'll get a reply as soon as possible, and credit in the fix if you'd like it.

## What counts

For example:
- a way for web page or document content to make JustDive act without the user asking (prompt injection that gets past the safety rules);
- API keys exposed outside the Keychain or sent somewhere other than the chosen provider;
- risky actions (send, delete, buy, terminal commands) that run without the confirmation the user's settings require.

## Keeping your setup safe

- Keep **Settings → Behavior → Ask before** on *Risky actions* or *Every action*.
- Use a provider key with a spending limit.
- Press **Esc Esc** to stop JustDive immediately.
