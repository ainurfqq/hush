# Hush

Local meeting-notes app for macOS (Swift, plain `swiftc`, no SwiftPM): records, transcribes on the Mac, writes notes.
What it does and how to use it: `README.md`. Who it is for and the brand rules: `PRODUCT.md`.

## Where things live

- Build: `scripts/build.sh` → `build/Hush.app` (CLI inside at `Contents/MacOS/hush-cli`).
- Test: `scripts/test.sh` (unit + e2e if engines are installed), `scripts/test.sh --unit` (unit only). Tests: `tests/main.swift`.
- Release (Homebrew): `scripts/release.sh X.Y.Z`. DMG + Sparkle appcast: `scripts/dmg-deps.sh`, then `scripts/make-dmg.sh`.
- Code: `Sources/Core` (shared), `Sources/App`, `Sources/CLI`. Speech engine pins: `scripts/engines.lock`.
- Website, landing media and `appcast.xml`: `docs/`. Waitlist backend: `waitlist/`. Homebrew formula: `packaging/homebrew/`.
- Drive the real app and capture proof: the `verify-hush` skill (`.claude/skills/verify-hush/`, local only, not in git).
- Release and signing keys live outside the repo in `~/.config/airo/secrets/hush/`. Never copy them into the repo.

## Agent skills

Feature work in this repo runs `grill-with-docs` → `to-spec` → `to-tickets` → `implement` / `implement-spec` (AIRO standard since 2026-12-03); bugs and tiny changes go straight to a fix. There is no CI: before any merge run `scripts/test.sh` and, for UI or capture changes, `verify-hush`; paste both results in the PR.

### Issue tracker

GitHub Issues on `ainurfqq/hush`, through the `gh` CLI. See `docs/agents/issue-tracker.md`.

### Domain docs

Single-context: one root `GLOSSARY.md` and `docs/adr/` (created when first needed). See `docs/agents/domain.md`.
