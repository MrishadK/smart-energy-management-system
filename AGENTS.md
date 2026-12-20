---
description: Automatically commit and push verified fixes in the Keravolt repository.
---

# Keravolt Git Workflow Rule

- Whenever you complete and verify a code or asset fix in this workspace (`dart format`, `flutter analyze`, `flutter test`, and any requested platform build all pass with zero failures), automatically stage, commit with a concise descriptive message, and `git push` to `origin main` without waiting to be asked.
- Never commit or push broken/unverified builds, secrets, `.env`/credential files, or `.ino` firmware edits unless explicitly requested.
