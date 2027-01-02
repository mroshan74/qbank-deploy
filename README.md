# qbank-deploy

Deployment configuration for **QFoundry** — the NestJS API (`qbank-api`)
and its four React frontends: the staff back office (`qbank-admin`), the
learner-facing app (`qbank-learner`), the question writer portal
(`qbank-writer`) and the marketing site at the apex (`qbank-homepage`).

Infrastructure lives in its own repo on purpose. In the two predecessor
projects it was buried inside an application repo, and in both cases the copy
on the server silently drifted from the copy in git. Here, `deploy.sh` pulls
this repo on every deploy, so the server can only run what is committed.

> **Standing a torn-down server back up?** You want
> **[QUICKSTART.md](QUICKSTART.md)** — the same path as below, as commands to
> paste in order, with nothing to read. This file is the reference behind it.

---

## Before your first deploy

Fill these in. The four hostnames and `CLIENT_URL` are already the real
production values in `.env.example` (the domain is `qfoundry.in`, **not**
`.com`), so a `.env` copied from it is right as long as nobody retypes them;
`scripts/check-hosts.sh` refuses to deploy if they drift. Everything else uses
placeholders.

| Placeholder | Where | What to put |
|---|---|---|
| `HOMEPAGE_HOST` | `/opt/qbank/.env` | The marketing site's hostname, the bare apex: `qfoundry.in`. Its router also answers `www.` and redirects it to the apex, so **both** DNS records must exist |
| `ADMIN_HOST` | `.env` | Staff back-office hostname: `studio.qfoundry.in` |
| `LEARNER_HOST` | `.env` | Learner-app hostname: `prep.qfoundry.in` |
| `WRITER_HOST` | `.env` | Writer-portal hostname: `writer.qfoundry.in` |
| `CLIENT_URL` | `.env` | The API's CORS allow-list. Must name **every** app origin (studio, prep, writer), comma-separated; the homepage calls the API only through its own nginx and is left out |
| `ACME_EMAIL` | passed to `compose.traefik.yml` | Where Let's Encrypt sends expiry warnings |
| `REPO_URL` | `scripts/setup-app.sh` | This repo's clone URL, if not `mroshan74/qbank-deploy` |
| `API_IMAGE` / `WEB_IMAGE` / `LEARNER_IMAGE` / `WRITER_IMAGE` / `HOMEPAGE_IMAGE` | `.env` | GHCR paths, if the owner is not `mroshan74` |
| `MONGODB_URI`, `JWT_SECRET`, `OPENAI_API_KEY` | `.env` | Real credentials |
| `MESSAGE_CENTRAL_CUSTOMER_ID`, `MESSAGE_CENTRAL_KEY` | `.env` | Learner sign-in by SMS. The **key is the account password base64-encoded**, not the password |
| `TELEGRAM_BOT_TOKEN` | `.env`, **optional** | The production Telegram bot's token, from BotFather. Absent or empty, Telegram is off and nothing else changes. See [Switch Telegram on](#switch-telegram-on) |
| `QUESTION_INTELLIGENCE_QUEUE_ENABLED`, `QUESTION_INTELLIGENCE_QUEUE_INTERVAL_MS` | `.env`, **optional** | The question-intelligence queue (qbank-api decisions 0079 and 0086): on by default, every 60 s, free work only (word-for-word matches, repeat figures, option entities), so it calls no model and spends nothing, at most 30 database writes a second. One api container, like the AI tagging queue. Both are commented out in `.env.example` so a deploy never waits on them. Nothing it builds is shown until the `question-intelligence` feature flag is switched on. The queue also rebuilds the pattern snapshots in a quiet tick (at most every 10 minutes, only when previous-year questions changed); that holds a few hundred MB while it runs, then lets it go (351 MiB at the peak with the heap capped at 400 MB, 2026-11-29). On the local stack only, `NODE_OPTIONS` passes through to the API to rehearse a smaller box (`NODE_OPTIONS=--max-old-space-size=400`) |
| `QUESTION_INTELLIGENCE_EMBED_MODEL` | `.env`, **optional** | The embed stage's default preset (qbank-api rebuild Phase 17), by preset id (`embed-large-256`, `embed-small-256`) or model name. Unset, `text-embedding-3-large` cut to 256 numbers. It also decides which stored vectors the queue matches against, so change it only with a full embed run. Read only when a person starts a run without naming a preset. Needs `OPENAI_API_KEY`; commented out in `.env.example` |
| `QUESTION_INTELLIGENCE_EXPLAIN_MODEL` | `.env`, **optional** | The explanations stage's default preset (rebuild Phase 19), by preset id (`explain-luna`, `explain-terra-first`, `explain-luna-web`) or model. Unset, GPT-6 Luna with GPT-6.1 Terra for the second try. Needs `OPENAI_API_KEY`; commented out in `.env.example` |
| `QUESTION_INTELLIGENCE_EXPLAIN_AUTO_ACCEPT` | `.env`, **optional** | `true` lets the checked rule accept explanations by itself (rebuild Phase 19). Off unless set; switch it on only after the owner's calibration sample has passed (it passed; the owner switched it on for the full run in rebuild Phase 22a). An accepted explanation is written onto its question. Commented out in `.env.example`; `compose.local.yml` passes it through from the shell or a `.env` beside it |
| `QUESTION_INTELLIGENCE_VERDICT_MODEL` | `.env`, **optional** | The verdict stage's default preset (rebuild Phase 17), by preset id (`verdict-luna`, `verdict-terra-first`) or model name. Unset, GPT-6 Luna with GPT-6.1 Terra for the second try. Read only when a person starts a run without naming a preset. Needs `OPENAI_API_KEY`; commented out in `.env.example` |
| `PDF_IMPORT_QUEUE_ENABLED`, `PDF_IMPORT_QUEUE_INTERVAL_MS`, `PDF_IMPORT_MODEL`, `PDF_IMPORT_DIR` | `.env`, **optional** | The PDF question import (qbank-api decision 0088; the PDF extractor in the admin): the worker that reads a started import's questions with the model (on by default, every 5 s, one import a tick with a five-minute lease, four questions at a time; an in-process lock, so one api container), the default model preset (`terra`, the default; `luna`; `stand-in`, no model) and where an import's PDF and crops are kept (`data/jobs/pdf-import`, on the `qbank-pdf-import` volume). A real preset needs `OPENAI_API_KEY`, and Start refuses without it; nothing spends on its own. All four commented out in `.env.example`. **Behind the `pdf-question-import` flag, which ships off and stays off here** until the box is scaled: see [Switch the PDF extractor on](#switch-the-pdf-extractor-on) |
| `PAPER_FILES_DIR`, `PAPER_FILES_MAX_MB` | `.env`, **optional** | Question paper PDFs (qbank-api decision 0095): every paper's PDF is drawn by the API with Typst in a child process inside the api container, and each published paper's clean file is kept here (`data/paper-files`, on the `qbank-paper-files` volume) up to `PAPER_FILES_MAX_MB` (500, about 2,500 papers), the least recently used dropped first. A cache: a file not kept is drawn again, so neither key can fail a download. Both commented out in `.env.example`; the defaults are right. Measure the box first: [Measure the server for paper PDFs](#measure-the-server-for-paper-pdfs) |
| `LEARNING_CONTENT_DIR` | `.env`, **optional** | Learning content (qbank-api decision 0093): where its files are kept on disk while `LEARNING_STORAGE` is `local`, the default: the shared picture library and each publish's own copies (`data/learning-content/store`, on the `qbank-learning-content` volume). Commented out in `.env.example`. **Behind the `learning-content` flag, which ships off and stays off here**: see [Switch learning content on](#switch-learning-content-on) |
| `FILE_STORAGE` | `.env`, **optional** | Since the PDF extractor's round 5 (qbank-api decision 0096, Phase 3), the one switch for every file the API keeps: `r2` puts learning content's files **and** the PDF extractor's uploaded PDFs and question pictures (under `pdf-import/<import>/`, kept for good) in the bucket below. Unset, `LEARNING_STORAGE` is read in its place, so a server set up before needs nothing new. See [Learning content's files on Cloudflare R2](#learning-contents-files-on-cloudflare-r2) |
| `LEARNING_STORAGE`, `R2_ACCOUNT_ID`, `R2_ACCESS_KEY_ID`, `R2_SECRET_ACCESS_KEY`, `R2_BUCKET` | `.env`, **optional** | Where learning content's files go: `local` (the volume, the default) or `r2`, a private Cloudflare R2 bucket reached with the four keys; any missing and the API logs it and keeps to the disk. Staff read a file from the bucket through a presigned address that is the same all the hour and good for up to two hours, which needs a CORS rule on the bucket. All commented out in `.env.example`. See [Learning content's files on Cloudflare R2](#learning-contents-files-on-cloudflare-r2) |
| `LEARNING_CONTENT_QUEUE_ENABLED`, `LEARNING_CONTENT_QUEUE_INTERVAL_MS`, `LEARNING_CONTENT_BATCH_WATCHDOG_MINUTES`, `LEARNING_CONTENT_JOBS_DIR` | `.env`, **optional** | Learning content's drafting worker (qbank-api decision 0093, the fresh build's Phase 4): on by default (`true`), looking every 5000 ms, it works only the drafting runs a superadmin starts, so it spends nothing by itself; `false` parks started runs. A run's Batch of drafts still unfinished after `LEARNING_CONTENT_BATCH_WATCHDOG_MINUTES` (1440, OpenAI's own 24 hours) is cancelled: what it answered is kept, and the notes it never answered expire until a person drafts them by direct calls from the run's drawer, so nothing is spent at the standard price unless someone chooses it. `LEARNING_CONTENT_JOBS_DIR` (`data/jobs/learning-content`, made by the image, no volume) holds a Batch's input file. All commented out in `.env.example`; leave them. A drafting run needs `OPENAI_API_KEY` |
| `R2_ENDPOINT`, `R2_BROWSER_ENDPOINT` | `.env.local`, **stand-in only** | Point the API at an S3 stand-in in place of R2 (the local stack's `s3` service): the address the api writes to (`http://s3:8333`) and the one the browser reads from (`http://127.0.0.1:9100`), which a presigned address is signed for. Never set on the server |
| `QUESTION_INTELLIGENCE_CONCEPT_MODEL` | `.env`, **optional** | The concepts stage's default model preset (qbank-api rebuild Phase 9), by preset id (`concept-luna`, `concept-terra-first`) or model name. Unset, a concepts run uses GPT-6 Luna with GPT-6.1 Terra for the second try. Read only when a person starts a run without naming a preset: nothing calls a model on its own. Needs `OPENAI_API_KEY`; commented out in `.env.example` |

> ⚠ **Leaving `OTP_PROVIDER` out disables learner sign-in.** The API's code
> default is `console`, which sends no SMS at all, so the key is set to
> `message_central` in `.env.example` rather than left blank. `console` also
> returns the one-time code in the response body on any `NODE_ENV` other than
> `production` — so on a server, that one variable is what stands between a
> misconfiguration and handing out sessions. The two Message Central
> credentials are validated in the sender's constructor: a missing one fails
> the API's **boot**, which takes staff login down too. That is intended — a
> misconfigured provider should not first surface as one learner's failed
> sign-in.

> ⚠ **Every frontend tier adds three keys** (`X_HOST`, `X_TAG`, `X_IMAGE`: the
> `WRITER_*` set for the writer portal, the `HOMEPAGE_*` set for the marketing
> site). `deploy.sh` compares the server's `.env` with `.env.example` and pulls
> this repo first, so once a version naming new keys is on the server **every**
> deploy (api, web, learner too) stops on the env check until they are in
> `/opt/qbank/.env`. Add them, and the DNS record for the new host, **before** the
> first push that carries them. Order: [QUICKSTART.md → Adding a frontend tier](QUICKSTART.md#adding-a-frontend-tier-to-a-running-server).

> ⚠ **`APP_HOST` was renamed to `ADMIN_HOST`** when the learner app arrived. A
> server whose `.env` still has the old key stops on `deploy.sh`'s environment
> check — which runs **before anything is touched**, so a mistimed deploy is a
> clean no-op rather than an outage. Rename the key by hand and re-run.

---

## Architecture

```
                        ┌──────────── VPS ────────────────────────────────┐
  browser ─── HTTPS ──▶ │  traefik  (:80 → :443, Let's Encrypt)           │
                        │     │                                           │
                        │     ├─▶ Host(HOMEPAGE_HOST) | www. ──▶ apex    │
                        │     │    homepage nginx ── marketing site       │
                        │     │        (two public /api addresses only)   │
                        │     │                                           │
                        │     ├─▶ Host(ADMIN_HOST)                        │
                        │     │    web      nginx ── admin SPA            │
                        │     │              ├───── /api/* ──proxy─┐      │
                        │     │              └── /fonts/* (canvas, notes) │
                        │     │                                    │      │
                        │     ├─▶ Host(LEARNER_HOST)               ├─▶ api│
                        │     │    learner  nginx ── learner SPA   │ :5000│
                        │     │              ├───── /api/* ──proxy─┤      │
                        │     │              └───── /fonts/* (screen)     │
                        │     │                                    │      │
                        │     └─▶ Host(WRITER_HOST)                │      │
                        │          writer   nginx ── writer SPA    │      │
                        │                    ├──── /api/* ──proxy──┘      │
                        │                    └──── /fonts/* (Malayalam)   │
                        └─────────────────────────────────────────────────┘
                                                             │
                                                             ▼
                                                     MongoDB Atlas
```

**One hostname per SPA, each its own origin.** Each SPA is built with an empty
`VITE_BACKEND_URL`, so it calls the relative path `/api`, and its own nginx
forwards that to the shared API container. Two SPAs cannot both own `/` behind
one origin, which is why this is a second hostname rather than a path prefix.
Consequences worth knowing:

- No CORS in production — but **four** TLS certificates (the homepage's carries
  both the apex and `www.`), so every DNS record, `www.` included, must resolve
  here before its first deploy.
- The API is **never routed by Traefik** (`traefik.enable=false`) and publishes
  no host port. It is only reachable from inside the Docker network.
- Traefik router and service names must be unique across the whole Docker
  provider: the admin's are `archiver`, the learner's `learner`, the writer's
  `writer`, the homepage's `homepage` (plus its `homepage-www-to-apex`
  redirect middleware).
- Every web image works locally and in production — there is no baked-in backend
  hostname, so no per-environment rebuild.
- `CLIENT_URL` (the API's CORS allow-list) **replaces** the built-in fallback
  rather than extending it, so it has to name every origin. Adding a third
  frontend without updating it silently drops the others.

**Question paper PDFs are drawn by the api, not the apps** (qbank-api decision
0095). The api draws every paper's PDF with Typst in a child process inside its
own container, from fonts baked into its image, and keeps each published
paper's clean file on the `qbank-paper-files` volume. Each reader's copy is
stamped with their trace code and recorded as it is sent. So `/fonts/` on the
app hosts no longer feeds any paper PDF: the admin's serves the faces the paper
editor's canvas draws on screen, plus `/fonts/note-pdf/`, which learning notes'
PDFs use (still drawn in the admin's browser, decision 0093); the learner's
serves the two faces its screen draws questions in; the writer's its Malayalam
face and a fallback.

## Repository layout

| File | Purpose |
|---|---|
| `QUICKSTART.md` | Bring a torn-down server back up. Commands only, in paste order |
| `INSTRUCTION.md` | How the box itself was provisioned, before this repo ever reached it |
| `compose.prod.yml` | The production stack (`api` + `web` + `learner` + `writer` + `homepage`, plus the `seed` and `backup` profiles) |
| `compose.traefik.yml` | Edge proxy and TLS. Brought up once, then left alone |
| `compose.local.yml` | Prod-parity local stack, with its own MongoDB: `api`, `web`, `learner`, `writer`, `homepage` |
| `.env.example` | The key schema `deploy.sh` validates the server's `.env` against, and the record of the production hostnames. Lists **every** variable the stack reads, the optional ones commented out with a note and their default (an uncommented key is required on a server) |
| `.env.local.example` | The local stack's twin: the same keys in the same order, every one commented out with the local default. Copy to `.env.local` (git-ignored) for your own machine's settings |
| `scripts/local.sh` | `docker compose -f compose.local.yml` with your `.env` and then `.env.local`, so the local stack's settings survive every rebuild with nothing exported |
| `compose.batches.yml`, `scripts/batches.sh` | A second local stack beside the main one, for building batches: its own database, images, files and ports. See [A second stack for batches](#a-second-stack-for-batches) |
| `TEST-STACK.md` | Test stacks beside production, on a domain of their own: every step, in order |
| `compose.test.yml`, `scripts/test-stack.sh` | What such a stack is, and the one way to run it. See [A test stack on the server](#a-test-stack-on-the-server) |
| `scripts/test-images.sh` | Builds and pushes a test stack's images from a PC, tagged with the stack's name |
| `scripts/check-env-examples.sh` | Fails when `.env.example` and `.env.local.example` name different keys, or the same ones in another order. Run it after changing either |
| `scripts/check-hosts.sh` | Refuses a deploy whose hostnames differ from `.env.example`, whose `CLIENT_URL` misses an app origin, or whose names (plus `www.`) do not resolve to this server. Run by both deploy scripts before anything changes; safe to run by hand |
| `scripts/setup-app.sh` | One-time application setup on an already-provisioned server. Checks its prerequisites; provisions nothing |
| `scripts/deploy.sh` | What CI runs over SSH. One service, one pinned tag |
| `scripts/deploy-latest.sh` | Stop, pull `:latest`, start every service, verify. The manual test-round loop until the pipelines are wired up |
| `scripts/rollback.sh` | Redeploy an older tag |
| `scripts/measure-paper-pdfs.sh` | Measures, on the server, how question paper PDFs draw there (qbank-api decision 0095): a throwaway container from an API image, made-up papers, no database. See [Measure the server for paper PDFs](#measure-the-server-for-paper-pdfs) |
| `scripts/backup-db.sh` | One compressed archive of the database in the backup folder and in the private bucket, the last 7 kept in each. See [Back up the database](#back-up-the-database) |
| `scripts/restore-db.sh` | Puts such an archive into a database: names it, waits for its name to be typed, and refuses one that holds anything unless forced |
| `scripts/db-common.sh`, `db-archive.sh`, `db-archive-store.mjs` | Their parts: what the two share, what runs in the mongo image, and what runs in the api image to reach the bucket. Not run by hand |
| `scripts/bootstrap.mjs` | First-run bootstrap, for **both** stacks (the `seed` compose profile in each). Checks the seed files, seeds the System organization and the superadmin, applies the taxonomy, then seeds the papers and questions. Runs *inside* the `api` image — the host never needs Node.js, only Docker |
| `docs/roadmaps/` | Planned work, one phase at a time. [server-bootstrap-runbook.md](docs/roadmaps/server-bootstrap-runbook.md) is complete; the current server work is Phase 4 of the workspace roadmap [qfoundry-brand-and-hostnames.md](../docs/roadmaps/qfoundry-brand-and-hostnames.md), the first deploy on the new server |

---

## Run it locally

The local stack runs the **same images, same nginx, same routing** as
production. It is the fastest way to see the app, demo it, or check a change
before pushing — and it is where the deployment setup itself gets tested.

```bash
# clone next to qbank-api, qbank-admin, qbank-learner, qbank-writer and
# qbank-homepage — the compose build contexts are ../<repo>, so all six sit
# side by side
git clone <this repo>
cd qbank-deploy

cp .env.local.example .env.local                            # once; uncomment what you need
./scripts/local.sh up -d --build                            # builds your working tree
./scripts/local.sh --profile seed run --rm seed             # first run only; needs the seed files, below
```

**The local stack's settings live in `.env.local`** (template `.env.local.example`,
git-ignored, on this machine only). `scripts/local.sh` hands compose your `.env`
(if you keep one) and then `.env.local`, and `compose.local.yml` also passes
`.env.local` to the api and seed containers, so the OpenAI key, the queue
switches and every other setting survive each rebuild with nothing exported in
a shell first. A value in `.env.local` wins over the same one in `.env`. Plain
`docker compose -f compose.local.yml` still works, but reads `.env` only: a
setting kept in `.env.local` then falls back to its default, which is how a
rebuild used to drop the key. `.env.local.example` lists the same keys, in the
same order, as `.env.example`, so one file tells you everything there is to
set; `scripts/check-env-examples.sh` keeps the two in step.

| | URL | |
|---|---|---|
| **Admin** | http://localhost:8080 | sign in as `superadmin` / `ChangeMe123!` (you will be asked to set a new password) |
| **Learner** | http://localhost:8081 | sign in by mobile number; the one-time code is printed in the api logs |
| **Writer** | http://localhost:8082 | sign in with a `writer` account created in the admin (username and password); assign it a draft exam paper there first |
| **Homepage** | http://localhost:8083 | the marketing site; nothing to sign in to. Its Sign in links point at the production hosts |

Override the seeded account with `SEED_SUPERADMIN_USERNAME` /
`SEED_SUPERADMIN_PASSWORD`, and the ports with `WEB_PORT` / `LEARNER_PORT` /
`WRITER_PORT` / `HOMEPAGE_PORT`. The `writer` and `homepage` services build
`../qbank-writer` and `../qbank-homepage`; both reach the server in Phase 4 of
the workspace roadmap `docs/roadmaps/qfoundry-brand-and-hostnames.md`.

**Premium emoji files** (qbank-api decision 0076) are on a named volume here
too, `telegram_emoji_cache`, so the admin's preview does not fetch them again
after every `--build`. So are **PDF imports' files and crops** (decision 0088),
`pdf_import_jobs`: before it, an api rebuild dropped the pictures of every open
import, and the reviewer saw drafts with nothing to read them against. And so
are **question paper PDFs drawn lately** (decision 0095), `paper_files`, so a
rebuild does not make the first download of every paper wait for a redraw;
dropping it costs only redraws.

**The PDF extractor runs here, not on the server.** Its flag
`pdf-question-import` ships off and the seed puts every flag at its default,
so after the seed switch it on at Settings › Platform › Feature flags as the
superadmin; the menu appears for the vendor's staff with `question:import`.
A real reading needs `OPENAI_API_KEY` in the api container (set in
`.env.local`, never in this repo's `.env`, which is the server's shape);
every preset calls a model, so a reading always spends (the stand-in that
read from the text layer for nothing was retired on 2026-12-09). To
rehearse the server's memory, cap the heap: `NODE_OPTIONS=--max-old-space-size=400`.
Accepted drafts reach the server through the questions seed's export, never a
direct write (0088, D10).

**The AI classifier's runs are sent from here only when asked.** Its queue is
off unless `AI_TAGGING_QUEUE_ENABLED=true` is set, and it needs the same
`OPENAI_API_KEY`; put both in `.env.local` (the key is the one in
`qbank-api/.env.local`) and recreate the api:

```bash
./scripts/local.sh up -d api
```

With both, a run started at AI › Runs is real and paid (GPT-6 Luna, about
$0.002 a question, then GPT-6.1 Terra for the second try). Comment them out
again, and `up` once more, to put the stack back to sending nothing.

**Telegram is off here by default.** The api container gets `TELEGRAM_BOT_TOKEN`
empty, which leaves the API's Telegram module inert (`/api/telegram/*` answers
503; `qbank-api/doc/decisions/0063-telegram-integration.md`). To try it, put the
**dev** bot's token in `.env.local` beside `compose.local.yml` and recreate the api
container. Never the production bot's: updates arrive by long polling, and two
processes polling one bot knock each other out. **If the token is one a server
also uses, add `TELEGRAM_UPDATES_ENABLED=false` beside it.** Otherwise the
two APIs split the bot's updates, and a channel link minted on the server is
answered by this stack, against its own database, as "this link has expired";
the API logs an error naming the 409 when that happens. With it off, posting and
the admin pages still work; connecting a channel and a first Mini App sign-in do
not. `TELEGRAM_API_BASE_URL` points
the API at a stand-in Bot API server for checks that need no real bot, and
`LEARNER_APP_URL` (default `http://localhost:8081`) is the address the bot puts
behind a post's button; Telegram refuses a `localhost` address there, so a post
made from this stack needs a real https host to carry one. `STUDIO_APP_URL`
(default `http://localhost:8080`) is the admin's address, for the link in the
message about a new demo request; on a server `compose.prod.yml` derives it from
`ADMIN_HOST`. The server keys land
in Phase 6 of `qbank-api/doc/roadmaps/telegram-integration.md`.

> **This stack is the only place three things get tested before a server sees
> them**, because `pnpm dev` exercises none of them: each SPA's single-origin
> `/api` proxy (dev is cross-origin to `:5000`); the **screen fonts** the admin
> and learner apps fetch over HTTP from `/fonts/` (including
> `Century Schoolbook Std Regular.otf`, spaces and all), where a 404 leaves
> questions in a fallback face with no CDN to rescue them, and the admin's
> `/fonts/note-pdf/` faces, without which a learning note's PDF cannot be drawn;
> and **whether the images build at all**, since each Dockerfile deliberately
> sees a narrower file set than a developer machine does. That includes the
> api's image, which now carries Typst's addon and every face a question paper
> PDF uses: **paper PDFs are drawn by the api in its own container** (decision
> 0095), so a paper downloaded here is drawn exactly as the server draws it.
> Run it with `--build` after touching an app's `nginx.conf`, `Dockerfile`, or
> dependency manifests, then open a paper on screen, download one from each
> app, and open the file.

**The seed files are in no repo and no image** (API decision 0103). The local
stack reads them from `qbank-seed-data/` beside the repos (`SEED_DATA_DIR` in
`.env.local` for another place). On a new machine, set the four `R2_*` keys and
the seed fetches them, or copy the folder from a machine that has it:
[The seed files](#the-seed-files).

The seed step is idempotent — re-running it creates nothing twice (classifications
are the exception, see the note on the classified seed below). Papers and
questions are matched against the `_id` in the seed files, so a repeat run
**updates** the rows that are already there instead of skipping or duplicating
them. That makes re-running the `seed` profile the way to pick up a correction
to the seed data, not just a first-run step.

The script always runs a **check** before it writes, then reports true change
counts — `created` is genuinely new rows and `changed` is rows whose content
actually differed, because the seeder does not stamp `updatedAt`. A re-run with
no edits to the seed files therefore reports **zero of both**:

```
# first run
[seed] Check: papers to create 163, already present 0, questions to add 14858, to refresh 0, not in the files 0.
[seed] Left out: 75 questions whose papers are not in the paper file (3 papers).
[seed] Done. Papers created: 163, already present: 0, questions created: 14858, changed: 0, brought back: 0.

# every run after, with no seed-file edits
[seed] Check: papers to create 0, already present 163, questions to add 0, to refresh 14858, not in the files 0.
[seed] Left out: 75 questions whose papers are not in the paper file (3 papers).
[seed] Done. Papers created: 0, already present: 163, questions created: 0, changed: 0, brought back: 0.
```

> ⚠ **A database seeded before the `_id`-matching seeder must be wiped first.**
> The earlier seeder discarded the source `_id`s, so those questions cannot be
> matched and an import would insert a *second* full copy.
> **The check now catches this and the script refuses to write** — it reports the
> unmatched rows under `not in the files`. There is no migration and none is
> planned: the app is pre-deployment, so the reset is simply to drop the two
> seeder-owned collections and seed again:
>
> ```bash
> docker compose -f compose.local.yml exec mongo mongosh qbank \
>   --eval 'db.questions.drop(); db.exampapers.drop()'
> docker compose -f compose.local.yml --profile seed run --rm seed
> ```
>
> This leaves `users`, `appsettings` and `paperseries` alone, so you stay signed
> in with the same account. Set `SEED_FORCE=1` to import anyway — only do that
> when you know the extra questions are ones you added deliberately and want to
> keep.

Two more things a re-run does, both reported rather than silent: it **brings
back** papers and questions that were deleted but are still listed in the seed
files (the files are the source of truth), and it **resets a paper's status** to
whatever the file says. The seeder never deletes anything — questions on a
seeded paper that the files no longer list are counted under `not in the files`
and left alone.

It runs `scripts/bootstrap.mjs` *inside* the `api` image's own Node (via the
`seed` profile above) — the host you run these commands on never needs Node.js
installed, only Docker. Each step is a script of the API's that writes straight
to MongoDB (API decision 0103): nothing signs in, no API route is called, and
the api container need not be running. The admin has no page for it. The **same script and the same profile exist in
`compose.prod.yml`**, so a server is seeded by the command this section
rehearses, not by a different one.

**The taxonomy is applied by a script of its own** (`dist/scripts/apply-taxonomy.js`,
API decision 0103): it compares the bundled `src/taxonomy/data/taxonomy-seed.json`
with the active version and writes a new one only when the content differs, so
every run after the first reports `Taxonomy v1 (...) is already the bundled one
... Nothing written.` An edited file is applied by the next seed run, or on its
own: see [Changing the taxonomy](#changing-the-taxonomy).

> **Question-intelligence results ride the seed too** (qbank-api rebuild
> Phase 10). When `concepts.bulk.vN.json` and `entities.bulk.vN.json` are in
> the seed folder (exported by hand from MongoDB; the collections,
> filters and fields are in qbank-api `doc/02-modules.md`, SeederModule), the
> content step restores the concepts, their reviews and the named entities
> before the questions, overwriting nothing, and prints
> `Question intelligence: concepts added N of N ...`. No OpenAI spend: what
> the files hold is never paid for again.

> ⚠ **Since 2026-12-27 the seed goes in with no classification, and only
> so.** The question seed is `questions.bulk.v3.json` again, the bank before
> the POCs, and every seed run needs `SEED_WITHOUT_CLASSIFICATION=1`: a line
> in `.env` on a server and in `.env.local` here, as both example files have
> it, or `-e` on the run. Without it the content step refuses
> with `The seed files changed after the classification manifest was written
> (questions)` and writes no paper and no question. **Do not re-hash the
> manifest to get past that**: the old classification would come back.
> The line comes out when classification v2's Phase 6 exports new files
> (qbank-api `doc/roadmaps/classification-v2.md`). A question already in the
> database keeps the classification it has. The next note is how the lock
> works when the seed carries classifications.

> ⚠ **The question seed is classified, and the classifications are locked to
> one taxonomy revision** (API commit `36b2fd3`, 21 October 2026). Every
> question in the question seed (`questions.bulk.v4.json` from 2026-12-20 to 2026-12-27,
> `v3` from 2026-11-27, `pscdatabuilder.questions.json` before) that carries
> an AI classification carries one made against the bundled taxonomy
> (`2026-12-27-v2.2` since classification v2, which keeps every id of
> `2026-10-21-review-4`), pinned by `pscdatabuilder.classification-manifest.json`.
> Since v4 a seed row may also carry none (78 questions, most of them ones the
> PDF extractor brought in and the classifier has not filed) or a topic-only
> one (6; qbank-api decision 0051's
> amendment of 2026-12-20): those seed as they are and the next classifier
> run files them. Three things follow:
>
> - **Any database seeds cleanly**, fresh or with an older taxonomy: the script
>   applies the bundled revision first, then the content passes. No OpenAI spend
>   is involved; the classifications come from the seed file.
> - **The content step refuses when the active taxonomy is not the bundled one**
>   (`The active taxonomy is not the bundled one. Run taxonomy:apply, then
>   import again`). Nothing is written. The seed step cannot meet it, since it
>   applies the taxonomy first; `seed-content.js` run on its own can.
> - **A re-run overwrites classification reviews.** Papers and question content
>   stay idempotent, but every question's classification is replaced with the
>   seed's, including decisions a reviewer made in the admin app. Once reviews
>   have started on a database, do not re-run the seed against it.
>
> The lock covers the question seed, the paper seed (`exam-papers.bulk.v3.json`) and
> `taxonomy-seed.json` (manifest version 2, API decision 0051). An edit to any
> of them makes every import refuse with `The seed files changed after the
> classification manifest was written (...)` until the manifest is re-hashed.
> **Re-hash in a local API checkout, never on a server** (a manifest rewritten
> inside the image is lost on the next deploy), with
> `pnpm run seed:rehash-manifest` (`-- --write --reason "..."` to write), and
> commit the manifest with the seed list (`seed:verify -- --write`). That is free for fields the classifier never saw; an edit it did see
> must be accepted explicitly or re-classified, which costs about USD 50.
> Details, the exit plan and the image-size options:
> [qbank-api/doc/taxonomy/local-seed-classification.md](../qbank-api/doc/taxonomy/local-seed-classification.md).

To run an exact published build instead of your working tree:

```bash
export API_IMAGE=ghcr.io/mroshan74/qbank-api
export WEB_IMAGE=ghcr.io/mroshan74/qbank-admin
export LEARNER_IMAGE=ghcr.io/mroshan74/qbank-learner
export WRITER_IMAGE=ghcr.io/mroshan74/qbank-writer
export HOMEPAGE_IMAGE=ghcr.io/mroshan74/qbank-homepage
export API_TAG=a1b2c3d WEB_TAG=a1b2c3d LEARNER_TAG=a1b2c3d WRITER_TAG=a1b2c3d HOMEPAGE_TAG=a1b2c3d
./scripts/local.sh pull
./scripts/local.sh up -d --no-build
```

Other useful bits:

```bash
./scripts/local.sh logs -f api      # follow API logs
./scripts/local.sh down             # stop, keep data
./scripts/local.sh down -v          # stop and wipe the database
```

MongoDB is published on **27018** (not 27017) so it never collides with a
MongoDB you already run. It is a throwaway container: this stack never touches
Atlas, so a demo cannot damage real data.

### A second stack for batches

The main local stack holds the PDF import review, so the work in the workspace's
[institute-batches.md](../docs/roadmaps/institute-batches.md) is built and checked on a copy beside it.
`scripts/batches.sh` lays `compose.batches.yml` over `compose.local.yml` and names the project
`qbank-batches`, so containers, volumes and image tags (`:batches`) are its own.

```bash
./scripts/batches.sh copy-db                  # first: its empty database from the main one's, read only
./scripts/batches.sh up -d --build            # build your working tree and start it
./scripts/batches.sh up -d --build learner    # one service
./scripts/batches.sh code                     # the last sign-in code a learner was sent
./scripts/batches.sh down                     # stop, keep its data
```

→ http://localhost:8090 (admin), 8091 (learner), 8092 (writer), 8093 (homepage), and MongoDB on
127.0.0.1:27028.

- It reads neither `.env` nor `.env.local`. It has no OpenAI key, no Telegram bot, no ops bot and no
  bucket, and it writes sign-in codes to its log instead of sending an SMS. Pictures kept in the
  bucket do not show.
- Its Studio is built with `VITE_LEARNER_URL=http://localhost:8091`, so the links it hands out (a shared
  paper, an institute's page) open the learner app beside it. Everywhere else the admin's image keeps
  production's address, its Dockerfile's default.
- A setting of its own goes in `.env.batches`, which git ignores: a development bot's token for the
  Telegram roadmaps, for example. Never the main stack's bot, since two programs reading one bot's
  messages knock each other out.
- `copy-db` fills an empty database only. To copy again, `./scripts/batches.sh down -v` first, which
  wipes this stack's data and no other's.
- **Both scripts build whatever the repos have checked out.** Before rebuilding the main stack, switch
  them back to their trunks.

---

## Prerequisites — provisioned by whoever owns the server

Server provisioning belongs to the platform team, not to an application
deploy. **Nothing in this repo installs packages, creates users or groups,
writes SSH keys, edits `sshd_config`, or configures the firewall.** The setup
script checks for what it needs and stops with a specific ask when something
is missing.

The following must already be true before the application can be set up:

| Requirement | Notes |
|---|---|
| Docker Engine + the Compose plugin | `setup-app.sh` verifies, never installs |
| An account to SSH in as, able to reach the Docker socket (typically via the `docker` group), that the developer doing setup can log in to | never created here. A dedicated service account is preferred; `root` works |
| The CI public key installed on that account's `authorized_keys` | needed before the first CI *deploy*, not before setup. Never written here — you generate the keypair (below) and hand over the public half |
| `/opt/qbank`, owned by that account | the one thing `setup-app.sh` offers to do itself — it prints the `sudo install -d` and waits for a `y` before running it. Answer `n` and it stops, unchanged |
| Inbound 80 and 443 reachable, and SSH reachable from GitHub Actions | never changed here |

---

## Set up the application

A one-time manual step, run by a developer after the server is handed over and
**before the first CI deploy**. CI never runs it — CI only runs `deploy.sh`,
which is on the server because this put it there.

```bash
ssh <account>@<vps>
curl -fsSL https://raw.githubusercontent.com/mroshan74/qbank-deploy/main/scripts/setup-app.sh | bash
```

**Whichever account you SSH in as is the account CI must use.** The script
checks *that* account — not a hardcoded one — for Docker access and write
access to `/opt/qbank`, and prints it at the end as the value for the
`VPS_USER` secret. Setting up as one account while CI connects as another is
the classic failure: `deploy.sh`'s `git pull` and its `sed -i` on `.env` both
need to write there, and fail with "permission denied" otherwise.

It then clones this repo to `/opt/qbank` and creates `.env` from the
template. It prints the remaining manual steps when it finishes, and also
saves them to `/opt/qbank/REMAINING-STEPS.txt` in case your session
drops before you're done — `cat` that file anytime, or just re-run the script;
it's idempotent and safe to repeat.

**It stops and asks twice**, and in both cases prints the exact command before
running anything:

| Prompt | If you answer `y` | If you answer `n` |
|---|---|---|
| Create (or hand over) `/opt/qbank` — the one privileged command | runs that single `sudo` and continues | stops immediately, server unchanged, and prints the command to pass to whoever administers it |
| Log in to ghcr.io | asks for your GitHub username and PAT (input hidden, piped straight to `--password-stdin` — never echoed, never a shell argument, never written anywhere but Docker's own config) | carries on; it stays in the printed steps for later |

It skips the second prompt entirely if credentials for `ghcr.io` are already
stored, and the printed steps reflect what is actually still outstanding — a
login you completed does not sit there looking pending. Prompts read from
`/dev/tty`, so they work under `curl … | bash`; with no terminal at all
(a non-interactive run) both answer "no".

**A key dedicated to CI.** Generate one (don't reuse a personal key):

```bash
ssh-keygen -t ed25519 -C qbank-ci -f ci-deploy-key
```

Hand `ci-deploy-key.pub` to whoever manages access on that server, to be
installed on the account above. Then, in the GitHub settings of **all five**
app repos — `qbank-api`, `qbank-admin`, `qbank-learner`, `qbank-writer`,
`qbank-homepage` — add these secrets:

| Secret | Value |
|---|---|
| `VPS_HOST` | Server IP or hostname |
| `VPS_USER` | The account `setup-app.sh` ran as — it prints the exact value |
| `VPS_SSH_KEY` | Contents of `ci-deploy-key` (the private half) |
| `VPS_SSH_KEY_PASSPHRASE` | The passphrase you set above |

That covers the **push**: CI authenticates to GHCR with the built-in
`GITHUB_TOKEN`, no secret to add. It does not cover the **pull** — all five
GHCR packages are private (they inherit that from the source repos), and the VPS
has no access to `GITHUB_TOKEN`, so it needs its own one-time login before
the first deploy. `setup-app.sh` offers to do this for you; to do it by hand
instead, or later:

```bash
ssh <VPS_USER>@<vps>
# Generate at github.com/settings/tokens — classic PAT, scope: read:packages
echo "<PAT>" | docker login ghcr.io -u <your-github-username> --password-stdin
```

One-time only: Docker persists this to that account's `~/.docker/config.json`,
so every later `docker compose pull` — CI-triggered or by hand —
authenticates automatically from here on. Skip this entirely by
making the five GHCR packages public instead (repo → Packages → package →
Package settings → visibility) if you'd rather not manage this credential.

**Bring Traefik up before the app stack.** The `compose.traefik.yml` stack
owns the shared `traefik_proxy` network; `compose.prod.yml` joins it as
`external`, so starting the app stack first on a fresh server fails with
`network traefik_proxy declared as external, but could not be found`.

---

## Deploy

**Normally you do nothing.** Push to the default branch in any of the five app
repos and CI builds, publishes to GHCR, and runs `deploy.sh` over SSH. Note the
branch differs: `master` for the api and admin, **`main`** for the learner app,
the writer portal and the homepage. (This
infrastructure repo is on `main` too, which is what `deploy.sh`'s `git pull` and
the `setup-app.sh` bootstrap URL both track.)

| Repo | Service | Image |
|---|---|---|
| `qbank-api` | `api` | `ghcr.io/mroshan74/qbank-api` |
| `qbank-admin` | `web` | `ghcr.io/mroshan74/qbank-admin` |
| `qbank-learner` | `learner` | `ghcr.io/mroshan74/qbank-learner` |
| `qbank-writer` | `writer` | `ghcr.io/mroshan74/qbank-writer` |
| `qbank-homepage` | `homepage` | `ghcr.io/mroshan74/qbank-homepage` |

By hand, on the server:

```bash
cd /opt/qbank
./scripts/deploy.sh api a1b2c3d
./scripts/deploy.sh web a1b2c3d       # staff back office
./scripts/deploy.sh learner a1b2c3d   # learner-facing app
./scripts/deploy.sh writer a1b2c3d    # question writer portal
./scripts/deploy.sh homepage a1b2c3d  # marketing site
```

**The very first deploy on a brand-new server works through CI too, in the
right order.** Step 5 below normally polls `/api/readyz` *through the nginx of
the tier just deployed*, and an `api` deploy is proved through `web`. On a
server where nothing has ever run there is no `web` container yet, so
`deploy.sh api` notices, says `No running web container to probe through`, and
proves the api at its own port (`127.0.0.1:5000/api/readyz` inside the api
container) instead. Every frontend deployed after that is proved through its
own nginx against an api that is already serving. So the push order on a fresh
box is **api first**, then the frontends (the homepage starts without the api,
but shows no prices and takes no demo requests until there is one);
the paste-ready version is [QUICKSTART.md → First deploy on a new
server](QUICKSTART.md#first-deploy-on-a-new-server-the-qfoundryin-hosts).

To start everything at once by hand instead, after every `*_TAG` in `.env`
(`API_TAG`, `WEB_TAG`, `LEARNER_TAG`, `WRITER_TAG`, `HOMEPAGE_TAG`) names a
published tag:

```bash
docker compose -f compose.prod.yml -p qbank up -d
```

Adding a new frontend to a stack that is already running needs no special
handling either: `deploy.sh` creates the container in step 4 and probes it in
step 5, and the api it proxies to is already serving.

`deploy.sh` will:

1. `git pull` this repo, so the config is the committed one
2. check the server's `.env` has every key present in `.env.example`, and
   **abort before touching anything** if not
3. write the tag into `.env` (`API_TAG` / `WEB_TAG` / `LEARNER_TAG` /
   `WRITER_TAG` / `HOMEPAGE_TAG`, and `BUILD_ID` for the api)
4. pull the image, then recreate only that one service
5. poll `/api/readyz` **from inside the nginx container of the tier just
   deployed** — the real browser path. `learner` and `writer` deploys are
   verified through their own nginx; `api` and `web` deploys go through `web`
   (or, when no `web` container exists yet, the api is probed at its own port);
   the `homepage` has no `/api/readyz` and is probed at its own `/healthz`
6. prune images older than 7 days, keeping a week of rollback targets

Step 5 normally costs 3–10 seconds: the loop probes once *before* its first
sleep, so a container that is already serving passes immediately. The 60s in
the script is the failure deadline, not the usual cost. It is not redundant
with the container healthchecks below — plain Compose only *reports* health, it
never restarts an unhealthy-but-running container, and `restart: unless-stopped`
fires on process exit rather than on unhealthy.

**Only one deploy runs at a time.** `deploy.sh` takes an exclusive `flock` on
`.deploy.lock` in this directory and waits up to 5 minutes for a running deploy
to finish. The lock is shared across accounts (the file is created `0666`), so a
hand-run rollback as `root` and a CI deploy as `VPS_USER` still exclude each
other. This is not covered by GitHub's `concurrency:` group, which is per-repo
and so cannot serialise the five app repos' deploys against each other.

Expect a few seconds of downtime while the container restarts. That is
accepted: this pipeline optimises for fast, verified iteration rather than
availability. Real zero-downtime needs two API replicas, which needs a
distributed lock first (see *Known constraints*).

### Refresh to the latest images by hand (no pipeline yet)

Until the git pipelines are driving deploys, the fastest loop is to point the
stack at `latest` and pull. All five workflows already publish `:latest`
alongside the immutable `:<short-sha>` tag, so this picks up whatever was last
built without anyone having to look a SHA up.

```bash
cd /opt/qbank
./scripts/deploy-latest.sh          # stop, pull, start, verify
./scripts/deploy-latest.sh --seed   # ...and seed a freshly cleared database
```

| Flag | Does |
|---|---|
| *(none)* | `down`, `pull`, `up -d`, then probe every nginx tier (`/api/readyz` through the three app tiers, `/healthz` on the homepage) |
| `--seed` | also runs the `seed` profile, with the api stopped for it and started again after, whether or not the seed passed ([What a seed needs](#what-a-seed-needs)); about two minutes without the api |
| `--no-down` | skip the stop, so compose recreates only services whose image ID changed and an unchanged frontend is not bounced |
| `--tag <tag>` | point all five services at a pinned tag instead of `latest` |

It shares `deploy.sh`'s guarantees deliberately: the same `.env`-against-
`.env.example` key check **before anything is touched**, the same `.deploy.lock`
so a hand-run refresh and a CI deploy cannot interleave their `sed -i` on `.env`,
and the same `git pull --ff-only` so the server runs committed config. What it
does *not* share is the rollback trail — see the second warning below.

Where it differs from `deploy.sh`, and why both exist:

| | `deploy.sh` | `deploy-latest.sh` |
|---|---|---|
| Scope | one service | all five |
| Tag | pinned short SHA | floating `latest` (or `--tag`) |
| Restart | `up -d --no-deps <svc>` | full `down` then `up -d` |
| Rollback trail | yes, `.env` records the tag | no, while the tag floats |
| Runs from | CI, and by hand | by hand only |

Doing it without the script, which is all the script does:

```bash
cd /opt/qbank

# once: point every service at the newest published image
sed -i 's/^API_TAG=.*/API_TAG=latest/;s/^WEB_TAG=.*/WEB_TAG=latest/;s/^LEARNER_TAG=.*/LEARNER_TAG=latest/;s/^WRITER_TAG=.*/WRITER_TAG=latest/;s/^HOMEPAGE_TAG=.*/HOMEPAGE_TAG=latest/' .env

# each refresh: stamp a fresh BUILD_ID, stop, pull, start
sed -i "s/^BUILD_ID=.*/BUILD_ID=$(date +%y%m%d%H%M)-latest/" .env
docker compose -f compose.prod.yml -p qbank down
docker compose -f compose.prod.yml -p qbank pull
docker compose -f compose.prod.yml -p qbank up -d
```

**Re-stamping `BUILD_ID` is not cosmetic.** It is what retires sessions minted by
the previous build ([0004](../qbank-api/doc/decisions/0004-stateless-jwt-with-profile.md)),
which `deploy.sh` gets for free by writing the image tag into it. A `latest` tag
never changes, so without this line a tester keeps a token issued against the old
build and the version reported by `GET /api/readyz` and in the admin sidebar goes
stale.

> ⚠ **Never add `-v` to that `down`.** It deletes the `ai_tagging_jobs` volume,
> and OpenAI batch jobs run for minutes to 24 hours with their artefacts on it;
> and the `qbank-pdf-import` volume, with the file and pictures of every open
> PDF import (qbank-api decision 0088), which a reviewer still has to read;
> and the `qbank-learning-content` volume, with learning content's pictures and
> published copies while they are kept on disk (decision 0093).
> (The `qbank-paper-files` volume, decision 0095, is only a cache of drawn
> question papers: losing it costs redraws, not data.)
> It is also **not** a way to reset the database: that is MongoDB Atlas, which no
> compose command here touches.

> ⚠ **`latest` trades away rollback.** `rollback.sh` works by redeploying a
> pinned tag, and while `.env` says `latest` there is no record of which build is
> live — `docker compose -f compose.prod.yml -p qbank images` gives you the
> image IDs and nothing more. This is a deliberate convenience for MVP test runs.
> When the pipelines land, go back to pinned short-SHA tags, which is exactly what
> `deploy.sh` writes and why `compose.prod.yml` says never `:latest`.

Paste-ready version, with the seed step: [QUICKSTART.md](QUICKSTART.md#5-pull-the-latest-build-and-restart-everything).

### Container health

All five services carry a Docker healthcheck, so `docker compose -f
compose.prod.yml -p qbank ps` reports real status rather than just "Up":

| Service | Probe | Means |
|---------|-------|-------|
| `api` | `GET /api/readyz` on `127.0.0.1:5000` | process is up **and** MongoDB is connected |
| `web` | `GET /healthz` on `127.0.0.1:80` | admin nginx is serving (deliberately does not depend on the api) |
| `learner` | `GET /healthz` on `127.0.0.1:80` | learner nginx is serving (same — independent of the api) |
| `writer` | `GET /healthz` on `127.0.0.1:80` | writer nginx is serving (same — independent of the api) |
| `homepage` | `GET /healthz` on `127.0.0.1:80` | the marketing site's nginx is serving (deliberately does not depend on the api) |

The api gets a 30s `start_period` for Nest boot plus the first Mongo
connection; failures inside that window don't count against it.

## A test stack on the server

A second copy of Studio, the learner app and the writer app on the production server, on a domain of its
own (`trynbuild.com` for the first), for trying a build and its Telegram bot before production has it.
There may be several. **Every step, in order: [TEST-STACK.md](TEST-STACK.md).**

`scripts/test-stack.sh` lays `compose.test.yml` over `compose.prod.yml`. `STACK_NAME` in the stack's own
`.env` goes into every name, and the domain is set there too, so neither is written in a file here.

| | Production | A test stack named `test` |
|---|---|---|
| Folder | `/opt/qbank` | `/opt/qbank-test` |
| Containers, volumes | `qbank-*` | `qbank-test-*` |
| Network | `traefik_proxy` | `qbank-test`, which Traefik joins |
| Database | the one in its `.env` | `qbank-test`, on the same cluster |
| Images | CI's | `scripts/test-images.sh` on a PC, tagged `:test` |

**Never put one on `traefik_proxy`.** Every frontend calls its API by the plain name `api`, so on one
network production's visitors could be answered by a test API. **Never run `deploy.sh`,
`deploy-latest.sh` or `rollback.sh` in its folder:** they act on production's containers from any folder.
`check-hosts.sh` stops them there, as long as that folder's `.env.example` is unchanged.

## Roll back

Every build is published under its own immutable short-SHA tag, and
`compose.prod.yml` resolves whatever tag `.env` names. So rollback is just a
deploy of an older tag:

```bash
cd /opt/qbank
./scripts/rollback.sh api                   # list tags available on this host
./scripts/rollback.sh api 9f8e7d6           # go back to that build
./scripts/rollback.sh learner 9f8e7d6       # same, for the learner app
./scripts/rollback.sh writer 9f8e7d6        # same, for the writer portal
./scripts/rollback.sh homepage 9f8e7d6      # same, for the marketing site
```

Or from the GitHub UI, without SSH: **Actions → Build, Push & Deploy → Run
workflow**, and put the old tag in the `tag` input. That path skips the build
entirely and only redeploys.

`deploy.sh` prints the tag it replaced at the end of every run, so the value to
roll back to is always in the previous deploy's log.

### Rolling back learner sign-in

`OTP_PROVIDER` looks like a switch you can flip back, and only one of its values
is actually a rollback:

| Value | As a rollback |
|---|---|
| revert the api image tag | ✅ The real one. Sign-in goes back to whatever the older build ran |
| `msg91` | ✅ Only once DLT template registration lands, and only after adding `MSG91_AUTH_KEY` / `MSG91_TEMPLATE_ID` to both `.env` and `.env.example` |
| `console` | ❌ **Not a rollback.** No SMS is sent, and the code is withheld from the response because `NODE_ENV=production`. That is not a degraded sign-in, it is no sign-in |

## Rotate a secret

```bash
ssh <VPS_USER>@<vps>
cd /opt/qbank
nano .env                                  # edit the value
./scripts/deploy.sh api "$(sed -n 's/^API_TAG=//p' .env)"   # redeploy the same tag
```

Rotating `JWT_SECRET` signs everyone out, which is the intended effect.

## Switch a feature on or off

Feature flags are platform-wide on/off switches inside the API
(`qbank-api/doc/decisions/0074-feature-flags.md`, reference
`qbank-api/doc/10-feature-flags.md`). They need nothing from this repo: no
compose change, no `.env` key, no redeploy. The flags live in the API's
database, and every app reads them over its own `/api` proxy.

- **Where.** The admin app, signed in as the superadmin: **Settings >
  Platform > Feature flags** (Manage > Feature flags before 2026-11-26). One row per flag with its description, which apps read it and what
  it ships as; a switch; and Reset, back to the shipped default.
- **How long it takes.** Every open tab of every app asks again once a minute
  and when it comes back to the front, so a flip reaches everyone within about
  a minute, with no reload. The API itself follows at once; its own copy is
  re-read every 30 seconds and straight after a write from the page.
- **What a flag does, and does not do.** It hides a feature's entry points and
  makes its routes answer `404` with "This feature is not switched on." It
  never decides who may read data; roles and permissions do that, and the list
  of flags is public.
- **During an outage.** An app that cannot reach the API uses each flag's
  shipped default, so a live feature stays visible and an unreleased one stays
  hidden.
- **After a database rebuild.** The overrides are one row in `app_settings`
  (key `feature-flags`), so a bootstrap of a fresh database puts every flag
  back to its shipped default. Set them again from the page.

Quick check from the server or any machine (the endpoint is public, so no
token):

```bash
curl -s -D - -X POST "https://<ADMIN_HOST>/api/ofrep/v1/evaluate/flags" \
  -H 'Content-Type: application/json' -d '{"context":{}}'
```

Expect `200`, `Cache-Control: no-store`, an `ETag`, and a body of every flag:
`{"flags":[{"key":"...","value":false,"reason":"STATIC","variant":"off"}, ...]}`.
The same request through `<LEARNER_HOST>` and `<WRITER_HOST>` answers the same
body and the same `ETag`, because all three proxy to the one API; a different
`ETag` on one host means that host's `/api` is reaching a different API, which
is a deploy fault. A flag still reading as its shipped value a minute after a
flip means the page's write did not land: check `docker logs qbank-api`.

## Switch question intelligence on

Question intelligence (`qbank-api` decisions 0079 and 0086; the workspace
root's `docs/roadmaps/question-intelligence-rebuild.md`) is the back office's
**Intelligence** menu in the admin: Overview, Runs, Patterns, Knowledge graph,
Concepts and Explanations, plus Asked before and the Related tab on a
question. Explanations a person or the checked rule accepted are written onto
their questions, so they also show in the learner app's quiz review. The
writer app shows none of it, and nothing else reaches the learner app.

**The first deploy, in order:**

1. **`.env` keys.** None is required. The queue is on by default
   (`QUESTION_INTELLIGENCE_QUEUE_ENABLED`, every 60 s,
   `QUESTION_INTELLIGENCE_QUEUE_INTERVAL_MS`); it does free work only and
   needs no key. `OPENAI_API_KEY`, already set for AI tagging, is what lets a
   superadmin start a **paid run** from Intelligence › Runs; nothing spends on
   its own. The model keys (`QUESTION_INTELLIGENCE_CONCEPT_MODEL`, `_EMBED_`,
   `_VERDICT_`, `_EXPLAIN_MODEL`) are read only when a run names no preset.
   `QUESTION_INTELLIGENCE_EXPLAIN_AUTO_ACCEPT=true` lets the checked rule accept
   explanations from a run on this server; the restored ones below were
   accepted on the owner's machine and are written onto their questions
   either way. Every key is described in the table at the top of this file
   and commented out in `.env.example`.
2. **Deploy the API, then the admin.** The admin's Intelligence screens need
   the API's routes and the run enums on `/api/config`. The writer needs no
   deploy for this feature (its only change is its drift manifest) and the
   learner app needs none.
3. **The seed restores the paid results.** The seed folder holds the bundle
   beside the question seed ([The seed files](#the-seed-files)): concepts, the named options, every
   question's vector, the model verdicts, explanations, independent answers and
   the matches a person confirmed or rejected, and since decision 0092 the fact
   cards with their vectors, the answer-key checks and the concept merges a
   person decided. The seed step of
   [Bootstrap a fresh database](#bootstrap-a-fresh-database) puts them back,
   fills in what is missing and never overwrites; it prints a `Question
   intelligence:` line per file. A database that is not rebuilt gets them from
   the same seed step, which is safe to re-run.
4. **The queue indexes the bank.** On its first start the queue works through
   every published question: fingerprints, word-for-word matches, the option
   entities, then the restored vectors and verdicts as matches, the accepted
   explanations onto their questions, and last the pattern snapshots and the
   knowledge map. It writes at most 30 times a second, so about an hour for
   today's bank (measured 64 minutes locally). Watch `ops.questionIntelligence`
   on `GET /api/health/load` (superadmin): `pending` falls to 0. Nothing has
   to be started by hand.
5. **Switch the flag on.** `question-intelligence` ships **off**. Once
   `pending` is 0, switch it on at Settings › Platform › Feature flags (see
   [Switch a feature on or off](#switch-a-feature-on-or-off)). Off, every
   Intelligence screen is hidden and its routes answer `404`; the queue keeps
   working either way.

**Memory.** One api container, as for AI tagging: the queue holds an
in-process lock. A full snapshot rebuild peaked at 351 MiB with the heap capped
at 400 MB (`NODE_OPTIONS=--max-old-space-size=400`, rebuild Phase 6), and the
vector matrix is held only while there are matches to make. The seed's restore
needs more, in a container of its own since 2026-12-26, so the api's memory no
longer has to hold it: [What a seed needs](#what-a-seed-needs).

**Database size.** Rebuilt from bundle v2 with every result (2026-12-05), the
database holds about 232 MB of data and 27 MB of indexes (about 102 MB
stored), about half the free Atlas plan's 512 MB. The largest are the
questions (74 MB), explanations (48 MB) and entities (40 MB). A local stack
with the run history restored has another 178 MB in `intelligence_run_items`,
which production never has.

### Rebuild question intelligence from scratch

The section above restores the paid results from the bundle, so a rebuilt
database costs nothing. This is what to do when there is **no bundle to
restore**, or a change makes it stale (the table at the end): a database seeded
with questions and exam papers only, every result made again, then exported as
a new bundle. It is usually done on the local stack
([Run it locally](#run-it-locally)) and the bundle shipped in the api image; a
server works the same way.

**Two kinds of work.** *Free* work is the queue's: it starts by itself, calls no
model and reads only the questions. *Paid* work is a **run** a superadmin starts
from Intelligence › Runs, one or more stages, each priced in a preview before
anything is sent. Every result is stored with its prompt version and a hash of
its input, and a run skips whatever already has a result for both, so nothing is
paid for twice; that is also why a restored bundle costs nothing.

**The order, and why:**

0. **Deploy and seed** (free). Deploy the API, then the admin, and run the seed
   step of [Bootstrap a fresh database](#bootstrap-a-fresh-database). Leave the
   `question-intelligence` flag off.
1. **The queue indexes the bank** (free, about an hour). In order: a
   fingerprint for every question; word-for-word matches (the same question,
   the same question with other options, the same question with another
   answer); Asked before from word-for-word repeats only; the **option
   entities** (each answer option, normalised, which the facts are built from);
   the pattern snapshots per exam level (the forecast and each list's track
   record) and each customer's view against them; and the knowledge map, one
   node a spelling until there are concepts. Wait until `pending` is 0 on
   `GET /api/health/load` before any paid run: the concepts run is made of the
   entities this step writes.
2. **Concepts** (paid; after step 1). One model call an option entity of the
   previous-year papers names the thing it refers to: "Thiruvananthapuram",
   "Trivandrum" and "TVM" become one concept, and a word that means different
   things in different subjects gets one concept a meaning. It feeds the
   Knowledge graph (nodes by meaning, not spelling), the concept forecast on
   Patterns, the Concepts page where a person confirms or rejects, and the
   Facts an explanation's notes link to. The snapshots and the map rebuild by
   themselves once concepts change.
3. **Embed and verdict**, one run with both stages (paid; needs only step 1, so
   it may run alongside step 2). *Embed* turns every published question, an
   organization's own included, into 256 numbers; they are compared in memory
   for free, and a pair from 0.80 with the same answer and the same figures
   becomes a match at once. *Verdict* has a model read the pairs the rule could
   not settle (from 0.75) and say whether they ask the same fact; it reads
   embed's stored vectors, so it comes after embed in the same run or later on
   its own. It feeds Asked before (same-fact repeats now count too) and the
   question drawer's Related tab.
4. **Independent answers and explanations**, one run with both stages, in that
   order (paid; **after step 2**). *Independent answer* puts each
   previous-year question to a model that is not told the key: it is the
   explanation rule's gate, and it flags a key that may be wrong. *Explain*
   writes a teaching note a previous-year question (why the answer is right, a
   note per option or statement, one fact). With
   `QUESTION_INTELLIGENCE_EXPLAIN_AUTO_ACCEPT=true` the rule accepts a note
   whose checks pass and whose independent answer agrees with the key, writes
   it onto the question (so the learner app's quiz review shows it) and puts
   2% aside for a person to check. A note links to concepts only when it is
   written, so explanations made before concepts never get their Facts.
5. **People review** (free): the Concepts page, the Related tab's matches and
   the explanations put aside on the Explanations page. A rejection is kept,
   and a rejected concept or match is never proposed again.
6. **Export the bundle** with the commands in `qbank-api/doc/02-modules.md`
   ("Question-intelligence results are seeded too"), then the steps there under
   "A new version of a seed file", and check it on a freshly reseeded
   stack: every paid stage's preview must find nothing to send.

```
questions ─► [1 queue, free] ─► option entities ─► [2 concepts] ─┬─► map, concept forecast, Concepts page
     │                                                            └─► [4 answer check ─► explain] ─► notes on questions
     └──────► [3 embed ─► verdict] ─► same-fact matches ─► Asked before, Related tab
```

Before each paid stage's full run, run its priced sample on a few hundred
units and read the answers; a full run waits for that and the owner's yes.

**Cost and time for today's bank** (about 14,900 questions, 2026-12; GPT-6
Luna first, GPT-6.1 Terra as the second try where an answer fails the checks in
code; `text-embedding-3-large` for embed):

| Run | Units | Batch | Queue |
|---|---|---|---|
| Concepts | 29,278 option entities | $1.59 (estimate) | $3.19 (estimate) |
| Embed | 14,858 questions | $0.21 (paid) | about $0.45 |
| Verdict | 3,146 pairs (from embed) | $0.40 (paid, second tries included) | about $0.80 |
| Independent answers and explanations | the previous-year questions | $2.87 (estimate) | $5.74 (estimate) |
| **Total** | | **about $5** | **about $10** |

Add $1 to $2 for the samples (rebuild Phase 19's were $1.17). It grows roughly
in step with the bank. **Batch** is half the price but slow: OpenAI promises
only within 24 hours, the concept parts of December 2026 took 21 to 23 hours
each, and only two parts (5,000 requests each, 10,000 for independent answers)
are out at once across every run, so a whole rebuild in Batch takes three to
five days. **Queue** calls the model directly, four calls at a time, and takes
hours. A Batch run's unsent work can be moved to Queue mid-run the way Retry in
Queue does it, by setting the run's pending items to Queue mode
(rebuild Phase 22a did this for concepts).

**When a paid rebuild is needed.** A rebuilt database never needs one: the
bundle restores it. What makes results stale:

| Change | What runs again |
|---|---|
| New or edited questions | Only those questions (their input hash changes): a small run, nothing from scratch. |
| A stage's prompt version (`qi-concept-v4` to v5, for example) | That whole stage; a new concepts prompt also means explanations again if their Facts should follow. |
| The embedding model or its size | Embed, then verdict. |
| `NORM_VERSION` (how option text is normalised) | The entities change, so concepts, then explanations for their Facts. |
| Code that touches neither prompts nor normalisation | Nothing. |

So a breaking change reruns its own stage and what sits after it in the
diagram, and ends with step 6: a new bundle version.

## Switch the PDF extractor on

The PDF question import (`qbank-api` decision 0088; `qbank-api/doc/roadmaps/pdf-question-import.md`)
is the admin's **PDF extractor** menu: an annotated previous-year exam PDF
uploaded by the vendor's staff, parsed and priced on upload, read by GPT-6.1
Terra once a person presses Start, and reviewed a question at a time into
draft questions on a draft original paper. **It ships off and stays off on
this server** (the `pdf-question-import` flag, `defaultValue: false`): imports
run on the owner's PC against the local stack, and the accepted questions
reach this server the way every question does, through a new version of the
questions seed ([The seed files](#the-seed-files)). With the flag off nothing here renders a page or
calls a model, the admin shows no menu, and the routes answer `404`.

**What this server already carries** (so a deploy needs nothing): the code and
the worker (idle while no import is started), the `qbank-pdf-import` volume for
an import's file and crops (empty here), and the four `PDF_IMPORT_*` keys,
optional and commented out. The canvas package the renderer uses
(`@napi-rs/canvas`) ships a musl build and runs on the `node:22-alpine` image as
it is; the admin's nginx takes a request of up to 6 MB, so a file at the
dialog's 5 MB limit fits with its form around it.

**Before switching it on here, scale the box.** Measured on the local stack
with the API's heap capped at 400 MB (Phase 5, 2026-12-08; the table is in
`qbank-api/doc/roadmaps/pdf-question-import.md`): the peak is the **upload's
render**, not the reading. Parsing and cropping a 40-page paper took 9.5 s and
14.5 s of CPU across threads (a denser 25-page paper 17 s and 31 s), and the
api process's memory high-water mark rose to **875 MiB** over fourteen uploads
in one container's life (two page bitmaps and pdf.js's native memory, outside
the 400 MB heap; 647 MiB after three); a reading then holds under 320 MiB for
two to four minutes, mostly waiting on the model (four questions in flight). Today's
box is 2 cores and 2 GB shared with the four frontends and Traefik, and the
seed's restore, in its own container, takes up to 1.4 GB while it runs
([What a seed needs](#what-a-seed-needs)). Give the box 4 GB, or move the API to its own, then:

1. **`.env` keys.** None is required; `OPENAI_API_KEY` is already set for AI
   tagging and is what a real reading uses. Uncomment a `PDF_IMPORT_*` key only
   to change a default.
2. **Deploy the API, then the admin** (the usual order; nothing else changes).
3. **Switch the flag on** at Settings › Platform › Feature flags (see
   [Switch a feature on or off](#switch-a-feature-on-or-off)). The menu
   appears for the vendor's staff with `question:import` (the `admin` role's
   default and the superadmin).
4. **Watch the first import** on `GET /api/health/load` (superadmin) and
   `docker stats`: the container's memory while it reads, and the worker's
   state on PDF extractor › Overview (the queue pill).

Switching the flag off again hides the menu and refuses the routes at once;
open imports keep their rows and files for the 30 days.

## Measure the server for paper PDFs

Since `qbank-api` decision 0095 every question paper's PDF is drawn by the API
with Typst, in a child process inside the `api` container, and the apps draw
nothing. That moves work from phones onto this box, so measure it once, before
the first deploy that carries it, and settle whether 2 GB is enough.

On the server, with the API image you are about to deploy:

```bash
./scripts/measure-paper-pdfs.sh <api image tag>
```

It runs a throwaway container from that image, held to one CPU and 700 MB,
with no network: made-up 100-question papers, no database, nothing sent, its
files removed at the end. The running stack is untouched. About a minute.

How to read what it prints:

| Line | Good | Look again |
|---|---|---|
| A new paper drawn, median | under 1 s | over 3 s: the first reader of a new paper waits that long |
| A reader's copy of a kept paper | under 5 ms | over 20 ms |
| Ten new papers asked for at once | under 10 s | over 30 s |
| Peak memory, together | under 500 MB | over 600 MB |
| Box memory free after | 300 MB or more | under 300 MB: the box needs 4 GB |

If the box is short of memory, the choice is the owner's: 4 GB, or the API on a
box of its own. Nothing here can make the drawing cheaper than the figures say.

**Deploy order for this change:** the API first, then the admin and the
learner at once. The API no longer has the old claim, record and upload routes,
so an app left on its old image cannot download a paper until it is deployed
too. The `qbank-paper-files` volume is created by the first `up`.

## Switch learning content on

Learning content (`qbank-api` decision 0093; `qbank-api/doc/roadmaps/learning-content.md`)
is revision notes drafted from the bank, reviewed by a person in the admin and
published. **It ships off and stays off on this server** (the
`learning-content` flag, `defaultValue: false`): it is built and piloted on
the owner's PC against the local stack, and the admin's screens come in its
later phases. With the flag off the routes answer `404` and nothing is
stored.

**What this server already carries** (so a deploy needs nothing): the code,
the `qbank-learning-content` volume at `LEARNING_CONTENT_DIR`
(`data/learning-content/store`) for the files while they are kept on disk,
and the storage keys, optional and commented out. As of Phase 2 the stored
files are the shared picture library (each picture redrawn at 2000 px at most,
a few hundred KB) and each publish's own copies of the pictures it shows. Since
Phase 4 the drafting pipeline adds its own pictures to that library (Commons
photos fetched once at 1280 px, AI diagrams) and its worker runs in the api
process, idle unless a superadmin starts a drafting run (`LEARNING_CONTENT_QUEUE_*`
above). A picture is uploaded through the API, at most 5 MB, ten a minute a person,
and decoded and redrawn in the api process. Staff read a file through an
address that is the same all the hour and good for up to two hours: the API's own
`/api/learning-content/files/<token>` on disk, a presigned R2 address on the
bucket.

**To switch it on**, after the phases that build the admin's screens:

1. **Decide where the files go**: the volume (nothing to do) or R2 (below).
2. **Deploy the API, then the admin.**
3. **Switch the flag on** at Settings › Platform › Feature flags (see
   [Switch a feature on or off](#switch-a-feature-on-or-off)). The routes open
   for the vendor's staff with `learning-content:read` (the `admin` role and
   the superadmin); a hired note reviewer is given `learning-content:read`
   and `learning-content:review` by override.

Switching the flag off refuses the routes at once; the notes and their files
stay.

## Learning content's files on Cloudflare R2

With `LEARNING_STORAGE=r2` (or `FILE_STORAGE=r2`, its name since the PDF
extractor's round 5) every learning content file goes to a **private**
R2 bucket from the first one: library pictures under `assets/`, and each
publish's copies under `learning/<noteId>/v<version>/`, one prefix a publish,
so a later change to the library never reaches a published version. The
same bucket holds the PDF extractor's files (qbank-api decision 0096, Phase
3): each upload's `pdf-import/<importId>/source.pdf` and its question
pictures under `pdf-import/<importId>/crops/`, **kept for good** (no 30-day
removal as on the `qbank-pdf-import` volume, which still holds an import
made while the switch was off, and any made before round 5); and, from
round 5's Phase 7, question figures under `questions/figures/`. A picture is
shown through the same presigned address, so an `<img>` needs no CORS rule. The API
writes with its keys; the admin reads a file through a presigned address the
API signs, which is the same all the hour and good for up to two hours, so no file passes through this box.
Nothing in the bucket is public and no DNS changes (a public host comes with
delivery to learners). At our size R2 is inside its free allowance (10 GB
stored, a million writes and ten million reads a month; no charge for
downloads).

**The owner's steps, once.** Two buckets: one for this server, one for the
owner's PC, so a test on the PC never touches the server's files.

1. **R2 switched on** at dash.cloudflare.com, under Storage & databases › R2
   (Cloudflare may ask for a payment method even inside the free allowance).
2. **The buckets:** Create bucket, `qfoundry-learning` for this server and
   `qfoundry-learning-dev` for the PC, location Automatic, Standard storage.
   Leave Public access off and the r2.dev address off.
3. **A token for each:** R2 › Manage API tokens › Create API token, permission
   **Object Read & Write**, applied to **that one bucket only**. Copy the
   **Access Key ID** and **Secret Access Key**, shown once, and the **account
   ID** (the R2 overview page; also in the S3 address
   `https://<account id>.r2.cloudflarestorage.com`). Treat the secret like the
   OpenAI key: it goes in a `.env` file, never in a chat or a commit.
4. **A CORS rule on each bucket** (the bucket › Settings › CORS policy), so the
   admin can read a file it is given an address to. GET and HEAD only:

   ```json
   [
     {
       "AllowedOrigins": ["https://studio.qfoundry.in"],
       "AllowedMethods": ["GET", "HEAD"],
       "AllowedHeaders": ["*"],
       "MaxAgeSeconds": 3600
     }
   ]
   ```

   For `qfoundry-learning-dev`, the origins are the stack's
   `http://localhost:8080` and the admin's dev server
   `http://localhost:5173`. A plain `<img>` needs no rule; the editor's
   canvas and a `fetch` do.
5. **This server's `.env`:** uncomment and fill `LEARNING_STORAGE=r2`,
   `R2_ACCOUNT_ID`, `R2_ACCESS_KEY_ID`, `R2_SECRET_ACCESS_KEY`,
   `R2_BUCKET=qfoundry-learning`. Leave `R2_ENDPOINT` and
   `R2_BROWSER_ENDPOINT` unset.
6. **Deploy the API.** Its log says `Learning content's files go to the bucket
   qfoundry-learning`; a warning naming a key means one is missing, and the API
   keeps to the disk.
7. **On the owner's PC**, the dev bucket's four values in the stack's
   `.env.local` (`R2_BUCKET=qfoundry-learning-dev`).

Switching the store from the disk to the bucket does not move
what is already on the disk: switch before the first picture is uploaded.

**Rehearse it locally first** with the stand-in:
`./scripts/local.sh --profile s3 up -d` starts SeaweedFS's S3 gateway beside
the stack, and the stand-in values in `.env.local.example` point the API at
it (the API makes the stand-in's bucket itself; R2's is the owner's to make).

## Switch Telegram on

Telegram is a module of the API (`qbank-api/doc/decisions/0063-telegram-integration.md`):
one shared bot that an organization adds to its channel, and through which it
posts papers. It ships **off**. Nothing below is needed for a deploy to work.

1. **Create the production bot** in Telegram's BotFather (`/newbot`). Keep its
   token. This is a different bot from the one used on a developer machine or
   on the local stack: updates arrive by long polling, and two processes
   polling the same bot answer each other with `409 Conflict`.
2. **Add the token to the server's `.env`** and restart the API:

   ```bash
   cd /opt/qbank
   echo 'TELEGRAM_BOT_TOKEN=<the token>' >> .env
   docker compose -f compose.prod.yml -p qbank up -d api
   docker logs qbank-api 2>&1 | grep -i telegram | tail -3
   ```

   The log should say `Telegram updates: long polling started.` and
   `Telegram post queue started`. `LEARNER_APP_URL`, the address behind the
   button under a post, needs no line of its own: `compose.prod.yml` sets it to
   `https://<LEARNER_HOST>`.
3. **Grant the permission.** Nobody can use Telegram yet: `telegram:manage` is
   in no role's defaults. A superadmin grants it, in the admin's User
   Management, to the owner of each organization that should have it (the
   vendor's own included). The owner then sees Workspace settings, Telegram,
   connects a channel there, and posts from a paper's menu.

**To switch it off again**, remove the line (or empty it) and restart the API.
Connected channels and their history stay in the database; nothing is posted
and the admin says Telegram is not set up.

**If the token leaks**, revoke it in BotFather (`/revoke`), put the new one in
`.env` and restart the API. Whoever holds the token can post to every connected
channel, so treat it like `JWT_SECRET`.

Things that are true because of how it works:

- **One API container.** The bot's updates and the quiz queue both assume it,
  like the rate limits and the AI-tagging queue already do.
- **The same token signs learners in from inside Telegram.** With
  `TELEGRAM_BOT_TOKEN` set, the learner app opened as a Telegram Mini App signs
  a learner in from Telegram's launch data, with no code by SMS
  (`qbank-api/doc/decisions/0064-telegram-mini-app-sign-in.md`). There is no
  separate key or switch. A first sign-in needs the API's update loop, since
  the learner's number arrives as a message to the bot.
- **The API trusts `X-Forwarded-For` from private addresses**, so its rate
  limits count the visitor and not the frontend's nginx. That is safe because
  Traefik discards whatever a visitor puts in that header and writes its own.
  **If another public proxy is ever put in front of Traefik (a CDN), revisit
  it** (`app.set('trust proxy', ...)` in `qbank-api/src/main.ts`): the visitor
  would then be that proxy, and everyone would share one limit again.
- **No inbound route.** Telegram never calls this server; the API calls
  Telegram. Nothing changes in Traefik or nginx.
- **A quiz is paced on purpose**, one question every 3 seconds into a channel,
  which is Telegram's own limit. A restart in the middle is safe: the run
  resumes, and a question caught mid-send is counted as failed rather than
  posted twice.
- **The PDF posted to a channel is drawn by the API** (qbank-api decision
  0095), stamped with the poster's own trace code and sent straight to
  Telegram (`POST /api/telegram/posts/document`, a JSON request). Nothing is
  uploaded from the browser, so nginx's request cap on the admin host no longer
  limits a paper's size. A learner's copy sent to their own chat, and "This
  device" inside Telegram, are the API's file in the same way.

### Premium emoji

Templates can carry Telegram premium (custom) emoji
(`qbank-api/doc/decisions/0076-telegram-premium-emoji-by-forward.md`). A staff
member saves one by forwarding a styled post to the bot after `/template`, and
a post written from it goes to their own Telegram to be forwarded to the
channel. Two things on the server side:

- **Keep Telegram Premium on the account that owns the production bot** (the
  account that created it in BotFather). That subscription is what lets the
  bot send premium emoji at all, into the staff member's own chat. If it
  lapses, drafts arrive with ordinary emoji instead; the API notices from what
  Telegram sends back, the post's history says so, and the watchdog messages
  the owner ("the account that owns the product bot may have lost Telegram
  Premium"). Nothing else breaks. No Fragment username is bought: a bot needs
  one to send premium emoji into a channel itself, which is why the staff
  member forwards instead.
- **The preview's emoji files** are kept on the `qbank-telegram-emoji` volume,
  mounted at `/app/data/telegram-emoji` in the api container, so a deploy does
  not empty it. It holds at most 50 MB and the API removes the oldest files
  past that. Deleting the volume is harmless: each emoji is fetched from
  Telegram again the first time it is previewed. `TELEGRAM_EMOJI_CACHE_DIR`
  (optional, `.env.example`) moves the folder; change it only with the mount.
- **Learners' Telegram pictures** are kept on the `qbank-telegram-avatars` volume,
  mounted at `/app/data/telegram-avatars` in the api container (qbank-api decision
  0087): the API fetches each picture from Telegram once and serves it from
  `GET /api/papers/avatars/:token`, because some learners' networks do not reach
  Telegram. 200 MB at most, oldest out first. The volume may be dropped at any time;
  the API fetches a picture again the first time it is asked for.
  `TELEGRAM_AVATAR_CACHE_DIR` moves the folder; change it only with the mount.

For the bot to put a forwarded post's View in App and View in Web buttons
back, an organization gives the bot **Edit messages of others** in its
channel; the admin's channel row asks for it. Nothing to set here.

### Open the app inside Telegram

A third switch, `TELEGRAM_MINI_APP_ENABLED`, for sending learners into the
learner app **inside** Telegram, as a Mini App, instead of into Telegram's
browser (`qbank-api/doc/decisions/0064-telegram-mini-app-sign-in.md`, D10).
It ships off, and with it off the bot's posts are exactly what they were.

What it changes when on:

- the bot's **menu button** (beside the message box in its chat) opens
  `https://<LEARNER_HOST>` in place; the API sets it each time it starts;
- the button under the bot's welcome, and under a paper it is asked for,
  opens the app in place;
- the button under a **channel post** leads to
  `https://t.me/<bot>?startapp=...`, which opens that paper inside
  Telegram, signed in, counted on the same share link. The web address stays
  in the post's text.

1. **Set the bot's Main Mini App in BotFather.** Open BotFather's own mini
   app (or `/mybots`), choose the bot, then Bot Settings, Configure Mini
   App, Enable Mini App, and give it `https://<LEARNER_HOST>` (no path).
   **This must come first:** a `startapp` link to a bot with no Main Mini
   App opens the bot's chat and nothing else, so posts made with the switch
   on would lead nowhere.
2. **Add the line to the server's `.env`** and restart the API:

   ```bash
   cd /opt/qbank
   echo 'TELEGRAM_MINI_APP_ENABLED=true' >> .env
   docker compose -f compose.prod.yml -p qbank up -d api
   docker logs qbank-api 2>&1 | grep -i 'bot profile' | tail -1
   ```

   The log should say `Telegram bot profile set (menu button: opens the
   Mini App).`
3. **Check it on a phone.** Open the bot: the menu button says Open and
   opens the app, signed in. Post a paper link to a test channel from the
   admin and tap its button: the paper opens inside Telegram.

**To switch it off again**, remove the line and restart the API. New posts
carry the web button again. Posts already in a channel keep the button they
were sent with, and the menu button stays until it is changed in BotFather
(Bot Settings, Menu Button), since the API only ever sets it, never clears
it.

On the local stack the same key is in `compose.local.yml` (default
`false`). It needs a real https `LEARNER_APP_URL` there, such as a tunnel to
`http://localhost:8081`, because Telegram refuses a `localhost` address.
With no such address the API leaves the dev bot's menu button alone, so one
pointed at a tunnel by hand survives a restart.

The bot's command list (`/start`, `/help`) is set at every start whether
the switch is on or not, and the bot now answers a learner's `/start` with
a welcome and a button to the learner site. Connecting a channel is
unchanged.

### The splash Telegram shows while the app opens

Telegram draws a splash of its own before the learner app is ready. The
QFoundry mark goes there and **only there**: the app stays brand free, its own
loading screen included (owner, 2026-12-26). It is set by hand in BotFather,
once per bot, after the bot's Main Mini App is set (step 1 above). No `.env`
key, no restart and no deploy.

The files are in the workspace root's `brand/social/`, 512 x 512 and
transparent:

- `telegram-splash-icon.svg`, one colour, one path, 423 bytes. **Try this
  first**, sent as a file.
- `telegram-splash-icon.png`, the indigo ring and orange drop. BotFather may
  refuse a PNG, and if it keeps the PNG's own colours the ring is hard to see
  at night.

Telegram does not publish the file rules. Other developers report an SVG of
512 x 512 with a single path, filled with the theme's colour, and a limit of
somewhere between 1 KB and 5 KB. BotFather's own reply is the authority.

1. In @BotFather send `/mybots` and choose the bot: the dev bot first, then
   the production one.
2. Bot Settings, Configure Mini App, **Configure Splash Screen**, and send the
   icon.
3. When it asks for colours, give the app's own ground, so the splash runs
   straight into the app:

   | | Light | Dark |
   |---|---|---|
   | Background | `#eff1f5` | `#121e28` |
   | Header | `#eff1f5` | `#121e28` |

   They are `--background` in `qbank-learner/src/index.css`. If that colour
   ever changes, change it here and in BotFather too.
4. Tap **Open Splash Screen Preview**, then open the app from the bot on a
   phone in light and in dark.

The board is "Telegram's splash" on the learner design canvas
(`qbank-learner/docs/design/telegram-learner-app/project/TelegramSplash.dc.html`).

### Sign in with Telegram

A separate switch from the bot, for the learner app's **Continue with
Telegram** button (`qbank-api/doc/04-auth.md`). It lets a learner sign in
without an SMS code: Telegram vouches for their number if they agree to share
it. It is off until both values below are set, and it changes nothing about
one-time codes, which stay with Message Central.

1. In the BotFather mini app (its own screen, not the chat commands), open the
   production bot, then **Login Widget**. That screen starts in the legacy
   mode, which asks for a domain only and shows no credentials: tap **Switch
   to OpenID Connect Login** first. Then add
   `https://<LEARNER_HOST>/login/telegram` to the allowed addresses (and the
   bare `https://<LEARNER_HOST>` origin). Note the **Client ID** (the bot's
   numeric id) and the **Client Secret** shown there. The secret is not the
   bot token. Ignore the old "Widget configuration" web page and its
   `telegram-widget.js` embed code: that is the legacy widget, which has no
   credentials and never shares a phone number, and the app does not use it.
2. Add them to the server's `.env` and restart the API:

   ```bash
   cd /opt/qbank
   printf 'TELEGRAM_LOGIN_CLIENT_ID=<the id>\nTELEGRAM_LOGIN_CLIENT_SECRET=<the secret>\n' >> .env
   docker compose -f compose.prod.yml -p qbank up -d api
   curl -s https://<LEARNER_HOST>/api/auth/telegram/config
   # → {"enabled":true,"clientId":"...","authorizeUrl":"https://oauth.telegram.org/auth",...}
   ```

3. Open the learner app signed out. The sign-in screen now has the button.

`CLIENT_URL` must already name the learner origin (it does in the template).
To switch it off, remove the two lines and restart the API; the button goes and
nobody is signed out. Switched on in production on 2026-11-11, and the owner
reported it working against Telegram's own login server. Before that it had
only met a stand-in, so on a new environment do the first sign-in yourself
before telling anyone about it.

## Bootstrap a fresh database

The app has never been in production, so there is no migration path — a fresh
database is seeded from scratch. **One command does all of it**, and it is the
same script and the same profile the local stack uses:

```bash
cd /opt/qbank
docker compose -f compose.prod.yml -p qbank stop api     # leaves the seed its memory
docker compose -f compose.prod.yml -p qbank --profile seed run --rm seed
docker compose -f compose.prod.yml -p qbank start api
```

`./scripts/deploy-latest.sh --seed` does the same three around a refresh, and
checks and fetches the files before it stops the api. Why
the api is stopped: [What a seed needs](#what-a-seed-needs).

The seed files must be on the server or in its bucket first: [The seed files](#the-seed-files).

Four steps, each a script inside the api image, in this order, because each
depends on the one before. The first touches no database; the rest write straight
to MongoDB:

| # | Step | How |
|---|---|---|
| 0 | **The seed files**, each checked against the image's list, missing ones fetched from the bucket. A wrong one stops the run here, with nothing written | `dist/scripts/seed-pull.js` |
| 1 | The **System organization** at fixed `_id` `6a71ad994b228f7bf76fb570`, then the **superadmin** at fixed `_id` `6a71ad994b228f7bf76fb569` | `dist/scripts/seed-superadmin.js` |
| 2 | **Taxonomy**, when the bundled one differs from the active version | `dist/scripts/apply-taxonomy.js` |
| 3 | **163 exam papers and 14,858 questions**, then the exported question-intelligence results and learning content's bundle when the list names them (neither since 2026-12-27) | `dist/scripts/seed-content.js`, check first, then write |

**Nobody signs in and no API route is called** (API decision 0103, D2, since
2026-12-26). The seed uses the api's own `.env`, so the database it writes to is
the one the api reads; the bots, the OpenAI key and the alert addresses that file
also names are dropped by the script before anything starts, and no queue, no
Telegram and no watchdog runs in it. A superadmin whose password was changed
since makes no difference to a repeat run.

**The organization comes first and that ordering is load-bearing.** Since the
multi-tenant work, every staff role requires an organization, so a superadmin
created before one exists fails schema validation. The script writes both, and
the ids are fixed so re-seeding, export and import never change or unlink them.
If a superadmin already exists under a *different* `_id`, it warns and exits
rather than creating a second account — check the output, not just the exit code.

Everything is **safe to re-run**, and re-running is how you pick up a correction
to the seed data rather than a first-run-only step. On a second run every line
reports a skip or a zero.

**What is not idempotent, and how it is handled:**

- **Content, on a database that predates `_id` matching.** The check runs first
  and the script refuses the write when it finds questions on these papers that
  the files do not list, because importing would insert a second copy of every question. `SEED_FORCE=1`
  overrides, and on a production database a non-zero count is a reason to stop
  and look rather than to force.

**A seed without classification** (the AI classifier rework, Phase 10, D34):
`SEED_WITHOUT_CLASSIFICATION=1` on the seed run imports every question with no
classification, so a first classifier run classifies the whole bank. It is for a **fresh** database: a question already there keeps what it
has. Passed inline like the one above, never in `.env`:

```bash
docker compose -f compose.local.yml --profile seed run --rm -e SEED_WITHOUT_CLASSIFICATION=1 seed
```

To clear an existing database's classification instead, use AI > Runs > Clear
classification in the admin (the superadmin may clear every question).

The content run is also validated up front: a bad or duplicated `_id` in the seed
files, or a paper code belonging to a different paper than the file's `_id` does,
stops the run with the list of problems and **nothing is written**.

#### The seed files

Two files, 46.8 MB, in neither git nor the api image (API decision 0103):
`exam-papers.bulk.v3.json` and `questions.bulk.v3.json`. (19 files, 273 MB,
until 2026-12-27.) The folder must hold the listed files and no other seed file.
Three things know about them:

| Where | What |
|---|---|
| `data/seed-bundle.json` in the api image | The list: each file's name, size and SHA-256. A build seeds only the files it names |
| The folder `SEED_DATA_DIR` | The files on this machine, mounted on the `seed` service alone. Unset, it is `seed-data/` beside `compose.prod.yml` on a server, and `qbank-seed-data/` beside the repos for the local stack |
| `seed/` in the private R2 bucket | The copy a missing file is fetched from. Nothing there is ever overwritten |

**On a server, once:**

```bash
cd /opt/qbank
mkdir -p seed-data
id -u                                  # 1000: nothing more to do
sudo chown 1000:1000 seed-data         # otherwise: the seed container writes as user 1000
```

Then one of the two:

- **With R2.** The four `R2_*` keys in `.env` ([Learning content's files on
  Cloudflare R2](#learning-contents-files-on-cloudflare-r2) says how to get
  them). The seed fetches what is missing, whatever `FILE_STORAGE` says. The
  server reads **its own** bucket, so the files must have been pushed to that one.
- **Without R2.** Copy the folder from a machine that has it, before the
  `chown`: `scp qbank-seed-data/*.json <account>@<vps>:/opt/qbank/seed-data/`

Check or fetch without seeding, the api still running:

```bash
docker compose -f compose.prod.yml -p qbank --profile seed run --rm seed node dist/scripts/seed-pull.js
```

**Pushing them** is done on a developer's machine, in `qbank-api` after a build,
once for each bucket a machine seeds from. The keys come from its `.env.local`,
and a value given in the shell wins:

```bash
pnpm run seed:push -- --check                              # names the bucket and what it would upload
pnpm run seed:push
R2_BUCKET=qfoundry-learning pnpm run seed:push -- --check  # the server's bucket, if the key may write to it
```

Push before deploying a build whose list changed. An older build keeps seeding
from its own versions, which stay in the bucket.

Normal deploys never read these files. The folder and the bucket are the only
places a new version is kept, so push after every export.

#### What a seed needs

Measured on 2026-12-26 on the local stack, with today's bundle:

| Memory limit on the seed container | Peak of the Node process | Result |
|---|---|---|
| none | 1,419 to 1,499 MiB | passes, 76 to 103 s |
| 1,400 MB (what both compose files set) | 848 to 885 MiB | passes |
| 1,200 MB | 774 MiB | passes |
| 1,000 MB with a 512 MB heap | | dies, `heap out of memory`, in the check, before any write; a second run with the usual limit finishes the job |

The run prints its own peak on its last line. Three things follow:

- **On a 2 GB box, stop the api for the seed**, as the commands above do. The
  apps answer an error for those two minutes. On a box with 2 GB free there is
  no need.
- **A seed beside a running api** is safe for the data, but a published paper
  that api already holds in memory can stay as it was for up to five minutes.
  Restarting the api settles it at once.
- **With the files on this machine's disk** (`FILE_STORAGE` unset or `local`),
  the seed mounts the api's learning content volume, so a note's missing
  pictures and PDFs go back where the api reads them. With R2 it uses the bucket.

One step on its own, for example the content, checked and not written:

```bash
docker compose -f compose.prod.yml -p qbank --profile seed run --rm \
  seed node dist/scripts/seed-content.js --check        # --papers 010/2023,029/2021 narrows it
```

**This command clears nothing.** Production runs on MongoDB Atlas, so there is no
container to wipe and `down -v` does not touch it. Starting a fresh MVP round
means emptying the database in Atlas yourself first; nothing in this repo deletes
data.

The individual steps are still available if you need one on its own — for
example, repairing a superadmin whose organization link is wrong:

```bash
docker compose -f compose.prod.yml -p qbank run --rm \
  api node dist/scripts/seed-superadmin.js
```

### Changing the taxonomy

The taxonomy (subjects, topics, subtopics, levels and the classifier's rules)
comes from the API's code alone, `src/taxonomy/data/taxonomy-seed.json` in
`qbank-api` (API decision 0103). The admin shows it and nothing edits it there.
**A deploy does not apply it**: until the command below runs, the database keeps
the version it has.

To update it:

1. In a local `qbank-api`, edit the file and give `meta.version` a new name.
   Build, then re-hash the seed manifest (`pnpm run seed:rehash-manifest --
   --write --reason "..."`), or the next content seed refuses. Try it on the local stack, then commit both
   files.
2. Deploy the api.
3. Apply it, in the running api container:

   ```bash
   docker compose -f compose.prod.yml -p qbank exec -T api node dist/scripts/apply-taxonomy.js
   ```

   It prints `Taxonomy v2 (...) applied in place of v1 (...)` and, when nodes
   were removed, their ids and how many questions are still filed under them. A
   file whose content is already active writes nothing, and a broken one is
   refused before any write. The seed step runs the same script first.

The running api reads the new version at once; an admin tab already open takes it
on its next reload. A question keeps its filing, and the version it was filed
against, until it is classified again.

To go back, restore the older file in code (`git revert`, or `git checkout
<commit> -- src/taxonomy/data/taxonomy-seed.json` with the manifest re-hashed)
and repeat steps 2 and 3. That adds a new version holding the old content; no
version is ever edited or deleted. Rolling back only the api image does the same
once the command is run in it, as long as that image has the script (builds from
the admin cleanup's Phase 6 on).

---

## Back up the database

```bash
cd /opt/qbank
./scripts/backup-db.sh
```

One compressed archive of the whole database, in two places, the last 7 kept in
each:

| Where | What |
|---|---|
| `BACKUP_DIR`, by default `backups/` beside `compose.prod.yml` | The archive, `server-<database>-<date>-<time>Z.archive.gz` (UTC). The folder is made for this account alone (700, files 600) |
| `backup/db/` in the private R2 bucket | The same file, when the four `R2_*` keys are set ([Learning content's files on Cloudflare R2](#learning-contents-files-on-cloudflare-r2)), whatever `FILE_STORAGE` says. Without them the script says this machine holds the only copy |

**The archive holds personal data:** names, mobile numbers, password hashes,
leads. Keep the bucket private, with no public access and no r2.dev address, and
never send an archive by chat or mail. On Windows the folder has its parent's
permissions, not 700.

- **It only reads the database**, and the app keeps running. The local stack's
  database (416,130 documents) took 48 seconds on the owner's PC and made 104 MB,
  so seven are about 730 MB of disk; restoring it took a little over two minutes.
- **If anything fails, no older backup is removed**, in either place. The archive
  is read back before it gets its name, the bucket checks it against its SHA-256,
  and the older ones go only after the new one is seen there at its full size.
  When only the bucket failed, the new archive stays in the folder and the script
  exits 1. The folder grows until the bucket works again.
- **Only this database's own archives count towards the 7**, and only names the
  script makes are ever removed. The rest of `backup/` is learning content's
  bundle, which a seed needs.
- **It is not one moment in time.** Something written while the dump runs can be in
  one collection and not in another. MongoDB's answer is `--oplog`, which Atlas's
  shared plans do not offer. For an exact copy, stop the api for that minute:
  `docker compose -f compose.prod.yml -p qbank stop api`, then `start api`.
- **It holds the database alone.** Pictures, PDFs and answer keys in R2 or on the
  Docker volumes are not in it, nor is `.env`.
- `mongodump` comes from a one-off `mongo:8` container (the `backup` profile), as
  neither the server nor the api image has it. The first run pulls that image,
  1.3 GB on disk. The tag follows the database's major version; the script says
  so when they differ, and `compose.prod.yml` and `compose.local.yml` change
  together.
- `--no-upload` keeps it on this machine.

**Every night, if you want it.** Nothing here is scheduled. To add it, `crontab -e`
as the account that deploys (the time is the server's own, normally UTC, so this
is 2:45 am in India):

```cron
15 21 * * * cd /opt/qbank && ./scripts/backup-db.sh >> backups/backup.log 2>&1
```

Nobody is told when a night fails: look at the log, or at `--list` below, now and
then.

**The local stack's database:** the same with `--local`, into `qbank-db-backups/`
beside the repos. The bucket is the one in `.env.local`, so add `--no-upload` to
keep it off R2.

### Restore a backup

```bash
./scripts/restore-db.sh --list                            # the folder's and the bucket's
./scripts/restore-db.sh <archive> --into <database>       # an empty one, on the same server
```

It fetches the archive from the bucket when the folder has none, checks it, shows
the server, the database and what that holds, and waits until you type the
database's name. **A database that holds any document is refused.** Without
`--into` the target is the one the app uses, in `MONGODB_URI`.

**It never deletes or overwrites anything.** `--force` goes ahead on a database that
is not empty, adds the documents it lacks and leaves every one already there as
it is: right for bringing back what was deleted by mistake, wrong for undoing
changes, since the result is a mix.

To go back to a backup exactly:

```bash
docker compose -f compose.prod.yml -p qbank stop api
./scripts/backup-db.sh                                       # what is there now, first
./scripts/restore-db.sh <archive> --into qbank_restored      # any new name
nano .env                                                    # MONGODB_URI: the new name after the host
docker compose -f compose.prod.yml -p qbank up -d api        # reads the new .env
```

The old database stays until you drop it in Atlas. Two things to know first:

- **Atlas must have room for both** (the free plan holds 512 MB in all). If it does
  not, empty the old one in Atlas yourself after the backup above, and restore
  into it without `--into`.
- **The app takes up where the backup left off.** A Telegram post or a run that was
  waiting in a queue at that moment is waiting again, and is sent or started when
  the api comes back. After restoring an old backup, start the api with the
  five queues off in `.env` until you have looked: `TELEGRAM_QUEUE_ENABLED`,
  `AI_TAGGING_QUEUE_ENABLED`, `QUESTION_INTELLIGENCE_QUEUE_ENABLED`,
  `LEARNING_CONTENT_QUEUE_ENABLED` and `PDF_IMPORT_QUEUE_ENABLED`, each `false`.

## Monitoring and alerts

**Nothing in this repo monitors anything, on purpose.** `deploy.sh` pulls this
repo on every app deploy, so anything kept here is on the deploy path, and
monitoring must never be on it. The stack lives in the sibling repo
**`qbank-monitoring`** (its own `README.md`, `QUICKSTART.md` and
`INSTRUCTION.md`); the plan is
`qbank-api/doc/roadmaps/monitoring-and-error-telemetry.md`, decision 0075.

**The one rule: the app side never waits for the monitoring side.** No script
here calls it, no service here `depends_on` it, and no key in `.env.example` is
required for it. If the monitoring VPS is deleted, a deploy from this repo
behaves exactly as it does today. Keep it that way: do not add a monitoring
service to `compose.prod.yml`, and do not change a container's `logging:`
driver to one that ships logs, which can hang a container when its target is
away.

| Layer | Where it lives | State (2026-11-16) |
|---|---|---|
| Uptime checks from outside (the four hosts, `/api/readyz` through each app) and Atlas alerts | a free hosted service; the list is in `qbank-monitoring/README.md` | the checks are set up (UptimeRobot, email alerts); the Atlas alerts are not |
| The API's own watchdog, messaging the owner's Telegram | inside the api image; switched by optional `OPS_*` keys in this repo's `.env` | built (roadmap Phase 2), **not yet switched on on the server**: see below |
| Errors the three apps catch, reported to the api and told by the watchdog | each app image and the api image; switched by the `error-reporting-api` feature flag (ships on) | built (Phase 3). They reach your Telegram once the watchdog is switched on; without it they are only counted |
| The same errors in a collector with a dashboard (Sentry, or our own) | each app image; two more feature flags (ship off) and an address in each build | built (Phase 5), **not switched on**: see "Switch an error collector on" |
| Server stats on this box | `qbank-monitoring`, profile `agent`, cloned to `/opt/qbank-monitoring`. Listens on `127.0.0.1` only, read through an SSH tunnel, 64 MiB limit | built (Phase 4), **not yet installed here**: `qbank-monitoring/QUICKSTART.md`, section A |
| The log shipper on this box | `qbank-monitoring`, profile `logs` beside `agent`. Reads the containers' logs back out of Docker, masks them and sends them to the monitoring VPS; drops lines when that is away. 96 MiB limit, about 70 in use. **No container's log driver changes**, and `docker logs` reads as before | built (Phase 7) and rehearsed locally, **not yet installed here**: `qbank-monitoring/QUICKSTART.md`, section A |
| Dashboards on the owner's PC | `qbank-monitoring`, profile `local` | built (Phase 4) |
| Dashboards and the error collector on their own VPS | `qbank-monitoring`, profile `hub` | built (Phase 6) and rehearsed locally, **not yet started on the VPS**: `qbank-monitoring/QUICKSTART.md`, section C |
| The log store on that VPS | the same profile: 14 days, searchable, behind a password | built (Phase 7) and rehearsed locally, **not yet started on the VPS** |

What this repo will carry, and nothing more: the API's `OPS_*` keys, listed
**commented out** in `.env.example` (an uncommented key there is required on
every server and blocks a deploy without it), and their passthroughs in
`compose.local.yml`.

### Switch the watchdog on

The api counts its own 500s, rate-limit refusals, Telegram refusals and refused
file hand-offs, and looks at its memory, the box's memory and disk and the
database once a minute. With the two keys below it tells you on Telegram: a
note on every start, a problem when it begins and when it clears, an error with
its route and a count, and a digest once a day (09:00 in India). Without them
it still counts and says nothing. Detail: `qbank-api/doc/11-monitoring-and-alerts.md`.

It needs an api image that has it (built 2026-11-16 or later) and the **ops
bot**, a second bot that only sends. Never the product bot's token: an alert
has to arrive on the day the product bot is in trouble. Creating the bot and
finding your chat id: `qbank-monitoring/README.md`, "The ops bot". Every monitoring step in order, and every setting with where its value comes from: `qbank-monitoring/SETUP.md` and `qbank-monitoring/ENVIRONMENT.md`.

```bash
cd /opt/qbank
cat >> .env <<'EOF'
OPS_TELEGRAM_BOT_TOKEN=<the ops bot's token>
OPS_ALERT_CHAT_ID=<your chat id>
OPS_ENV_LABEL=prod
EOF
docker compose -f compose.prod.yml -p qbank up -d api
docker logs qbank-api 2>&1 | grep -i "ops watchdog" | tail -1
# → Ops watchdog started (every 60000ms, alerts on).
```

A Telegram message `[prod] QFoundry API` / `Started, build ...` arrives within
seconds of the container starting. If the log line says `alerts off: the ops
bot is not set`, one of the two keys is missing or misspelt.

Off again: remove the three lines from `.env`, then the same `up -d api`.

#### Demo requests: where the message goes

A demo request sent from `qfoundry.in` also makes the ops bot send one message
(`qbank-api` decision 0104): the page, the plan and a link to the admin's
requests page, never the person's name or number. **Nothing extra is needed**:
with the two keys above set, it arrives in the same chat as the alerts, at most
six an hour, and the next one says how many more came in.

To give those messages a chat of their own:

1. In Telegram, make a group and add the ops bot to it.
2. Send `/start@<the ops bot's username>` in the group.
3. Read the group's id, the way your own was found
   (`qbank-monitoring/README.md`, "The ops bot"): open
   `https://api.telegram.org/bot<token>/getUpdates` and take `message.chat.id`.
   A group's id is a negative number; keep the minus sign.
4. On the app VPS, add it and restart the api:

   ```bash
   cd /opt/qbank
   echo 'OPS_ENQUIRY_CHAT_ID=<the group id>' >> .env
   docker compose -f compose.prod.yml -p qbank up -d api
   ```
5. In the admin, Settings > Platform > Feature flags, switch on
   **enquiry-alerts-own-chat**. Off again, the messages go back to the alerts
   chat; the key can stay.

The flag with no key set changes nothing: the messages keep going to the alerts
chat.

These keys are listed **commented out** in `.env.example` on purpose. An
uncommented key there is required on every server and `deploy.sh` refuses to
run without it, and monitoring must never be able to block a deploy.

To read what it has counted without waiting for a message: `GET
/api/health/load` as a superadmin, field `ops`. Do not point an uptime checker
at that route: each read resets the load test's event-loop window.

### Switch an error collector on

The three apps already report the errors they catch to the api, which tells you
on Telegram (the `error-reporting-api` flag, on by default). A **collector**
adds a dashboard: errors grouped, counted and kept, with their stack. There are
two, each with its own flag, and they can both be on:

| Flag (Manage > Feature flags) | Collector | Needs |
|---|---|---|
| App errors to Sentry | Sentry's free plan (5,000 errors a month, 30 days) | a Sentry project, and its address in each app's build |
| App errors to our own collector | Bugsink on the monitoring server | that server (`qbank-monitoring`, section C of its quickstart), and its address in each app's build |

The address is baked into an app when it is built; the flag only picks it. So
there are two steps, once:

1. **Give the builds the address.** In each of `qbank-admin`, `qbank-learner`
   and `qbank-writer` on GitHub: Settings, Secrets and variables, Actions, the
   **Variables** tab, add `ERROR_REPORTING_DSN_CLOUD` (Sentry's DSN, from the
   project's Client Keys page) or `ERROR_REPORTING_DSN_SELF`. A variable, not a
   secret: it ends up in the public bundle, and it only lets a browser send a
   report. Then redeploy each app once (push, or re-run its last workflow).
2. **Switch the flag on** in the admin app. Every open tab follows within a
   minute. Switch it off the same way; nothing is rebuilt.

In Sentry, also switch on **Prevent Storing of IP Addresses** (the project's
Security & Privacy settings). The apps send nothing personal, but every
request arrives from an address.

**None of this can block a deploy.** A variable that is unset means that
collector is simply not used. A collector that is unreachable costs a failed
request on a learner's phone and nothing else. Before removing the monitoring
server, switch its flag off.

**Readable stack traces (optional, a third step).** A collector shows an
error's stack as positions in the minified bundle unless it has that build's
source maps. To give them: in each of the three app repos on GitHub, the
**Secrets** tab this time, add `SOURCEMAPS_UPLOAD_SELF` (the line
`bash scripts/monitoring.sh sourcemaps` prints for that app on the
monitoring server) or `SOURCEMAPS_UPLOAD_CLOUD`
(`https://<token>@sentry.io/<organization>/<project>`, with an organization
token from Sentry's settings). From the next deploy the image build writes
the maps, uploads them and deletes them: **no map is ever in an image**. A
secret that is unset changes nothing, and an upload that fails only prints a
warning in the build log. With the Sentry secret set, the app's source is
uploaded to Sentry. Detail: each app's `docs/arch/13-error-reporting.md`,
"Readable stack traces".

**The api's own errors (optional, a fourth step).** The api can put its own
500s and a crash into the same collector, beside the apps' errors, with the
stack the Telegram message does not carry. It needs an address in `.env` and
the collector's flag on, the same flag as the apps, so switching the flag off
silences the api too with no restart:

```bash
cd /opt/qbank
echo 'OPS_ERROR_DSN_SELF=<the qbank-api line from monitoring.sh projects>' >> .env
# and, or: OPS_ERROR_DSN_CLOUD=<the DSN of a Sentry project for the api>
docker compose -f compose.prod.yml -p qbank up -d api
```

`GET /api/health/load` as a superadmin, field `ops.collectors`, says for each
whether an address is set, whether its flag is on, and how many events were
sent, failed and dropped. An event holds the error, its stack and the route's
pattern, never the request or who made it. A collector that is away costs
the api a failed send in the background, twenty a minute at most, and no
request waits for it. Like the other ops keys these two are commented out in
`.env.example`. Detail: `qbank-api/doc/11-monitoring-and-alerts.md`.

On the local stack no collector address is given, so a local build reports to
none. To rehearse one, pass `ERROR_REPORTING_DSN_SELF` or `_CLOUD` when
building (`compose.local.yml` passes them through); a page on `localhost`
only ever reports to a collector that is on this machine too.

### Until then

The signals on this box are `docker compose -f compose.prod.yml -p qbank ps`
([Container health](#container-health)), the red GitHub Actions run when a
deploy's smoke test fails, and the hosted uptime checks.

---

## Troubleshooting

**`Error error from registry: unauthorized` while pulling the image.** The
VPS hasn't logged in to GHCR yet — see the `docker login` step under *Set up
the application*. Confirm it's this and not a tag that never got pushed:
`docker pull <image>:<tag>` on the server as `VPS_USER` reproduces the same
error; a 401 `unauthorized` (rather than 404 `not found`) points at auth.
After `docker login ghcr.io`, retry the pull, then re-run the deploy.

**`docker login` succeeds but pulling still fails with `denied`.** Different
error from the one above — `unauthorized` (401) means bad/missing
credentials; `denied` (403) means the credentials are valid but lack
permission. `docker login` only checks that the PAT is real, not that it has
the right scope, so this combination is the classic sign of a PAT missing
the `read:packages` scope. Check what scopes a token actually has without
regenerating it: `curl -sSI -H "Authorization: token <PAT>" https://api.github.com/user | grep -i x-oauth-scopes`.
Fix: generate a **classic** PAT (not fine-grained) at
github.com/settings/tokens with `read:packages` checked, and log in again.

**Deploy failed at "Checking environment".** The output lists the missing keys.
Add them to `/opt/qbank/.env`. Nothing was changed — the running stack is
untouched.

**Deploy failed at "Waiting for the app to respond".** The new image is running
but not serving. The last 40 log lines are printed above the failure. Roll back
with the command the script prints, then investigate. On a brand-new server
check the order: the api has to be deployed before any app tier, because the
frontends are proved through their `/api` proxy. (`deploy.sh api` itself copes
with an empty server: it probes the api container directly when there is no
`web` yet, and says so.)

**Deploy failed at "Another deploy has held the lock for over 5 minutes."**
Another `deploy.sh` is still running, or one was killed in a way that left its
shell alive. Check with `ps aux | grep deploy.sh`. There is no stale lock to
clean up by hand — the kernel releases a `flock` when the holding process dies,
including on `kill -9` — so if nothing is running, simply retry.

**A container sits at `(unhealthy)`.** Read the last probe's actual output:

```bash
docker inspect --format '{{json .State.Health}}' qbank-api | jq
```

For `api` this almost always means `/api/readyz` is returning 503 because
MongoDB is unreachable — the process is fine, the database is not. Note that
nothing restarts an unhealthy container automatically; it is a signal, not a
remediation.

**The API container restarts in a loop.** Almost always a missing or malformed
env var — the app deliberately refuses to boot without `MONGODB_URI` and
`JWT_SECRET`. Check `docker compose -f compose.prod.yml -p qbank logs api`.

**502 on `/api` while the api container is healthy.** Applies to `web`,
`learner` and `writer` alike (and to the homepage's two public addresses,
`/api/public/plan-prices` and `/api/public/enquiries`; it answers 404 to every
other one by design). Their nginx resolves the api by name through Docker's embedded
DNS (`resolver 127.0.0.11` in `qbank-admin/nginx.conf`,
`qbank-learner/nginx.conf`, `qbank-writer/nginx.conf` and `qbank-homepage/nginx.conf`) and re-resolves it every 10s, so a recreated
api container with a new IP is picked up on its own. A 502 in the ~10s right
after a deploy is that DNS cache expiring and is expected — the deploy probe
retries through it. A *persistent* 502 means the running web image predates that
change; redeploy that service to pick it up.

**Probing by hand from inside a web container.** Use `127.0.0.1`, not
`localhost`: Docker's `/etc/hosts` maps `localhost` to both `127.0.0.1` and
`::1`, BusyBox wget tries `::1` first, and nginx's `listen 80` binds IPv4 only,
so the `localhost` form is refused every time regardless of app state.

```bash
docker compose -f compose.prod.yml -p qbank exec -T web \
  wget -q -O- http://127.0.0.1/api/readyz

docker compose -f compose.prod.yml -p qbank exec -T learner \
  wget -q -O- http://127.0.0.1/api/readyz
```

**A question paper download fails.** Since qbank-api decision 0095 the api
draws every paper PDF itself, with Typst in a child process inside its
container, from faces baked into its image; no app fetches a font for a paper
any more. Start with the api's log, which names the paper:

```bash
docker compose -f compose.prod.yml -p qbank logs --since 30m api \
  | grep -E 'Paper [0-9a-f]{24}:|not drawn ahead|not kept|papers folder|drawing process'
```

What the lines mean:

- **`Paper <id>: <reason>`**: one drawing of that paper failed. The api tries
  once more by itself. If the drawing process had died, it draws the same
  paper again in a new one; otherwise the cause is nearly always one formula
  Typst will not take, so it draws the paper with every formula printed as its
  source. A line here with a download that still worked is that second try
  succeeding: fix the formula in the paper (a correction is a new file) and the
  next download draws it right.
- **`The drawing process stopped`**: the child process died (a crash, or killed
  after a minute stuck on one job). The next job starts a new process by
  itself, and the papers it was drawing are tried once in it; nothing to
  restart by hand. If it repeats,
  look at the box's memory (`free -m`) against the figures from
  [Measure the server for paper PDFs](#measure-the-server-for-paper-pdfs).
- **`Many papers are being prepared right now`** (the reader's message, a 503):
  too many different new papers were asked for at once. It clears by itself;
  drawing on publish keeps it rare.
- **`A paper was not kept`** or **`The papers folder cannot be used`**: the
  `qbank-paper-files` volume is full or cannot be written. Downloads still
  work, every one drawn afresh, so it costs CPU and time, never a failed
  download. Check it:

  ```bash
  docker compose -f compose.prod.yml -p qbank exec -T api \
    sh -c 'df -h /app/data/paper-files; du -sh /app/data/paper-files'
  ```

  The api keeps the folder under `PAPER_FILES_MAX_MB` (500) itself, so a full
  folder means the disk is full. The folder is only a cache: emptying it, or
  removing the volume, costs redraws and nothing else.

A download that fails for every paper right after a deploy is usually an app
image older than the api: the api no longer has the old claim, record and
upload routes, so deploy the admin and the learner too.

**Questions show in the wrong face on screen.** The admin and learner SPAs
fetch the faces they draw questions in from `/fonts/` and neither has a CDN
fallback, so a 404 leaves the screen in a fallback face (paper PDFs are not
affected; the api draws those). The **learner** serves **four** files, Century
Schoolbook Std and Mandaram, regular and bold; the **admin** six, the same four
plus `AnjaliOldLipi-Regular.ttf` and `Manjari-Regular.ttf` for the paper
editor's canvas, and under `/fonts/note-pdf/` the faces learning notes' PDFs
are drawn with in the browser (decision 0093). Two files carry spaces in the
name, requested `encodeURI`'d as `%20`. Check both tiers directly:

```bash
for svc in web learner; do
  docker compose -f compose.prod.yml -p qbank exec -T $svc \
    wget -S -q -O /dev/null "http://127.0.0.1/fonts/Century%20Schoolbook%20Std%20Regular.otf"
done
```

Expect `200 OK` and `Content-Type: font/otf`. A 404 means the `location ^~
/fonts/` block in that app's `nginx.conf` is missing or the files did not make it
into `dist/` — Vite copies `public/` verbatim, so they are unhashed and must be
present under that exact name.

> **Probe for a font that does not exist, too.** Until 2026-08-18 the admin image
> had no `/fonts/` block at all, so a missing `.otf` face fell through to the SPA
> catch-all and came back as **`index.html` with a 200**, which a font loader
> fails on far from the cause. Both images now answer `404`:
>
> ```bash
> docker compose -f compose.prod.yml -p qbank exec -T web \
>   wget -S -q -O /dev/null "http://127.0.0.1/fonts/no-such-face.otf"   # must be 404
> ```
>
> Casing is load-bearing on the same probe: the Mandaram regular is `MANDARAM.ttf`
> and its bold cut `Mandaram-Bold.ttf`. The container filesystem is case-sensitive
> and developer machines are not, so a catalog string that drifts from the file
> passes locally and 404s only here.

The **writer** has its own `/fonts/` block and a smaller set, **two** files:
`MANDARAM.ttf` and `NotoSansMalayalam.ttf` (its fallback face). No Century
Schoolbook, no bold cut, so a `Mandaram-Bold.ttf` probe there 404s by design.
Both of its faces must answer `200` with `Content-Type: font/ttf`:

```bash
for face in MANDARAM.ttf NotoSansMalayalam.ttf; do
  docker compose -f compose.prod.yml -p qbank exec -T writer \
    wget -S -q -O /dev/null "http://127.0.0.1/fonts/$face"
done
```

**A frontend image fails to build with `ERR_PNPM_LOCKFILE_CONFIG_MISMATCH`.**
The lockfile records a pnpm setting (a patch, or `pnpm-workspace.yaml`) that the
`Dockerfile` does not copy into the install layer. Since decision 0095 neither
SPA patches anything: their one patch, to `@react-pdf/layout`, went with
react-pdf, and so did `pnpm-workspace.yaml` and `patches/`, so their install
layer copies `package.json` and `pnpm-lock.yaml` only. If a patch comes back,
copy both into the install layer with it:

```dockerfile
COPY package.json pnpm-lock.yaml pnpm-workspace.yaml ./
COPY patches ./patches
```

**Do not "fix" this by dropping `--frozen-lockfile`.** That installs the
package unpatched and the build goes green; the react-pdf patch was how every
fraction in every paper once came to be misplaced with no error at all.

**`network traefik_proxy declared as external, but could not be found`.** The
Traefik stack hasn't been started on this server yet — it is what creates that
network. Bring it up first
(`ACME_EMAIL=… docker compose -f compose.traefik.yml -p traefik up -d`), then
retry the app stack.

**The seed run ends in `Killed` or `heap out of memory`.** The box had no room
for it. It dies in its check, before anything is written, so nothing needs
undoing: stop the api, run the seed again, start the api
([What a seed needs](#what-a-seed-needs)).

**The seed stops at `The seed files in /seed-data are not right`.** A file is not
the one this build lists: cut short in a copy, changed by hand, or another
version. Nothing was written. Delete the file it names and run again to fetch it,
or copy the right one ([The seed files](#the-seed-files)). `cannot be written to`
is the folder's owner: the `chown` there. `is not in the bucket` means the files
were never pushed to the bucket this server reads.

**The seed run cannot reach MongoDB.** The seed reads `MONGODB_URI` from the same
`.env` as the api, so if the api answers, the address is right. `compose.prod.yml`
has no default network of its own, so the `seed` service carries an explicit
`networks: [traefik_proxy]` for its way out; check it is there with
`docker compose -f compose.prod.yml -p qbank --profile seed config`.

**`Local changes present in /opt/qbank — skipping git pull` on every
deploy, with `git status` showing nothing you edited.** Run `git diff` on the
server: if the only hunks are `old mode 100644` / `new mode 100755` on
`scripts/*.sh`, that is a file-mode diff, not a content one. It appears when the
scripts are committed without the executable bit (a Windows clone has
`core.fileMode=false`, so git never records it) and `setup-app.sh` then
`chmod +x`es them on the server, where `core.fileMode` is `true`. The checkout
is then permanently dirty and `deploy.sh` skips its config pull for good — so
the server keeps running old compose files while reporting a clean deploy. Fixed
in the repo by recording the bit (`git update-index --chmod=+x scripts/*.sh`);
to clear a server that is already in this state, drop the mode-only diff and
pull once by hand:

```bash
cd /opt/qbank
git diff --stat          # confirm it is mode-only before discarding anything
git checkout -- scripts/
git pull --ff-only
git status               # clean, and ls -l scripts/ shows 755
```

Do **not** "fix" this with `git config core.fileMode false` on the server — that
hides the symptom while leaving the scripts non-executable for anyone who clones
the repo fresh.

**`permission denied` on `git pull` or `.env` during a deploy.** `VPS_USER`
is not the account `/opt/qbank` belongs to. Compare `ls -ld
/opt/qbank` with the `VPS_USER` secret; re-running `setup-app.sh` as
the intended account prints the value it should be.

**Certificate is not issued.** Traefik needs the hostname's DNS record to
resolve to this server *before* it can complete the ACME challenge, and each
host is issued separately — so the admin can be fine while the learner is not.
Run `./scripts/check-hosts.sh` first: it compares the hostnames in `.env` with
`.env.example` and resolves each name (`<HOMEPAGE_HOST>` **and**
`www.<HOMEPAGE_HOST>`, which share one certificate and fail together, then
`<ADMIN_HOST>`, `<LEARNER_HOST>`, `<WRITER_HOST>`) against this server's
address. Then `docker logs traefik`.

Let's Encrypt allows **five failed authorizations per name per hour**; past
that, Traefik logs `429 ... rateLimited ... retry after <time>` and nothing
issues until then. Fix the cause before retrying, or each restart spends
another attempt. This happened on 2026-11-07, when the new server's `.env` said
`qfoundry.com` instead of `qfoundry.in`; that is why both deploy scripts now
run `check-hosts.sh` before recreating anything. Once `.env` is fixed, recreate
the containers so their `Host()` labels change: `docker compose -f
compose.prod.yml -p qbank up -d`.

**Which build is live?** The version string is rendered in the app's sidebar
footer. `GET /api/readyz` also returns the API's `buildId`.

---

## Known constraints

- **Run exactly one `api` container.** The AI-tagging queue worker holds an
  in-process lock, as do the question-intelligence queue and the PDF import's
  worker; a second replica would double-process the queue. The paper PDFs'
  drawing process and its `qbank-paper-files` folder assume one container
  too. Scaling needs a distributed lock (a Mongo lease document) first. The feature flags
  assume one container too: a flip from the admin page is applied at once
  only in the process that took the write, and another replica would follow
  at its next 30-second refresh.
- **Monitoring lives in its own repo, and is still being built.** See
  [Monitoring and alerts](#monitoring-and-alerts). On this server, container
  logs are rotated (10 MB × 3) and all five services report real health to
  Docker, so `docker ps` is a truthful local signal, but Compose does not
  restart an unhealthy container and nothing on this box acts on it. When the
  log shipper arrives, its acceptance test is *"a log line from the app appears
  in the dashboard"*: the predecessor project's Loki pipeline was installed but
  silently dropping everything for a year.
- **Back up the `letsencrypt` volume.** It holds `acme.json`. Losing it means
  re-issuing certificates and risking Let's Encrypt rate limits.
- **MongoDB is Atlas, and its free plan makes no backups.** This repo's
  `scripts/backup-db.sh` does, when it is run: nothing schedules it until you add
  the cron line ([Back up the database](#back-up-the-database)).
