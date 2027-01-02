# Quickstart — bring the server up from nothing

**Commands, in order, meant to be pasted one after another.** This is the path
back to a working app after an MVP round has been torn down. Everything here is
explained properly in [README.md](README.md); this file exists so you do not
have to read it again at 1am.

Every step is safe to re-run.

---

## 0. Preconditions

No commands. Confirm these are true before pasting anything:

- [ ] The box is provisioned and Docker works for your account: [INSTRUCTION.md](INSTRUCTION.md) steps 1-3, verified with `docker info`.
- [ ] `scripts/setup-app.sh` has been run once, so `/opt/qbank` exists, holds this repo, and has a filled-in `.env`.
- [ ] `docker login ghcr.io` has been done once on this account (the five GHCR packages are private).
- [ ] Every DNS A record (`HOMEPAGE_HOST` **and** `www.` under it, `ADMIN_HOST`, `LEARNER_HOST`, `WRITER_HOST`) resolves to this server.
- [ ] `API_TAG`, `WEB_TAG`, `LEARNER_TAG`, `WRITER_TAG` and `HOMEPAGE_TAG` in `.env` name **published** tags.
- [ ] **The database is empty.** Production runs on MongoDB Atlas, so there is no container to wipe and `down -v` clears nothing. Clear it in Atlas yourself. Nothing in this repo deletes data.

