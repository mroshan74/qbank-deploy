# Test stacks, step by step

A test stack is a second copy of Studio, the learner app and the writer app, running on the production
server on a domain of its own. Use it to try a build, or a Telegram bot, before production has it.

There can be several at once. Two things tell them apart, and both are yours to choose:

| | First stack | Rules |
|---|---|---|
| **Name** | `test` | 2 to 16 small letters and digits. Its folder, containers, database and image tag all carry it |
| **Domain** | `trynbuild.com` | any domain or subdomain. The apps are at `studio.`, `prep.` and `writer.` in front of it |

**In every new terminal, on the PC or the server, paste these two lines first.** The commands below use
them, so a different stack needs only different values here.

```bash
NAME=test
DOMAIN=trynbuild.com
```

Contents: [set one up](#set-up-a-stack) · [put a new build on it](#put-a-new-build-on-it) ·
[change its domain](#change-the-domain) · [add another](#add-another-stack) ·
[stop or remove it](#stop-it-or-remove-it) · [when it goes wrong](#when-it-goes-wrong)

---

## Set up a stack

### 1. Check the server has room

On the **server**:

```bash
free -m
docker ps --format '{{.Names}}'
```

A stack uses about 200 MB when idle, and its API is stopped at 700 MB so that it cannot take
production's memory. You want 400 MB or more under `available`. The list must include `traefik`.

### 2. Add the DNS records

In **Cloudflare**, three A records pointing at the server's address, each with the grey cloud
("DNS only"): `studio`, `prep` and `writer` under your domain. The bare domain needs none: the homepage
is not part of a test stack.

Check, on the **server**. Each line must show the server's address:

```bash
for h in studio prep writer; do getent ahostsv4 $h.$DOMAIN | head -1; done
```

### 3. Make the database user

The stack gets a database named `qbank-<name>` on the cluster you already have. In **Atlas**, open
Database Access and add a user:

- Privileges: **Specific Privileges**, `readWrite` on the database `qbank-test` (`qbank-` and your
  stack's name), and nothing else.
- Note its name and password. Letters and digits only in the password saves trouble in the address.

This user cannot touch production's database, so a wrong name in a command is refused instead of
written there. Under Network Access, the server is already allowed; add your PC's address for the next
step.

The address to use from here on is the cluster's usual one with this user in it:

```
mongodb+srv://<user>:<password>@<cluster>.mongodb.net
```

### 4. Copy the data in

Choose one.

**A. From a local stack** (recommended: your latest work, and no real learners). On the **PC**, in
**Git Bash**, not PowerShell, which damages the copy. `qbank-batches-mongo-1` is the batches stack;
the main local one is `qbank-local-mongo-1`.

```bash
docker exec qbank-batches-mongo-1 mongodump --quiet --db qbank --archive --gzip |
  docker run --rm -i mongo:8 mongorestore --archive --gzip \
    --uri "mongodb+srv://<user>:<password>@<cluster>.mongodb.net" \
    --nsFrom='qbank.*' --nsTo="qbank-$NAME.*"
```

**B. From production.** This puts real learners' names and numbers on the test site. On the **server**:

```bash
cd /opt/qbank
./scripts/backup-db.sh
./scripts/restore-db.sh <the archive it names> --into qbank-$NAME
```

You should see: the number of documents restored, and `qbank-<name>` in Atlas.

Passwords come with the data, and this site is public. After the first sign-in, change any weak one.

### 5. Make the bot

In Telegram, **BotFather**, `/newbot`. Each stack needs a bot of its own: not production's, and not the
one a local stack uses. Two programs reading one bot knock each other out.

| In BotFather | Set it to |
|---|---|
| Bot Settings, Configure Mini App, Main Mini App | `https://prep.<your domain>` |
| Login Widget, after **Switch to OpenID Connect Login** | origin `https://prep.<your domain>`, and redirect `https://prep.<your domain>/login/telegram` |

Note three values: the bot's **token**, and the Login Widget's **Client ID** and **Client Secret**.

### 6. Build and push the images

On the **PC**, in Git Bash. The script builds what the repos have checked out, uncommitted changes
included, so switch them to the branches you want to test first.

Once per PC, sign in to GitHub's registry with a classic token that has `write:packages`:

```bash
docker login ghcr.io -u <your GitHub username>
```

Then:

```bash
cd "/c/00 FILES/PROJECTS/2026/qfoundry/qbank-deploy"
./scripts/test-images.sh $NAME $DOMAIN
```

You should see: one line per app naming its branch and commit, then `✓ Pushed`.

**Do not run a repo's GitHub workflow on a branch for this.** It also moves `:latest`, which production
pulls, and tries to deploy to production.

### 7. Make the folder and its settings

On the **server**:

```bash
sudo install -d -o "$USER" -g "$(id -gn)" /opt/qbank-$NAME
git clone "$(git -C /opt/qbank remote get-url origin)" /opt/qbank-$NAME
cd /opt/qbank-$NAME
./scripts/test-stack.sh init $NAME $DOMAIN
nano .env
```

`init` writes `.env` with the hostnames, the image tags and a new JWT secret. It sets sign-in codes to
go to the log, so no SMS is sent, and leaves the AI queues off. Fill in the rest:

| Key | Value |
|---|---|
| `MONGODB_URI` | put your user, password and cluster in. Keep the end as `init` wrote it: `/qbank-<name>?...` |
| `TELEGRAM_BOT_TOKEN` | the bot's token |
| `TELEGRAM_LOGIN_CLIENT_ID`, `TELEGRAM_LOGIN_CLIENT_SECRET` | from the Login Widget |
| `TELEGRAM_MINI_APP_ENABLED` | remove the `# ` in front, so it reads `=true` |

Leave `OPENAI_API_KEY` empty unless you are testing something that needs it: it spends real money.
Without the `R2_*` keys, pictures the copied data keeps in the bucket do not show.

### 8. Start it

```bash
./scripts/test-stack.sh up
```

It checks `.env` against production's and every other test stack's first, and changes nothing if they
share a hostname, database, secret or bot. You should see, at the end:

```
✓ Up: https://studio.<domain>  https://prep.<domain>  https://writer.<domain>
```

The first visit may show a certificate warning for a minute while Traefik gets the certificates.

### 9. Try it

- [ ] `https://studio.<domain>` opens the sign-in page, and your usual login works.
- [ ] `https://prep.<domain>` signs in with a mobile number. The code is in the log:
      `./scripts/test-stack.sh code`
- [ ] The bot's menu button opens the learner app inside Telegram.
- [ ] `docker logs qbank-$NAME-api 2>&1 | grep -i telegram | tail -3` says `long polling started`, with no
      `409` after it.
- [ ] Studio can connect a **test** channel to the new bot. Channels in the copied data belong to the
      old bot, so they cannot be used.
- [ ] `https://qfoundry.in`, `studio.` and `prep.` still work.

---

## Put a new build on it

On the **PC**, in `qbank-deploy`. Name only the apps you changed, or none for all four:

```bash
./scripts/test-images.sh $NAME $DOMAIN api learner
```

On the **server**:

```bash
cd /opt/qbank-$NAME
git pull                        # only needed when qbank-deploy changed
./scripts/test-stack.sh update
```

Everyone signed in to the test site has to sign in again.

---

## Change the domain

Nothing is tied to `trynbuild.com`. The data, the bot and the stack's name all stay.

1. On the **server**, with the new domain in `DOMAIN`:

   ```bash
   cd /opt/qbank-$NAME
   ./scripts/test-stack.sh domain $DOMAIN
   ```

   Nothing restarts yet. It lists what the next three steps need.
2. In **Cloudflare**, add the three A records for the new domain (step 2 above).
3. In **BotFather**, change the Main Mini App and the Login Widget's two addresses (step 5 above).
4. On the **PC**, build Studio again. The learner app's address is written into it when it is built:

   ```bash
   ./scripts/test-images.sh $NAME $DOMAIN admin
   ```
5. On the **server**: `./scripts/test-stack.sh update`

If Studio was not rebuilt, `update` says so. The old domain answers 404 from then on, and links already
posted with it stop working.

---

## Add another stack

Follow [Set up a stack](#set-up-a-stack) from step 1 with a new name and domain. For example:

```bash
NAME=qa
DOMAIN=qa.trynbuild.com
```

That gives `studio.qa.trynbuild.com` and so on, without buying a domain: in Cloudflare the three records
are then named `studio.qa`, `prep.qa` and `writer.qa`.

Each stack needs its own name, domain, database and bot, and `up` refuses to start one that shares any
of them. All of them share the server's memory and the Atlas cluster's limits (512 MB and 100
operations a second on the free plan), so stop the ones you are not using.

To see every stack on the server: `docker ps --format '{{.Names}}\t{{.Status}}'`. Production's containers
are `qbank-api`, `qbank-admin` and so on; a test stack's have its name in the middle, `qbank-test-api`.

---

## Stop it, or remove it

Stop it and free its memory. Its data and settings stay, and `up` brings it back:

```bash
cd /opt/qbank-$NAME
./scripts/test-stack.sh down
```

Remove it for good:

1. `./scripts/test-stack.sh down -v`, which also deletes this stack's stored files. It cannot reach
   another stack's.
2. `cd /opt && rm -rf "/opt/qbank-${NAME:?}"`. Look at the name first: `/opt/qbank` with nothing after it
   is production.
3. In Atlas, drop the database `qbank-<name>` and its user.
4. In Cloudflare, delete the three records. In BotFather, `/deletebot`.

---

## When it goes wrong

| What you see | What to do |
|---|---|
| `Nothing was changed`, with a list above it | each line names a setting in `.env` to correct |
| `manifest unknown` when pulling | no image with this stack's tag: run `test-images.sh` with the same name |
| `denied` when pushing | sign in again with a classic token that has `write:packages` |
| `did not answer within 90s` | the API's last lines are printed above it. Usually the address: wrong password, or the server not allowed in Atlas |
| Every address of one stack answers 504 | Traefik was made again and left the stack's network: run `up` once |
| A certificate warning that stays | `docker logs traefik 2>&1 \| grep -i acme \| tail`. Usually a DNS record missing, or with the orange cloud on |
| `409` beside Telegram in the API's log | something else is reading this bot. Each stack needs its own |
| `This Studio was built for another domain` | build `admin` again with this stack's domain, then `update` |

**Never run `deploy.sh`, `deploy-latest.sh` or `rollback.sh` in a test stack's folder.** They act on
production's containers from any folder. They refuse there today, because the hostnames do not match
`.env.example`, so leave that file unchanged.
