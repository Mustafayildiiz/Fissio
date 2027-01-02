# Fissio: Agent Rules

Read this file before every task, then only the topic docs your task needs (see "What to read"). `CLAUDE.md` only imports it; edit this file.

## Working rules

**Sources of truth** (in this repository, edited through a PR)
- Plan, status, order of work and acceptance criteria: `ROADMAP.md`. API contract: `docs/openapi.yaml`. Module details: the topic docs below. Shared logic: the table below and `testdata/README.md`.
- The original SRS is outside the repository; deliberate deviations are recorded in `ROADMAP.md`.
- If code and docs conflict or something is missing, do not guess: ask, or note it in the PR.

**Git**
- Work on a branch and open a PR; never push to `main`, never merge without the owner's explicit approval.
- Commit subjects: Conventional Commits prefix (`feat:`, `fix:`, `docs:`, `test:`, `chore:`), short. PRs follow `.github/pull_request_template.md`; link the issue if there is one.
- Commits use the repository owner's git identity. Never add Claude or any AI tool as author, co-author or contributor: no `Co-Authored-By` lines, no "Generated with" lines, not in any file.
- The repository is public: never commit secrets, signing keys, receipt photos, raw OCR dumps (`blocks_*.json`) or unmasked receipt text.

**Before a PR**
- Run the tests of every part you changed (see Commands) and report the real result, including what was not run.
- Changes to logic that exists in several languages update all copies and the shared vectors together.
- UI changes: keep the existing theme tokens; cover empty, loading and error states; attach a screenshot.

**Scope**
- Change only what the task needs, no drive-by refactors. If it is unclear or blocked, stop and ask.

**Docs**
- Keep this file under 150 lines and 15 KB. A lasting rule, trap or owner decision goes into the matching topic doc, status goes into `ROADMAP.md`, and work logs and test counts stay in the PR. State each fact in one place.
- `README.md` is the public Turkish landing page: keep it short, runbooks go to `docs/`.

## Project

Smart receipt processing and micro-expense management; UI and code comments are in Turkish. Monorepo:

| Part | Stack | Role |
|---|---|---|
| `services/auth` | Go, gin | Sign-up, OTP, tokens, sessions, account deletion |
| `services/expense` | Go, gin | Receipts, parsing, profiles, budgets, digital receipts, e-mail webhook |
| `services/ocr` | Python 3.11, FastAPI, PaddleOCR | Image to text, internal network only |
| `fissio_mobile` | Flutter | Android app, offline-first; iOS is out of scope |
| `deploy` | Compose, Caddy, Cloudflare Tunnel | The only production recipe |

The app calls auth and expense, never OCR directly. PostgreSQL has one schema per Go service.

**License: all rights reserved** (`LICENSE`, owner decision). New direct dependencies go into `THIRD_PARTY_NOTICES.md`; the Archivo font ships with `fissio_mobile/assets/fonts/OFL.txt`. README images live in `docs/img/`: screenshots come from the real app with fictional data only, `logo.png` and `kapak.png` are generated (see Commands).

## What to read

| Task touches | Read |
|---|---|
| Sign-up, tokens, sessions, account deletion, internal API, DB roles | [docs/auth.md](docs/auth.md) |
| Receipts API, profiles, bulk upload, scan endpoint, category rules | [docs/expense.md](docs/expense.md) |
| Receipt parsing, categories, Turkish letters, page merging (Go or Dart) | [docs/receipt-parsing.md](docs/receipt-parsing.md) |
| OCR service, OCR engines, row reconstruction, quality evaluation | [docs/ocr.md](docs/ocr.md) |
| PDF, `.eml`, HTML, UBL, merge decision, e-mail forwarding and its wizard | [docs/digital-receipts.md](docs/digital-receipts.md) |
| Budgets, recurring expenses, reminders | [docs/budgets-recurring.md](docs/budgets-recurring.md) |
| App state, sync, camera, profiles, theme, legal texts, widget tests | [docs/mobile.md](docs/mobile.md) |
| Home screen widgets, launcher icon, deep links, sharing, manifest | [docs/android.md](docs/android.md) |
| Production build, install, rollback, backups, logs | [docs/deployment.md](docs/deployment.md) |
| Cloudflare Email Worker, 5.7.1 diagnosis | [docs/cloudflare-email-worker.md](docs/cloudflare-email-worker.md) |
| Shared golden vectors | [testdata/README.md](testdata/README.md) |

## Commands

**Stack** (repo root; copy `.env.example` to `.env`, the defaults work for development)
- `docker compose up --build`: auth on :8081, expense on :8082; postgres and ocr have no host port.
- If `docker compose build` fails with a bake error: `docker build -t fissio-<svc> services/<svc>`, then `docker compose up -d --no-build`.
- Sign-up codes without SMTP: `docker compose logs auth | grep DEV-OTP`. If `.env` has real SMTP, start auth for tests with `SMTP_HOST= docker compose up -d --no-build --force-recreate auth` and restore it afterwards.