If any of those is not true, start from [README.md → Set up the application](README.md#set-up-the-application) instead.

---

## 1. Traefik

Owns the shared `traefik_proxy` network, so it goes first. Already running from a
previous round? Skip it, this stack is not torn down between rounds.

```bash
cd /opt/qbank
ACME_EMAIL=you@example.com docker compose -f compose.traefik.yml -p traefik up -d
```

Expect: `Container traefik  Started`.

---

## 2. The app stack

All five services together. Not `deploy.sh` — that deploys one service at a
time, and the frontends' readiness probes reach the api *through* their own
nginx, so starting a torn-down stack one tier at a time is slower for no gain.

```bash
docker compose -f compose.prod.yml -p qbank up -d
```

Expect: `qbank-api`, `qbank-admin`, `qbank-learner`, `qbank-writer` and
`qbank-homepage` started. Give the api ~30s, then:

```bash
docker compose -f compose.prod.yml -p qbank ps
```

Expect: `api` reaches `(healthy)`.

---

## 3. Seed everything — one command

The seed files first, once per server: two files that are in neither git nor the
image. With the four `R2_*` keys in `.env` the seed fetches them; without, copy the
folder over. README, "The seed files".

```bash
mkdir -p seed-data
sudo chown 1000:1000 seed-data      # only if `id -u` is not 1000
# without R2, from a machine that has them, before the chown:
#   scp qbank-seed-data/*.json <account>@<vps>:/opt/qbank/seed-data/
```

Then the System organization, superadmin, taxonomy, and the 163 exam papers and
their 14,858 questions. It runs inside the api image and writes straight to the
database, so **you never sign in or call the API yourself**. It takes up to
1.4 GB for about two minutes, so the api is stopped for it.

`.env` must hold `SEED_WITHOUT_CLASSIFICATION=1`, as `.env.example` does: since
2026-12-27 the questions go in with no classification, and the seed refuses
without it.

```bash
docker compose -f compose.prod.yml -p qbank stop api
docker compose -f compose.prod.yml -p qbank --profile seed run --rm seed
docker compose -f compose.prod.yml -p qbank start api
```

Expect, on an empty database:

```
[seed] Checking the seed files...
2 seed files (46.8 MB): every one matches the list.
[seed] Creating the System organization and superadmin (skipped if present)...
Seeded the system organization (_id=6a71ad994b228f7bf76fb570).
Seeded superadmin: _id=6a71ad994b228f7bf76fb569, ...
[seed] Applying the bundled taxonomy (skipped if it is already the active one)...
Taxonomy v1 (...) applied: 14 subjects, 69 topics, 623 subtopics.
[seed] Seeding the content...
[seed] Check: papers to create 163, already present 0, questions to add 14858, to refresh 0, not in the files 0.
[seed] Left out: 75 questions whose papers are not in the paper file (3 papers).
[seed] Done. Papers created: 163, already present: 0, questions created: 14858, changed: 0, brought back: 0.
[seed] Question intelligence: ...                      (a few lines, one a file)
[seed] Learning content v1: ...
[seed] Finished in 103 s; peak memory 885 MiB.
[seed] Sign in at https://<ADMIN_HOST> with "<SEED_SUPERADMIN_USERNAME>".
```

Run it again and every line reports a skip or a zero. That is the expected
outcome, not a failure. **Exception:** once reviewers have changed question
classifications in the admin app, a re-run puts the seed's classifications back
over theirs (`changed` is no longer zero). Do not re-run it on a database where
classification review has started.

If it fails with `The seed files changed after the classification manifest was
written (...)` or `The classification manifest predates the exam paper lock`,
the build's manifest was not re-hashed for the seed files it lists. That is fixed in
the API repo, not on the server: re-hash locally (`pnpm run
seed:rehash-manifest`), commit, rebuild and deploy.

### Update the taxonomy, or go back to an older one

The taxonomy comes from the API's code. Deploy the api whose
`taxonomy-seed.json` you want, then apply it. It writes a new version only when
the content differs from the active one, so running it twice is harmless.

```bash
docker compose -f compose.prod.yml -p qbank exec -T api node dist/scripts/apply-taxonomy.js
```

To go back, restore the older file in the API repo, deploy that build and run
the same command: it adds a new version holding the old content. Steps and
what to check: README, "Changing the taxonomy".

### The two overrides

Both are one-off, passed inline, with the api stopped for them as above.
Neither belongs in `.env`.

```bash
# import content even though the check found questions the seed files do not list
docker compose -f compose.prod.yml -p qbank --profile seed \
  run --rm -e SEED_FORCE=1 seed

# a fresh database with no question classified, for a first classifier run
# over the whole bank (a question already there keeps what it has)
docker compose -f compose.prod.yml -p qbank --profile seed \
  run --rm -e SEED_WITHOUT_CLASSIFICATION=1 seed
```

`SEED_FORCE` exists for one case only: you added questions deliberately and want
to keep them. If you did not, the check is telling you the database predates
`_id` matching and importing would insert a second copy of every question. Clear
the database and start from step 3 instead.

---

## 4. Verify

```bash
# the three app tiers reach the api through their own /api proxy
docker compose -f compose.prod.yml -p qbank exec -T web     wget -q -O- http://127.0.0.1/api/readyz
docker compose -f compose.prod.yml -p qbank exec -T learner wget -q -O- http://127.0.0.1/api/readyz
docker compose -f compose.prod.yml -p qbank exec -T writer  wget -q -O- http://127.0.0.1/api/readyz
# the homepage passes on two public addresses only; it answers its own health probe
docker compose -f compose.prod.yml -p qbank exec -T homepage wget -q -O- http://127.0.0.1/healthz
```

Expect: `{"status":"ok","database":"connected","buildId":"..."}` from each app tier, `ok` from the homepage.

```bash
# the feature flags reach the apps (public endpoint, no token); the same ETag on all three
for h in ADMIN_HOST LEARNER_HOST WRITER_HOST; do
  curl -s -D - -o /dev/null -X POST "https://$(sed -n "s/^$h=//p" .env)/api/ofrep/v1/evaluate/flags" \
    -H 'Content-Type: application/json' -d '{"context":{}}' | grep -i '^etag'
done
```

Expect: three identical `ETag:` lines. A different one on a host means its `/api` reaches a different API. The switches themselves are in the admin at Manage > Feature flags; see `README.md`, "Switch a feature on or off".

```bash
# the screen fonts, including the one with spaces in its name. Paper PDFs are
# drawn by the api from its own fonts (decision 0095); these are for the screen
for svc in web learner; do
  docker compose -f compose.prod.yml -p qbank exec -T $svc \
    wget -S -q -O /dev/null "http://127.0.0.1/fonts/Century%20Schoolbook%20Std%20Regular.otf"
done

# the learner's four faces, all of its set
for face in "Century%20Schoolbook%20Std%20Bold.otf" MANDARAM.ttf Mandaram-Bold.ttf; do
  docker compose -f compose.prod.yml -p qbank exec -T learner \
    wget -S -q -O /dev/null "http://127.0.0.1/fonts/$face"
done

# the admin's editor faces beyond those four, and one learning-note PDF face
for face in AnjaliOldLipi-Regular.ttf Manjari-Regular.ttf note-pdf/Manjari-Regular.ttf; do
  docker compose -f compose.prod.yml -p qbank exec -T web \
    wget -S -q -O /dev/null "http://127.0.0.1/fonts/$face"
done

# a missing face must 404, never 200 with index.html
docker compose -f compose.prod.yml -p qbank exec -T web \
  wget -S -q -O /dev/null "http://127.0.0.1/fonts/no-such-face.otf"
```

Expect: `200 OK` with a `font/otf` or `font/ttf` type for every face, `404` for
the missing one. A 200 there means the `/fonts/` block is missing, and
questions on screen fall back to another face.

The writer ships its own, smaller set: `MANDARAM.ttf` and `NotoSansMalayalam.ttf`
only, no Century Schoolbook and no bold cut, so `Mandaram-Bold.ttf` is *meant*
to 404 there.

```bash
for face in MANDARAM.ttf NotoSansMalayalam.ttf; do
  docker compose -f compose.prod.yml -p qbank exec -T writer \
    wget -S -q -O /dev/null "http://127.0.0.1/fonts/$face"
done
```

Expect: `200 OK` with `Content-Type: font/ttf` for both.

Then in a browser:

- `https://<HOMEPAGE_HOST>` — the marketing site renders; `curl -sI https://www.<HOMEPAGE_HOST>/` answers `301` with a `Location:` on the apex; the Sign in to Studio link opens `https://<ADMIN_HOST>`.
- `https://<ADMIN_HOST>` — lands on `/login` (the root redirects there for a visitor); sign in as the seeded superadmin, set a new password when prompted, confirm the taxonomy page shows subjects and the exam papers list shows 163.
- `https://<LEARNER_HOST>` — sign in by mobile number, open a paper, download it (the api draws the file), and confirm the Malayalam renders and copies out of the PDF.
- `https://<WRITER_HOST>` — create a `writer` account in the admin and assign it a draft exam paper; sign in with it, open the paper, add a question, and confirm the Malayalam renders. Also check the writer's Malayalam face: `docker compose -f compose.prod.yml -p qbank exec -T writer wget -S -q -O /dev/null http://127.0.0.1/fonts/MANDARAM.ttf` answers `200` with `font/ttf`.

### Paper lifecycle audit (once, when the decision 0040 build first goes out)

Read-only report of published papers with no questions and stale question counts, run inside the api container so it uses that container's `MONGODB_URI`. Exit `0` means clean. `--apply` moves empty published papers back to draft and refreshes the counts. Details: `qbank-api/src/scripts/audit-paper-lifecycle.ts`.

```bash
docker compose -f compose.prod.yml -p qbank exec -T api node dist/scripts/audit-paper-lifecycle.js
docker compose -f compose.prod.yml -p qbank exec -T api node dist/scripts/audit-paper-lifecycle.js --apply
```

### Server-drawn paper PDFs (once, before the decision 0095 build first goes out)

Measure the box with the API image you are about to deploy, before deploying it; how to read the figures: README, "Measure the server for paper PDFs". Then deploy the API first, and the admin and the learner straight after it (the old download routes are gone).

```bash
./scripts/measure-paper-pdfs.sh <api image tag>
```

### The question intelligence build (once, when it first goes out)

Deploy the API, then the admin; the writer and the learner need nothing. The seed step from §3 restores the paid results (one `Question intelligence:` line per file). Then wait for the queue to index the bank (about an hour) and switch `question-intelligence` on at Settings > Platform > Feature flags. Order and reasons: README, "Switch question intelligence on".

```bash
# the queue's backlog, superadmin token; done when pending is 0
curl -s -H "Authorization: Bearer <token>" "https://<ADMIN_HOST>/api/health/load" | grep -o '"questionIntelligence":{[^}]*}'
```

### The decision 0046 build (7th level)

The decision 0046 build adds `7th_level` and re-levels thirteen Last Grade Servants papers in the seed file, so re-run the seed step from §3 (it is idempotent) after the api is up. Then deploy the learner app and the admin app, in that order: both pin `examLevels` in their drift checks. There is no index or label migration: the database is seeded fresh, and the API ships the taxonomy it seeds.

---

## 5. Pull the latest build and restart everything

**This is the loop to use until the git pipelines are wired up.** Every push to
an app repo publishes `:latest` alongside its `:<short-sha>` tag, so pointing the
stack at `latest` and pulling is enough to pick up whatever was last built.

**One command does the whole thing:**

```bash
cd /opt/qbank
./scripts/deploy-latest.sh
```

Stop, pull, start, and prove all four nginx tiers answer. Add `--seed` to run the
step 3 bootstrap in the same pass, which is what you want after clearing the
database:

```bash
./scripts/deploy-latest.sh --seed
```

| Flag | Does |
|---|---|
| *(none)* | `down`, `pull`, `up -d`, then probe every nginx tier: `/api/readyz` through `web`, `learner` and `writer`, `/healthz` on `homepage` |
| `--seed` | also runs the seed profile, with the api stopped for it and started again after |
| `--no-down` | skip the stop; compose recreates only services whose image changed, so an unchanged frontend is not bounced |
| `--tag <tag>` | use a pinned tag instead of `latest`, for all five services at once |
| `--help` | the summary above |

It refuses to touch anything if `.env` is missing a key that `.env.example` has,
the same check `deploy.sh` runs, and it takes the **same lock** as `deploy.sh` so
a refresh and a CI deploy cannot interleave.

### The same thing by hand

If you would rather not use the script, or want to see what it does:

```bash
cd /opt/qbank

# 1. point every service at the newest published image, and stamp a fresh
#    BUILD_ID so old sessions are retired the way a real deploy retires them
sed -i 's/^API_TAG=.*/API_TAG=latest/;s/^WEB_TAG=.*/WEB_TAG=latest/;s/^LEARNER_TAG=.*/LEARNER_TAG=latest/;s/^WRITER_TAG=.*/WRITER_TAG=latest/;s/^HOMEPAGE_TAG=.*/HOMEPAGE_TAG=latest/' .env
sed -i "s/^BUILD_ID=.*/BUILD_ID=$(date +%y%m%d%H%M)-latest/" .env

# 2. stop all app services
docker compose -f compose.prod.yml -p qbank down

# 3. pull the newest images
docker compose -f compose.prod.yml -p qbank pull

# 4. start everything again
docker compose -f compose.prod.yml -p qbank up -d
```

Step 1 only has to be run **once**; after that `.env` already says `latest` and
the loop is just steps 2 to 4. Re-stamping `BUILD_ID` each time is what signs out
sessions minted by the previous build, which a pinned-tag deploy gets for free.

Then, if the database was cleared, seed it: the three commands of section 3.

> **Never add `-v` to that `down`.** It would delete the `ai_tagging_jobs`
> volume, and OpenAI batch jobs run for minutes to 24 hours with their artefacts
> on it, the `qbank-pdf-import` volume, with the file and pictures of every
> open PDF import, and the `qbank-learning-content` volume, with learning
> content's pictures and published copies while they are kept on disk. (The
> `qbank-paper-files` volume is only a cache of drawn question papers: losing
> it costs redraws.) It is also **not** a way to reset data: the database is MongoDB Atlas,
> which no compose command touches. Clear that in Atlas.

