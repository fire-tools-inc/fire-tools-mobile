# Contributing to Fire Tools for Android and iOS

Thanks for helping. This is the phone companion of [Fire Tools](https://github.com/fire-tools-inc/app);
changes to the desktop app or its device API belong in that repository.

## Before you start

- For anything larger than a small fix, open an issue first so the approach can be agreed on.
- Security problems are reported privately: see [SECURITY.md](SECURITY.md).
- By taking part you agree to the [Code of Conduct](CODE_OF_CONDUCT.md).

## Setup

See [docs/development.md](docs/development.md) for the toolchain. Then:

```bash
flutter pub get
```

```bash
flutter test
```

## Making a change

1. Branch from `main`.
2. Write the test first where it makes sense. Tests use mock data only: no real names, accounts or amounts.
3. Keep user-facing text in the five `lib/l10n/*.arb` files.
4. Before pushing, run what CI runs:

   ```bash
   dart format --output=none --set-exit-if-changed . && flutter analyze && flutter test
   ```

5. If you touched the HTTP client, the changesets or the sync engine, also run the
   [contract test](docs/development.md#contract-test-against-the-desktop) against the desktop server.
6. Update `README.md` and `docs/` when behavior, setup or limits change.
7. Open a pull request against `main` that says what changed, why, and how you checked it.

## What reviewers look for

- The desktop stays the source of truth. The app never merges two databases and never replaces desktop data
  without the desktop's backup succeeding first.
- Numbers shown on the phone match the desktop's calculations.
- No token, pairing code, amount or description in logs.
- Plain HTTP stays limited to private addresses.