**Go** (in `services/auth` or `services/expense`)
- `go vet ./...`, `go test ./...`; one test: `go test -run TestName ./...`.
- PostgreSQL tests are skipped unless `FISSIO_TEST_DATABASE_URL` is set. They DROP the `auth` or `expense` schema: use a throwaway database whose URL contains "test", and never run the two services' suites in parallel.

```bash
docker run -d -e POSTGRES_PASSWORD=t -e POSTGRES_DB=fissio_test -p 55432:5432 postgres:16-alpine
FISSIO_TEST_DATABASE_URL="postgres://postgres:t@localhost:55432/fissio_test?sslmode=disable" go test -count=1 -p 1 ./...
```

**OCR** (repo root, in the built image; without the two extra mounts some tests are silently skipped). In Git Bash prefix `MSYS_NO_PATHCONV=1` and use `$(pwd -W)`.

```bash
docker build -t fissio-ocr services/ocr
docker run --rm -v "$(pwd)/services/ocr:/app" -v "$(pwd)/testdata:/testdata" -v "$(pwd)/docs:/docs" \
  -w /app fissio-ocr:latest python -m pytest tests/ -q -p no:cacheprovider
```

**Mobile** (in `fissio_mobile`)
- `flutter pub get`, `flutter run`, `flutter analyze`, `flutter test`; one file: `flutter test test/ocr_engine_test.dart`.
- README images: `flutter test tool/generate_readme_assets_test.dart`. Launcher icons: `flutter test tool/generate_icons_test.dart`.
- Never run `dart format`: the code uses ~100-column lines without a formatter setting, so it rewrites whole files.

CI (`.github/workflows/ci.yml`) runs the Go, OCR and Flutter tests, `govulncheck` and a compose config check on every PR.

## Logic that exists in several languages

Golden vectors are in `testdata/`. Change the authority first, then every copy.

| Logic | Authority | Copies | Shared vectors |
|---|---|---|---|
| Receipt parse, reconcile (categorizer: Go only) | Go `internal/receiptparse` | Dart `lib/receipt_parser/` | `parse/*.json`, `glyphs.json`, `merge.json`, `merchant_brands.json` |
| OCR row reconstruction | Python `_reconstruct_receipt_lines` | Dart `reconstructRows` | `rows.json` |
| Turkish letter fix | Go `fixTurkishGlyphs` | Python `fix_turkish_glyphs`, Dart `fixTurkishGlyphs` | `glyphs.json` |
| Digital receipts, merge decision | Go `internal/digital` | Dart `html_text`, `digital_ids`, `eml`, `digital_receipt` | `html/*.json`, `eml/*.json`, `preamble.json`, `digital_ids.json`, `merge_decision.json` |
| Recurring series and due dates | Go `recurring.go` | Dart `recurring.dart` | `recurring_due.json`, `recurring_series.json` |
| Budget status | Dart `budgets.dart` | Go `budgets.go` (unused by clients) | tests per side |
| Money parsing, key folding | Dart `money.dart`, `foldTR` | Go `FoldTR`, Python `_fold` | tests per side |
| API contract | `docs/openapi.yaml` | route tables | `TestRoutesMatchOpenAPISpec` (auth, expense), `test_openapi_contract.py` (ocr) |

## Rules that are easy to break

- **Service boundary:** auth and expense never run SQL on each other's schema; they use the internal API on a port that is never published.
- **New `expense.*` table with `user_id`:** add it to `userOwnedTables` in `services/expense/internal.go`, otherwise account deletion leaves data behind.
- **Account and profile isolation:** every query is scoped by `user_id`; access to another account's data returns 404.
- **OCR has no authentication:** never publish its port.
- **Sync off means nothing leaves the phone:** no photo, no text, no write. Keep this true in every new feature.
- **Idempotent writes:** receipts carry a `client_uid`; the offline queue, imports and the webhook replay requests.
- **PUT keeps omitted fields** `ocr_engine`, `document_no` and `order_id`. A new receipt field must also travel through bulk upload, the offline queue and the JSON backup.
- **Privacy text follows the code:** when collected data, retention or third parties change, update `InfoTexts` in `fissio_mobile/lib/pages/info_page.dart`.
- **Go upgrades:** change `go.mod` in both services and the `golang:` tag in both Dockerfiles together, then rerun `govulncheck`. `go.mod` carries the full patch version and the image does not download another toolchain.
- **`docs/openapi.yaml`:** the route tests scan lines and do not catch broken YAML; also load it with a YAML parser (the `fissio-ocr` image has `pyyaml`).
- **Compose:** development is the root `docker-compose.yml`, production is `deploy/compose.yml`. Limits, `tmpfs` and log settings exist in both.
- **Windows shells:** heredocs in Git Bash mangle backslashes and quotes; write scripts to a file and run the file.