> **`latest` is a testing convenience, not the deployment model.** While the tags
> say `latest` you cannot roll back, because `rollback.sh` works by redeploying a
> pinned tag and there is no record here of which build you are on. `docker
> compose -f compose.prod.yml -p qbank images` shows the image IDs you are
> actually running. When the pipelines land, go back to pinned short-SHA tags,
> which is what `deploy.sh` writes.

---

## 6. Once the git pipelines are wired up

CI then does all of the above on every push, and by hand it becomes:

```bash
cd /opt/qbank
./scripts/deploy.sh api     <sha>
./scripts/deploy.sh web     <sha>   # staff back office
./scripts/deploy.sh learner <sha>   # learner app
./scripts/deploy.sh writer  <sha>   # writer portal
./scripts/deploy.sh homepage <sha>  # marketing site
```

Roll back:

```bash
./scripts/rollback.sh api            # list the tags on this host
./scripts/rollback.sh api <old-sha>
```

---

## Back up and restore the database

One archive in `backups/` and in the bucket's `backup/db/`, the last 7 kept in each.
It holds personal data: the bucket stays private. What it does and does not hold:
README, "Back up the database".

```bash
cd /opt/qbank
./scripts/backup-db.sh
```

Expect: `<n> documents in <n> collections`, the archive's name, `In the bucket`, `Done`.

```bash
# optional, nightly: crontab -e, then this line (21:15 UTC is 2:45 am in India)
15 21 * * * cd /opt/qbank && ./scripts/backup-db.sh >> backups/backup.log 2>&1
```

Restore. It asks for the database's name, refuses one that is not empty, and deletes
nothing. Read README, "Restore a backup", before pointing the app at an old one.

```bash
./scripts/restore-db.sh --list
./scripts/restore-db.sh <archive> --into qbank_restored
```

Locally: the same two with `--local` (and `--no-upload` to keep a backup off R2).

---

## The same thing locally

The prod-parity stack, which brings its own MongoDB and needs no Traefik, DNS or
TLS. Use it to rehearse any of the above:

```bash
cd qbank-deploy
cp -n .env.local.example .env.local                    # once: the local settings, survive every rebuild
./scripts/local.sh down -v                             # wipe the database
./scripts/local.sh up -d --build
./scripts/local.sh --profile seed run --rm seed        # reads ../qbank-seed-data
# → http://localhost:8080  (admin)
# → http://localhost:8081  (learner)
# → http://localhost:8082  (writer)
# → http://localhost:8083  (homepage)
```

---

## Adding a frontend tier to a running server

Once per new tier (the writer portal and the marketing site both arrive this
way; the worked example below is the writer's). **The order matters**: this
repo's `.env.example` names three new keys (`X_HOST`, `X_TAG`, `X_IMAGE`),
`deploy.sh` checks the server's `.env` against it after pulling this repo, and a
missing key stops **every** service's deploy, not just the new tier's.

1. **DNS:** point the new host (`WRITER_HOST`, `writer.qfoundry.in`) at this
   server and let it propagate. Let's Encrypt cannot issue the certificate until
   it does. For the homepage that is **two** records, the apex and `www.`, which
   share one certificate.
2. **`.env` first:** add the three keys, and, for an app tier, the new origin to
   `CLIENT_URL` (the homepage calls the API only through its own nginx and is not listed there):
   ```bash
   cd /opt/qbank
   cat >> .env <<'KEYS'
   WRITER_HOST=writer.qfoundry.in
   WRITER_TAG=latest
   WRITER_IMAGE=ghcr.io/mroshan74/qbank-writer
   KEYS
   nano .env   # append ,https://writer.qfoundry.in to CLIENT_URL
   ```
3. **GitHub:** in the new repo's settings set the four deploy secrets
   (`VPS_HOST`, `VPS_USER`, `VPS_SSH_KEY`, `VPS_SSH_KEY_PASSPHRASE`), the same
   values the other app repos use.
4. **Push this repo** (the new service, scripts and docs), then pull it here:
   `git -C /opt/qbank pull --ff-only`.
5. **First image:** push the new repo to `main`. CI lints, checks the env files
   and the copy, builds, publishes `ghcr.io/mroshan74/<repo>` and runs
   `deploy.sh <service> <sha>`. Make the new GHCR package **private**, like the
   others, so the server's stored login keeps working.
6. **Verify:** §4's lines for the tier, then its host in a browser.
7. For the writer: **the API build with decision 0056** (the writer limits) must
   be live before writers use the portal; deploy `qbank-api` first if it is not.

Roll back the tier alone with `./scripts/rollback.sh <service> <tag>`; nothing
else restarts.

## First deploy on a new server (the qfoundry.in hosts)

Phase 4 of the workspace roadmap `docs/roadmaps/qfoundry-brand-and-hostnames.md`.
The previous server was deleted on 2026-11-07, so this is a clean bootstrap, not
a migration: sections 0 to 4 above are the procedure, and this section only fixes
the order and the values that are new. Delete it once the server is live.

```bash
# 1. Provision the box: INSTRUCTION.md steps 1 to 3 (harden, SSH keys, Docker
#    permissions). Nothing here runs until `docker info` works for the deploy
#    account.

# 2. DNS at the registrar, low TTL, A records on the NEW server's IP:
#    qfoundry.in (@), www.qfoundry.in, studio.qfoundry.in, prep.qfoundry.in,
#    writer.qfoundry.in. The apex and www. share one certificate, so both must
#    resolve before the homepage's first deploy.
dig +short qfoundry.in www.qfoundry.in studio.qfoundry.in prep.qfoundry.in writer.qfoundry.in

# 3. Push qbank-deploy first: setup-app.sh fetches it from GitHub. Nothing
#    deploys from this push (this repo has no workflow).

# 4. On the server, as the account CI will connect as:
curl -fsSL https://raw.githubusercontent.com/mroshan74/qbank-deploy/main/scripts/setup-app.sh | bash
cd /opt/qbank && nano .env
#    HOMEPAGE_HOST=qfoundry.in   ADMIN_HOST=studio.qfoundry.in
#    LEARNER_HOST=prep.qfoundry.in   WRITER_HOST=writer.qfoundry.in
#    CLIENT_URL=https://studio.qfoundry.in,https://prep.qfoundry.in,https://writer.qfoundry.in
#    (all five are already these values in .env.example; do not retype them.
#    The domain is qfoundry.in, NOT .com: a wrong host burns Let's Encrypt's
#    five attempts an hour. ./scripts/check-hosts.sh proves .env and DNS.)
#    MONGODB_URI=... with the database name `qbank` (a fresh database on Atlas),
#    JWT_SECRET, OPENAI_API_KEY, OTP_PROVIDER=message_central and the two
#    MESSAGE_CENTRAL_* values, SEED_SUPERADMIN_*; every *_TAG stays `latest`.
#    Leave PORT=5000 alone: the api image listens there and nginx proxies to it.
./scripts/check-hosts.sh            # .env matches .env.example, and all five names resolve here
ACME_EMAIL=you@example.com docker compose -f compose.traefik.yml -p traefik up -d   # section 1
docker login ghcr.io                                                                 # if declined in setup-app.sh

# 5. GitHub: set the four deploy secrets on ALL FIVE app repos (qbank-api,
#    qbank-admin, qbank-learner, qbank-writer, qbank-homepage): VPS_HOST (the
#    new IP), VPS_USER (setup-app.sh printed it), VPS_SSH_KEY,
#    VPS_SSH_KEY_PASSPHRASE. The old values point at a server that no longer
#    exists, so every repo needs new ones, not only the two new repos.

# 6. Push the app repos in this order, letting each CI run finish:
#    qbank-api, qbank-homepage, qbank-learner, qbank-writer, qbank-admin.
#    Mind the branch each workflow watches: `master` for qbank-api and
#    qbank-admin, `main` for the other three.
#    Each run builds ghcr.io/mroshan74/<repo>:<sha> and :latest and runs
#    deploy.sh <service> <sha>; the first run of each creates its container and
#    Traefik requests its certificate (watch `docker logs traefik` for ACME).
#    The api's run is proved at the api container itself (there is no web
#    container yet; deploy.sh says so and carries on); every later run is
#    proved through its own tier's nginx, the way a browser reaches it.
#    The GHCR packages are private because the repos are; check once.

# 7. Seed the empty database: section 3, the api stopped for it. The seed files
#    must be in seed-data/ or in the server's bucket first.
mkdir -p seed-data                                     # and the chown of section 3
docker compose -f compose.prod.yml -p qbank stop api
docker compose -f compose.prod.yml -p qbank --profile seed run --rm seed
docker compose -f compose.prod.yml -p qbank start api

# 8. Verify: section 4, plus
curl -sI https://www.qfoundry.in/ | grep -i '^location'        # the apex
curl -s https://qfoundry.in/healthz                             # ok
#    studio/ lands on /login; a staff, a writer and a learner sign-in; a
#    community-organization PDF says "Prepared with QFoundry".
./scripts/rollback.sh homepage <sha>   # once, to prove the path; it is a no-op redeploy

# 9. Clean up what the old server left behind elsewhere: drop the `pscarchiver`
#    database in Atlas and delete the old psc-archiver-* GHCR packages. The
#    trynbuild DNS records stay: they are a test stack's (TEST-STACK.md).
```

---

## Switch Telegram on (optional)

Off by default. Needs the production bot's token from BotFather; never the
token used on a developer machine. Detail: `README.md`, "Switch Telegram on".

```bash
cd /opt/qbank
echo 'TELEGRAM_BOT_TOKEN=<the token>' >> .env
docker compose -f compose.prod.yml -p qbank up -d api
docker logs qbank-api 2>&1 | grep -i telegram | tail -3
# → Telegram updates: long polling started.
# → Telegram post queue started ...
```

Then, in the admin as a superadmin: User Management, the organization's owner,
grant `telegram:manage`. The owner connects a channel under Workspace settings,
Telegram.

Off again: remove the line from `.env`, then the same `up -d api`.

## Switch the watchdog on (optional)

Off by default. The api then messages you on Telegram about its own errors and
the box's memory, disk and database. Needs the **ops bot's** token and your
chat id (`qbank-monitoring/README.md`, "The ops bot"); never the product bot's
token. Detail: `README.md`, "Switch the watchdog on".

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
# and a Telegram message: [prod] QFoundry API / Started, build ...
```

Off again: remove the three lines from `.env`, then the same `up -d api`.

## Monitoring (not in this repo)

Nothing else here to paste. The rest of monitoring is the sibling repo
`qbank-monitoring`, with its own `QUICKSTART.md`, and bringing this server up
never depends on it. Detail: `README.md`, "Monitoring and alerts".

After a first deploy on a new server, point the hosted uptime checks at it (the
list is in `qbank-monitoring/README.md`, "Always-on outside checks"); they use
hostnames, so a server that kept its DNS names needs no change.

## When it goes wrong

| Symptom | Cause |
|---|---|
| `network traefik_proxy declared as external, but could not be found` | Step 1 was skipped |
| `deploy.sh api` says `No running web container to probe through` | Informational. Nothing has deployed the admin yet, so the api is proved at its own port; the line disappears after the first `web` deploy |
| Seed ends in `Killed` or `heap out of memory` | No room for it on the box. Nothing was written: stop the api, run it again, start the api (step 3) |
| `The seed files in /seed-data are not right` | A file is not the one this build lists. Nothing was written: delete it and run again, or copy the right one (step 3) |
| `Refusing to import: N questions ... are not in the seed files` | The database is not empty and predates `_id` matching. Clear it and re-run step 3 |
| `unauthorized` / `denied` pulling an image | No GHCR login on this account, or a fine-grained PAT instead of a classic one with `read:packages` |
| `manifest unknown` pulling `:latest` | That repo's workflow has never completed a build, so no `:latest` exists yet. Push once, or set that one tag back to a short SHA that does exist |
| A refresh pulled nothing and the app looks unchanged | `:latest` has not moved since the last pull. Confirm the build actually ran, then compare `docker compose -f compose.prod.yml -p qbank images` before and after |
| Certificate not issued | DNS does not resolve yet. `dig +short` the host (for the homepage **both** the apex and `www.`, they share one certificate), then `docker logs traefik` |

Longer list, with the reasoning: [README.md → Troubleshooting](README.md#troubleshooting).
