# GalaxyNet Revival

[![Pages](https://github.com/kyroskoh/GalaxyNet-Revival/actions/workflows/pages.yml/badge.svg)](https://github.com/kyroskoh/GalaxyNet-Revival/actions/workflows/pages.yml) [![IRC](https://img.shields.io/badge/IRC-UnrealIRCd%206-1F6FEB)](unrealircd) [![Services](https://img.shields.io/badge/services-Anope%202.0-8A2BE2)](anope) [![Web](https://img.shields.io/badge/web-Astro%20%2B%20TypeScript-FF5D01?logo=astro&logoColor=white)](web) [![Docker](https://img.shields.io/badge/Docker-Compose-2496ED?logo=docker&logoColor=white)](docker-compose.yml) [![Licence](https://img.shields.io/badge/licence-GPL--2.0-blue)](LICENSE)

**Status:** Running, phases 1 to 8 done · **Website:** [www.galaxynet.cc](https://www.galaxynet.cc) · **Author:** [Kyros Koh](https://github.com/kyroskoh) · **Repository:** [kyroskoh/GalaxyNet-Revival](https://github.com/kyroskoh/GalaxyNet-Revival) · **Changelog:** [CHANGELOG.md](CHANGELOG.md)

**Connect. Register. Chat.** A working replica of Singapore's old **GalaxyNet** IRC network: **hubs** with **leaf** servers, and services that answer to the old names and commands, **Q**, **NS**, **MS** and **NOVA**, the way mIRC users typed them in the 2000s:

```
/msg NS REGISTER me@myisp.com.sg
/msg NS@services.galaxynet.cc AUTH mynick mypassword
/msg NOVA REGISTER #mychan nick1 nick2 nick3 nick4 nick5 nick6
/msg Q OPME
/msg Q ADD #mychan friend 100
/msg MS NOTE friend see you at Lucky Plaza
```

| Area | Status |
| --- | --- |
| Hubs and leaves, TLS with your own CA or Let's Encrypt, hubs without clients | ✅ |
| Q, NS, MS and NOVA with the GalaxyNet commands | ✅ |
| Several hubs, linking by region and ping, failover (linkd) | ✅ |
| Oper roles, server allow and block lists | ✅ |
| Nick expiry after 90 days, permanent nicks on request | ✅ |
| Registration mail through any SMTP relay, with a Mailpit test inbox | ✅ |
| Website: connect, commands with real replies, Cservice, Spam-Com, School, Gazette | ✅ |
| Web chat in the browser, with SSL to the servers (The Lounge) | ✅ |
| services2, and failover on MySQL, MariaDB or PostgreSQL | ✅ |
| Database replication across machines, automatic failover with a witness | ✅ |
| Cservice by services: lost passwords, email and nick changes, bot flags, channel transfers, Spam-Com, helper training, trial links | ✅ |
| Secrets copied between machines, and a firewall for the database ports | ✅ |
| GeoDNS, Cservice web forms, the Gazette's archive | 🗓️ Planned ([ROADMAP.md](ROADMAP.md)) |

## Features

- **The old commands.** The original "Pulsar v2.5" services code was never published, so this rebuilds them on Anope from the old *GalaxyNet HelpDesk* reference: Q levels 000 to 500, NS, MS and NOVA. Every command is checked by a test and shown, with services' real replies, on the website.
- **Hubs and leaves.** Hubs take no clients; users connect to `irc.<domain>` and land on a leaf. Leaves link to the best hub by region and ping, and move back after a netsplit.
- **Run by roles.** Network admins, hub admins, server admins and helpers, each with their own rights, granted with `scripts/oper.sh`.
- **One settings file.** The network's name, domain, servers, channels, mail and website all come from `.env`.
- **A website that follows the network.** Built from the same `.env`, for GitHub Pages or your own server.
- **Chat in the browser.** The web chat at `chat.<domain>` connects people to `irc.<domain>` with SSL on 6697, with no client to install; the servers see each web user's own address.
- **Built to stay up.** Services fail over to services2, and the database runs on two machines with a witness, so a lost machine is replaced within a minute without anyone stepping in.

| Part | Software |
| --- | --- |
| IRC servers (hubs and leaves) | UnrealIRCd 6 |
| Services | Anope 2.0.21 |
| GalaxyNet behaviour | `anope/modules/galaxynet.cpp` (custom module) and `anope/conf/galaxynet.conf` (command map) |
| Website | Astro and TypeScript, in `web/` |
| Web chat | The Lounge, in `webchat/` |
| Database (failover) | PostgreSQL with Patroni and etcd, or MariaDB with Galera, behind HAProxy (`dbproxy/`) |

## Network layout

This network (`.env`): two machines, each with a hub, a leaf, services, a database node and the web chat, and a third machine that only votes for the database.

```
           Toronto (primary)                          Salt Lake City (secondary)
  services.galaxynet.cc                       services2.galaxynet.cc (stands by)
  (Q, NS, OS, BS, Global, MS2, NOVA2)        (MS, NOVA, NS2, Q2)
  db-toronto: PostgreSQL primary  ---------> db-utah: live copy, takes over
  web chat (chat.galaxynet.cc)                web chat (chat.galaxynet.cc)
               | 7001                                     | 7001
     hub-na.galaxynet.cc  ----------- 7000 -----------  hub-na2.galaxynet.cc
     (core hub)                                         (core if hub-na is down)
               | 7000                                     | 7000
     toronto.galaxynet.cc                               utah.galaxynet.cc
     :6667  :6697 TLS                                   :6667  :6697 TLS
               \_____________ irc.galaxynet.cc ______________/

               db-witness (tnahosting.layeredserver.com): votes only
```

Both services servers are always on the network; their bots split between them as shown, and whichever process runs (services, or services2 after a failover) serves all of them. `.env.example` has a one-machine example (a hub and two leaves, `sg1` and `sg2`), which the tests use.

* **Hubs take no clients.** They have only server ports (7000 for servers, 7001 for services). Users and opers connect to `irc.<domain>` (DNS round-robin, or GeoDNS, over the leaves) or to a leaf by name.
* **More than one hub**: list them in `HUBS` (priority order: the first one up is the core). Each leaf links to the **best hub**, same region first and then the lowest ping, by itself (**linkd**), and moves back after a netsplit when a better hub returns. A leaf turns into a hub by moving its id from `LEAVES` to `HUBS`.
* Leaves link only to hubs. Only a network admin may link two leaves, and only while every hub is down; linkd moves them back to a hub when one returns.
* Services link only to hubs, never to a leaf.
* **Two services servers**, as on the old network: `services.<domain>` carries NS, Q, OS and Global, and `services2.<domain>` carries MS and NOVA (`SERVICES2_BOTS`). One services process shows both. With a shared database a second process can take over when the first one stops ([Services failover](#services-failover)).
* **Twins:** NS2, Q2, MS2 and NOVA2 answer every command their bot does, from the other services server (`/msg Q2 OPME #chan` works like `/msg Q OPME #chan`). Q2 also stands in for Q: if Q is still not in a registered channel that has people in it at a check (every 15 seconds), Q2 joins it, and leaves when Q is back or the channel empties. Set `SERVICES_TWINS` (empty for none) and `SERVICES_TWIN_SUFFIX` in `.env`.
* Servers recognise each other by **certificate fingerprint** (UnrealIRCd `spkifp`), not by a shared password. A server with the right name but a different certificate is refused.
* Network admins decide **which servers may join** (deny and allow lists, and trials for new servers: `/msg OS SERVER`).

## Quick start (Docker, on a Linux VM)

The short version is below. For the recommended production layout, settings for several machines, and a quick start **without Docker** (systemd), see the [deployment guide](docs/DEPLOYMENT.md); for everyday commands, backups and upgrades, the [maintenance guide](docs/MAINTENANCE.md).

You need Docker with the compose plugin, on Ubuntu or Debian. A small Linux VM works best. Docker on Windows Server is awkward for this. The images are based on Ubuntu 24.04.

```sh
./setup.sh kyros                 # your nick here: it becomes Services Root
docker compose up -d --build     # builds UnrealIRCd + Anope; the first build takes a few minutes
docker compose logs -f           # watch hub, sg1, sg2 and services link up
```

`setup.sh` creates `./secrets/` with the services link password, cloak keys, TLS certificates (and their fingerprints) and your `/oper` password. It prints the `/oper` password at the end. Keep that folder private, and copy it to any other machine that runs a leaf.

### Network settings (`.env`)

Everything that names the network is in **`.env`**, and nothing in the `.conf` files needs editing. **`.env.example`** lists every setting at its default: copy it to `.env` for a new network or another machine (`setup.sh` does this when `.env` is missing). `scripts/check-env.sh` (run on every pull request) checks that both list the same settings, so add a new setting to both.

| Setting | Default | Used for |
| --- | --- | --- |
| `NETWORK_NAME` | `GalaxyNet` | Network name everywhere: IRC, services, e-mails |
| `NETWORK_DOMAIN` | `galaxynet.cc` | The base for every default below |
| `NETWORK_LOCATION` | `Singapore` | Server descriptions, /ADMIN |
| `HUBS`, `LEAVES` | `hub`, `sg1,sg2` | Server ids: hubs (priority order) and leaves |
| `SERVER_<ID>_NAME`, `_ADDRESS`, `_REGION` | `<id>.` + domain, `<id>`, none | Per server: name, how to reach it, region ([server owners guide](docs/SERVER-OWNERS.md)) |
| `SERVICES_HUBS` | all hubs | Hubs services may link to, in order |
| `LINK_*` | | Automatic linking and optimisation ([OPERS.md](OPERS.md#linking-hubs-leaves-and-linkd)) |
| `NICK_EXPIRE`, `EXPIRE_CHECK_INTERVAL` | `90d`, `30m` | A nick is removed when nobody has logged in to it for this long (`NS PERM` keeps one forever) |
| `SERVERPOLICY_*` | | Flood/bot detection and server policy timers ([OPERS.md](OPERS.md#server-policy-which-servers-may-join)) |
| `SERVICES_NAME` | `services.` + domain | Services server: `/msg NS@<this> AUTH …` |
| `IRC_HOSTNAME` | `irc.` + domain | The address users connect to |
| `HELP_CHANNEL`, `ABUSE_CHANNEL`, `OPER_CHANNEL` | `#Cservice`, `#Outerlimits`, `#opers` | Help channel, e-mail texts, oper auto-join |
| `ADMIN_EMAIL`, `CLOAK_PREFIX`, `SERVICE_HOST` | `admin@` + domain, network name, domain | /ADMIN, hidden hosts, `NS!nickserv@<this>` |
| `MAIL_FROM`, `CSERVICE_EMAIL`, `WEBSITE_URL`, `GUIDELINES_URL`, `BOTFLAG_URL` | `pulsar@`, `cservice@`, `www.`, `http://cservice.` + domain… | The e-mail templates |

Leave a setting empty to use its default. After a change, run `./scripts/reload.sh`: it applies the topology, opers and names to the running servers and services without a restart. Ports and `LINK_*` settings need `docker compose up -d` (which recreates the containers). Passwords and keys don't depend on any of these names, so you don't need to run `setup.sh` again.

How it works: the UnrealIRCd configs read the values with `@define $NAME environment("NAME")`. The Anope configs contain `{{NAME}}` placeholders, which `scripts/render-conf.sh` fills in when the container starts. Defaults for empty values come from `scripts/network-defaults.sh`. Don't use double quotes inside a value.

### TLS certificates

Every server has a certificate (`secrets/tls/<id>.cert.pem` + `.key.pem`). Each one carries **SANs** (subject alternative names): the server's own name, and for leaves also `IRC_HOSTNAME`, so users can connect to `irc.<domain>` on any leaf. Choose how certificates are made with `CERT_MODE` in `.env` **before** running `setup.sh`:

| `CERT_MODE` | Who signs | What users see on port 6697 |
| --- | --- | --- |
| `selfsigned` (default) | each server itself | a certificate warning |
| `ca` | **your network CA** in `secrets/ca/`, created by `setup.sh`. Or put your own trusted, company or intermediate CA's `ca.crt` + `ca.key` (+ `chain.pem`) there first | no warning once they trust `secrets/ca/ca.crt` (or none at all if your CA is already trusted) |
| `acme` | **Let's Encrypt** (or another ACME CA), fetched and renewed by `scripts/letsencrypt.sh` with DNS-01. Each server keeps its own key. See the [Let's Encrypt guide](docs/LETSENCRYPT.md) | no warning |
| `external` | a public CA (a commercial CA…). You put its files in `secrets/tls/` | no warning |

More settings: `CERT_WILDCARD=yes` adds `*.<domain>` to every certificate, `CERT_EXTRA_SANS` adds names or IPs, `CERT_KEY_TYPE` is `ec` or `rsa`, and `CERT_DAYS` and `CA_DAYS` set how long certificates last.

Issuing more certificates with the same CA, for a new leaf or any host on your domain:

```sh
./scripts/issue-cert.sh sg3                                   # leaf 3: LEAF3_NAME (sg3.<domain>) + irc.<domain>
./scripts/issue-cert.sh webchat webchat.galaxynet.cc 203.0.113.7   # any host, extra SANs
./scripts/issue-cert.sh sg1 && docker compose up -d --force-recreate sg1   # renew
```

Servers recognise each other by their key's fingerprint (`spkifp`), not by who signed the certificate. `issue-cert.sh` keeps the existing key when it renews, so the fingerprint stays the same and nothing else needs changing. It writes `HUB_SPKIFP` / `SG<n>_SPKIFP` to `secrets/galaxynet.env` for you. Use `--new-key` to replace a key, then restart the hub too.

Do **not** copy one wildcard certificate and key to every server: every server would then have the same fingerprint, and the hubs could not tell them apart. `CERT_MODE=acme` gives each server its own certificate for its own key.

With `CERT_MODE=external`, put each server's certificate (with its intermediate chain) and key in `secrets/tls/` as `hub`, `sg1`, `sg2`… `.cert.pem` / `.key.pem`. Then run `./scripts/cert-fingerprints.sh` and `docker compose up -d`. When you renew, keep the same key (certbot: `--reuse-key`), or run `cert-fingerprints.sh` again and restart everything.

`ca.crt` is safe to hand out: it lets mIRC or Windows trust your network. **Never share `ca.key`**: anyone with it can issue certificates for your domain.

### Connect with mIRC

`/server irc.galaxynet.cc +6697` (the `+` turns SSL on), or `6667` without SSL. On the Docker host itself, port `6667` is leaf 1 and `6668` is leaf 2. The hub cannot be connected to.

For `irc.<domain>` to spread users over the leaves, give it one DNS A record per leaf (round-robin), plus a name for each leaf (`sg1.<domain>`, …). If every leaf has its own public IP, bind each one to its IP with `LEAF<n>_PORT` / `LEAF<n>_TLS_PORT` in `.env`, so all of them use the standard ports 6667 and 6697.

### First steps as the admin

```
/nick kyros
/msg NS REGISTER kyros@yourisp.com.sg     <- NS replies with your password
/msg NS@services.galaxynet.cc AUTH kyros <password>
/oper admin <password printed by setup.sh>
```

UnrealIRCd only accepts `/oper` on an **SSL connection** (port 6697 or 6698). Plain port 6667 is fine for everything else. **[OPERS.md](OPERS.md)** is the oper guide. Give other people their own logins instead of the break-glass `/oper admin`:

```sh
./scripts/oper.sh add alice netadmin          # network admin (prints her password once)
./scripts/oper.sh add bob hubadmin hub        # hub admin of "hub"
./scripts/oper.sh add carol serveradmin sg1   # admin of leaf sg1 only
```

You are now Services Root. Users apply for channels through NOVA, and you handle the applications:

```
/msg NOVA LIST
/msg NOVA APPROVE #mychan          (or: REJECT #mychan reason...)
/msg NOVA FORCEREGISTER #chan1 #chan2 somenick   (network admins: no application or supporters)
```

When an application is approved, Q joins the channel and the applicant becomes its owner at level 500.

Tip for mIRC: under *Options → Connect → Perform*, add `/msg NS@services.galaxynet.cc AUTH yournick yourpassword`.

### E-mail (optional)

As on the old network, services can send these e-mails from `pulsar@galaxynet.cc`:

* `NS REGISTER`: **"Your AUTH password"** and **"Welcome to GalaxyNet!"**
* `NOVA APPROVE`: **"Channel registration for #chan has been completed"**, the letter to the new owner with the *Cservice Quick Start Guide for New Channel Owners* enclosed

The texts are in `anope/conf/galaxynet.conf` (`auth_message`, `welcome_message`, `chanreg_message`). Set `MAIL_MODE` in `secrets/galaxynet.env`, then run `docker compose up -d`:

| `MAIL_MODE` | What happens |
| --- | --- |
| `off` (default) | No mail. NS shows the password on IRC |
| `file` | Mails are saved in the services container under `/opt/anope/data/outbox/` (handy to check the texts) |
| `smtp` | Mails are sent through `SMTP_HOST` / `SMTP_PORT` / `SMTP_USER` / `SMTP_PASSWORD` (Gmail, SendGrid, your ISP, ...) |

Set `MAIL_FROM` in `.env` to an address on a domain you control, or receiving servers will likely mark the mail as spam.

#### Testing mail with the bundled Mailpit inbox

[Mailpit](https://mailpit.axllent.org) is a local SMTP server that **catches** every mail services send and shows it in a web inbox: nothing reaches real people, and no account is needed. It is in `docker-compose.yml` under the `mail` profile.

```sh
# secrets/galaxynet.env
MAIL_MODE=smtp
SMTP_HOST=mailpit
SMTP_PORT=1025
SMTP_TLS=off
SMTP_USER=
SMTP_PASSWORD=
```

```sh
docker compose --profile mail up -d mailpit
docker compose up -d services
# register a nick on IRC, then open http://127.0.0.1:8025 (MAILPIT_UI_PORT in .env)
```

`./test/mail_test.sh` does this for you, without touching your settings: it starts Mailpit, points services at it, registers a nick, reads the password out of the received mail, logs in with it, and checks that memos are forwarded by mail. Your own mail settings are back when it ends.

#### Sending real mail

For mail that reaches real inboxes, use an SMTP relay with a free plan, for example:

| Provider | Free plan (check their site, it changes) |
| --- | --- |
| Resend | 3,000 mails a month, at most 100 a day |
| Brevo | 300 mails a day; SMS check and authorised IP addresses before SMTP works |
| SMTP2GO | 1,000 mails a month, at most 200 a day; SMS check at sign-up |
| Your ISP's or Google Workspace's SMTP | depends on the account |

`./scripts/mail.sh setup resend --apply` (or `brevo`, `smtp2go`, `custom`) writes these settings for you, asking for the key without showing it, or taking it after the provider (`setup resend re_... --apply`); `./scripts/mail.sh test you@example.com` checks them. By hand: Create an account, verify the domain of `MAIL_FROM` (the provider gives you SPF and DKIM DNS records), create an SMTP login, and copy the host, port (usually 587), login and key from the provider's SMTP settings page into `SMTP_HOST`, `SMTP_PORT`, `SMTP_USER` and `SMTP_PASSWORD`, with `SMTP_TLS=on`. Then `docker compose up -d services` and register a test nick with your own address.

For galaxynet.cc, the [deployment guide](docs/DEPLOYMENT.md#mail-with-resend-and-porkbun) walks through Resend (sending, with DKIM and DMARC) and Porkbun's free forwarding (receiving), with the DNS records and checks.

### Smoke test

The tests run on the example network in `.env.example` (hub, sg1, sg2), on a test machine, never on your live one:

```sh
export GALAXYNET_ENV=.env.example
./setup.sh admin && ./scripts/compose-servers.sh && docker compose up -d --build
docker compose --profile test run --rm test
```

This runs two suites against sg1 and sg2:

* `smoke_test.py` (66 checks), including that the hub refuses clients: the normal flow of NS register and AUTH, NOVA apply and approve, Q levels, OPME, AOP, bans, MS and NS REMOVE.
* `edge_test.py` (175 checks): what each Q level may *not* do, bad NOVA applications (duplicate, unregistered or own-nick supporters, CHANSUP OFF), CANCEL and REJECT, INVITE, KEY, KICKBAN and UNBAN, every CLEAR command, DEOPNU, AVOICE, the SET settings (CHANINFO, DEFMODE, DEFTOPIC, NOOP, STRICTMODE, STRICTOPS, STRICTTOPIC), STATUS, CHANNOTELVL, HELP SET and HELP COMMANDS, channel notes, NS PASS and UNREGISTER, a refused REGISTER, and chat across leaves. Run the tests with `MAIL_MODE=off`, because they read the password from NS's reply on IRC. Run them **before** you register your own nick: the test registers the `setup.sh` nick itself. If you already registered it, put its password in `OPER_NICK_PASS=` in `secrets/galaxynet.env`. The test leaves its test nicks in the services database.

### Services failover

By default one services process keeps its data in a file (`SERVICES_DB=flatfile`). With a shared database, a second process (the `services2` container) stands by and takes over within about 30 seconds when the first one stops, with every nick, channel and memo. Only one runs at a time: they share a lease in the database, renewed every 5 seconds. Whichever runs links as its own name and shows the other name behind it, so NS stays on `services.<domain>` and MS on `services2.<domain>` either way.

| Setting | Meaning | Default |
| --- | --- | --- |
| `SERVICES_DB` | `flatfile`, `mysql` (MySQL or MariaDB) or `pgsql` (PostgreSQL) | `flatfile` |
| `COMPOSE_PROFILES` | `failover` starts `services2`; `db` runs the bundled database | none |
| `DB_HOST`, `DB_PORT`, `DB_NAME`, `DB_USER` | The database server; `DB_PASSWORD` goes in `secrets/galaxynet.env` | `db`, 3306 or 5432, `anope`, `anope` |
| `SERVICES_PREFERRED` | The process that runs when both are up | `services` |
| `SERVICES_FAILBACK` | `yes`: the preferred one takes over again when it returns | `yes` |
| `SERVICES_LEASE_TTL` | Seconds without a renewal before the other one takes over | `20` |

1. **Add a database password** to `secrets/galaxynet.env` (new installs get one from `setup.sh`): `echo "DB_PASSWORD=$(openssl rand -hex 16)" >> secrets/galaxynet.env`
2. **Choose the database** in `.env`: `SERVICES_DB=mysql` or `SERVICES_DB=pgsql`, then `./scripts/compose-servers.sh --services both --db` (both on this machine; services2 on another one: see the [server owners guide](docs/SERVER-OWNERS.md#services2-on-another-machine)). To use your own MySQL, MariaDB or PostgreSQL server instead of the bundled one, use `--no-db`, set `DB_HOST`, and create the database and user there.
3. **Start it:** `docker compose up -d --build`. The first time, `services` copies its existing data file into the database; `services2` waits until that is done.

The bundled database is built from Ubuntu like the other images (`db/`), MariaDB or PostgreSQL by `SERVICES_DB`, with its files in the `services-db` volume. For no single point at all, run the database as a three-node **cluster** (PostgreSQL with Patroni and etcd, or MariaDB Galera) behind `dbproxy`: `./scripts/db-cluster.sh init`, then see the deployment guide's [Database cluster](docs/DEPLOYMENT.md#database-cluster). Two machines can run a primary and a live copy, which takes over with one command and grows to three nodes later ([Two machines](docs/DEPLOYMENT.md#two-machines-a-primary-and-a-live-copy)). For `services2` on another machine, see the [server owners guide](docs/SERVER-OWNERS.md#services2-on-another-machine).

### Linking and policy tests

```sh
set -a; . ./.env; . secrets/galaxynet.env; set +a
docker compose run --rm --entrypoint python3 test /test/link_test.py \
  --oper-pass "$OPER_PASSWORD" --leaf1-pass "$SERVER_SG1_ADMIN_PASSWORD" --services-root "$OPER_NICK:<its NS password>"
./test/multihub_test.sh     # adds a second hub and a third leaf for the test, needs ./setup.sh first
./test/policy_test.sh       # OS SERVER; starts services with an EMPTY database
./test/letsencrypt_test.sh  # Let's Encrypt certificates against Pebble (puts the old ones back)
./test/perm_test.sh         # nick expiry (2-minute test timer) and NS PERM; EMPTY services database too
./test/mail_test.sh         # mail through the bundled Mailpit inbox
./test/commands_test.sh     # every Q, NS, MS and NOVA command, with screenshots (below)
./test/failover_test.sh mysql   # services2 takes over and hands back (also: pgsql); a test network
./test/dbcluster_test.sh pgsql  # a 3-node database cluster loses the node that takes writes (also: mysql)
./test/cservice_test.sh         # LOSTPASS, EMAIL, CHANGENICK, BOTFLAG, NOVA's 14 days, TRANSFER, SPAM, TRAINING
```

### Every command, recorded

`./test/commands_test.sh` sends every command in the [command reference](#command-reference) as the right person (a user, a channel owner, someone with too little access, or a network admin) and checks each reply. It writes what services answered to `web/src/data/replies.json`; the website's services page shows those replies, and `cd web && npm run shots` draws one screenshot per command into `docs/screenshots/` (see [docs/SCREENSHOTS.md](docs/SCREENSHOTS.md)).

`multihub_test.sh` and `policy_test.sh` replace the running stack with their own layout, so use a test machine.

## Website

`web/` is the network's website, built with [Astro](https://astro.build) and TypeScript: the connect steps, every services command (searchable), the channel owners guide, the user guidelines and the bot flag request. It reads the network's name, domain, servers and channels from `.env`, so it changes with the network. The mails services send link to its guidelines and bot flag pages (`GUIDELINES_URL`, `BOTFLAG_URL`, based on `WEBSITE_URL`).

| Where | How |
| --- | --- |
| On your computer | `cd web && npm install && npm run dev`, then http://localhost:4321 (Node 22.23 or newer) |
| GitHub Pages | Settings > Pages > Source: **GitHub Actions**. `.github/workflows/pages.yml` builds and publishes it on every push to `main` that changes `web/` or `.env`, at `https://<owner>.github.io/<repo>/`. Set `WEBSITE_URL` to that address without `https://` |
| Your own web server | `docker compose --profile web up -d --build web` serves it on `WEB_PORT` (127.0.0.1:8080) for a reverse proxy at `www.<domain>`; or `cd web && npm run build` and copy `web/dist/` to any web server |
| Your own domain on GitHub Pages | `SITE_URL=https://www.galaxynet.cc` in `.env`, then verify the domain, set it under Settings > Pages and add the DNS records, in the order in [the deployment guide](docs/DEPLOYMENT.md#the-website-on-your-own-domain-github-pages). The workflow builds for wherever Pages serves the site, and warns until the custom domain is active |

The **Guides** section (`/guides/`) publishes the project's own documents from the repository, one copy each: the user, channel owners, server owners and oper guides for everyone, and the operations runbooks (architecture, deployment, maintenance, Let's Encrypt) encrypted for the admins. Links to other files of the project become plain text, so the site never points at the source. See [MAINTENANCE.md](docs/MAINTENANCE.md#protected-guides-and-invites).

The design is dark (near-black, cream, one ember accent), with one nod to each of the original sites: numbered service tiles for Cservice, slanted tabs for the helpers, a star band for GalaxySchool and a vertical issue tab for the Gazette. It meets 4.5:1 contrast, 44px targets, visible keyboard focus and reduced motion; its design decisions are recorded at the top of `web/src/styles/site.css`. Headings use Boska from Fontshare; Geist is bundled with the site.

| Section | Pages | Settings |
| --- | --- | --- |
| Network | History, servers by region, policy, committees, operators, support | `LEAVES`, `HUBS`, `SERVER_<ID>_REGION` |
| Cservice | Six numbered services, your channel, helpers, bot flags, guidelines | `HELPERS_RECRUITING` |
| Spam-Com | What counts as spam, reporting, channel penalties, questions | `SPAM_CHANNEL` |
| School | Lessons in `web/src/content/lessons/`, the next class in `web/src/data/school.ts` | `SCHOOL_CHANNEL` |
| Gazette | One Markdown file per issue in `web/src/content/gazette/`, with an archive | |
| Services | Every command with services' real replies, from `web/src/data/replies.json` | |

Team names go in `web/src/data/staff.ts`; an empty team shows open seats.

### Web chat

`webchat/` is a web chat for people without an IRC client: The Lounge in public mode, at `WEBCHAT_HOST` (`chat.galaxynet.cc`). Browsers cannot open IRC connections, so it is a gateway: the browser talks to it over HTTPS, and it connects each user to `irc.<domain>` with SSL on 6697, where the round-robin DNS picks the leaf. The server, port and SSL are locked, and nothing is stored. The leaves take its users through WEBIRC, so each shows with their own (cloaked) address. When `WEBCHAT_HOST` is set, the website shows **Chat in your browser**.

```sh
./scripts/letsencrypt.sh issue webchat chat.galaxynet.cc    # its certificate, once
./scripts/compose-servers.sh --webchat                      # on every machine that serves it
docker compose up -d --build webchat
```

Run it on two machines with `chat` pointing to both, so it survives one being down. Settings and steps: [Web chat](docs/DEPLOYMENT.md#web-chat).

### Branding

The site's look and words come from the **Website branding** section of `.env`, like the rest of the network. Leave a value empty for the default.

| Setting | Changes | Default |
| --- | --- | --- |
| `SITE_NAME` | The name in the menu bar and page titles | `NETWORK_NAME` |
| `SITE_LOGO` | An image instead of the name: a file in `web/public/` (`/logo.svg`) or a full URL | none |
| `SITE_FAVICON` | The tab icon | `/favicon.svg` |
| `SITE_TAGLINE`, `SITE_LEAD` | The home page headline and the line under it | "Singapore’s IRC network, back online." |
| `SITE_DESCRIPTION` | The home page description for search engines and link previews | built from `IRC_HOSTNAME` |
| `SITE_ACCENT` | The accent colour (`#rrggbb`) of buttons, links and marks; button text turns dark or light by itself | ember orange |
| `SITE_HEADING_FONT`, `SITE_HEADING_FONT_CSS` | The heading font and the stylesheet that loads it; `none` uses the system serif | Boska (Fontshare) |
| `SITE_FOOTER_NOTE` | The small print on every page | "A community revival of …" |

The build warns when the accent has less than 4.5:1 contrast on the page. Rebuild the site after a change (GitHub Pages rebuilds when `.env` changes on `main`).

## Verification

* Both Docker images were built and the full stack (hub, sg1, sg2, services) was run with `docker compose`. All 204 checks in the two test suites passed.
* Restarting the stack keeps its data (nicks, channels, levels). Tested by restarting a leaf (a netsplit), the hub (leaves and services link back by themselves), services, and a full `docker compose down` and `up`.
* A fake `sg2` with a different certificate is refused by the hub (`spkifp mismatch`).
* Linking (`link_test.py`, 19 checks): network admins link and unlink from either side, server admins only their own leaf and only to a hub, services unlink and relink, `OS JUPE`, and accounts surviving a services unlink.
* Two hubs and three leaves (`multihub_test.sh`, 15 checks): leaves pick a hub by region, then by ping; failover when the core hub goes down, services included; everything moves back when it returns; emergency leaf-to-leaf links by a network admin only (a server admin is refused), undone by linkd once the hubs are back; hub admin scope, helper rights, WALLOPS from a helper; turning a leaf into a hub with `reload.sh`, without restarts.
* Services failover (`failover_test.sh`, 29 checks, on MariaDB and on PostgreSQL): the old data file is imported, MS and NOVA sit on services2 and NS and Q on services, services2 takes over 19 to 24 seconds after services stops with the same nicks and memos, and services takes back over when it returns. Every services command also passed with the data on PostgreSQL.
* Cservice by services (`cservice_test.sh`, 148 checks, reading the codes from services' mails): LOSTPASS (a code to the registered address only, one per 10 minutes, once only, then a new password), EMAIL (free mail refused, the code to the new address, the old one told, MS EMAIL the same), the removed shortcuts `MS SETMAIL` and `NS SET PASSWORD`, CHANGENICK (ownership, level 500, AOP and password moved, the old nick released), BOTFLAG (the bot registered with the owner's address, one per person, staff approval, `[BOT]` in INFO and the bot mode on login, removal), and NOVA's 14-day wait after a rejection for anyone; TRANSFER (refused while the channel is too new, before the new owner has 499, and to anyone but the owner; accept, cancel, a rejection with its reason, then approval: the new owner at 500 and the old one kept at 499); and SPAM by a Spam-Com oper (refused to users; WARN by memo and notice, NOOP that the owner can't turn off, SUSPEND, the record and LIST, LIFT giving the owner the setting back; network admins too); and TRAINING (opers only, trainees refused; ADD by staff only, with an oper as mentor; both told; the mentor's notes; PROBATION, then PASS told to the mentor but not the trainee; LIST, LIST ALL, DEL).
* Database clusters (`dbcluster_test.sh`, on PostgreSQL with Patroni and on MariaDB Galera): three nodes and dbproxy; the node taking writes was killed while services ran, the cluster promoted another (db3 to db2 on PostgreSQL, db1 to db2 on Galera), services carried on and saved everything again, services2 then took over from the cluster with every nick and memo, and the dead node rejoined and caught up.
* Replication across machines (`dbreplica_test.sh`, Toronto, Utah and a third machine simulated on one host): the single database copied into the cluster; Utah's dbproxy reaching Toronto's primary; Toronto stopped and Utah taking over by command; Toronto back, waiting instead of starting a second primary, then rejoining with every write; back home (Toronto taking over again with nothing lost, Utah following, and Toronto taking writes with Utah down); a third node added, then its primary killed and another node taking over by itself.
* A witness (`dbwitness_test.sh`, Toronto, Utah and the witness simulated on one host): added to a running two-node cluster; Toronto's node killed and Utah taking over by itself, Toronto back as a replica by itself; the primary cut off from the other two machines stopping, never two primaries; the witness down without harm.
* The web chat (`webchat_test.sh`): started with `--webchat`, WEBIRC on both leaves and not the hub, then a real browser connecting through it to a leaf with SSL, shown with its own address, and messages both ways; a new certificate restarting it.
* The firewall (`firewall_test.sh`): the rules `firewall.sh` writes (an ACCEPT per machine, then a DROP), the saved addresses and the boot's use of them, a name that does not resolve and an empty `.env` refused, the MariaDB ports, and `off`.
* Every services command (`commands_test.sh`, 143 checks, twins included): each Q, NS, MS and NOVA command in the reference, as a user, a channel owner, someone with too little access and a network admin. It found three faults, now fixed: `NS PASS` ignored the old password, network and hub admins were refused `NOVA LIST`, `APPROVE` and `REJECT` (only Services Root could use them), and `Q CLEARMODES` answered nothing.
* Nick expiry (`perm_test.sh`, 54 checks): with a 2-minute test expiry, a nick nobody logged in to was removed, while an approved nick, a nick added by a network admin and a nick that stayed logged in were kept; applying, cancelling, rejecting with a reason and approving, with memos to the user; hub admins and ordinary users refused.
* Server policy (`policy_test.sh`, 63 checks): deny and allow lists, OPEN and ALLOWLIST modes, a deny beating an allow, wildcards and lists, expiry, REQUIREOPER, automatic flood denial, and the lists surviving a services restart. Trials: a server on trial links in ALLOWLIST mode, splits off without one of its opers and links again with one, falls back to the allow list when the trial runs out, and PASS and FAIL move it to the allow or deny list.
* Let's Encrypt (`letsencrypt_test.sh`, 55 checks, against Pebble with DNS-01): the leaves get certificates for their own keys (no key file changes, no fingerprint changes), reload them without a restart and still link with them (server-only certificates, as Let's Encrypt's are now); renewal only when due, including 6-day certificates and a changed CA; wildcard and extra names, with IP addresses and private names left out; other hosts; shared and unsuitable keys refused; a failed validation that leaves the certificate in use alone and backs off; a new key updating the pinned fingerprint and relinking; revocation; the reload guard, the lock and private credentials.
* All three certificate modes were tested on the full stack:
  * Self-signed.
  * A network CA, checked by a client that verifies the full chain and the hostname against `ca.crt` on `irc.<domain>`, a leaf's name and the hub. A wrong hostname was rejected.
  * An imported intermediate CA, with the chain sent by the server and only the root trusted by the client.
  * External certificates with a chain.
  * Renewing a certificate with the same key kept the links up.
* The build test used UnrealIRCd 6.2.8 and Anope 2.0.21 source code copied in locally, because the test machine could not download from unrealircd.org. Your first `--build` downloads them from the default URLs in the Dockerfiles.
* Registration and channel-registration mail was tested in `file` mode and in `smtp` mode against a test SMTP server. It was not tested with a real mail provider.

## Command reference

### NS – Nickname Services
| Command | What it does |
| --- | --- |
| `REGISTER <email>` | Registers your current nick. The password is **generated** and e-mailed to you, followed by a welcome mail. It is shown on IRC if mail is off. Free mail (Yahoo, Hotmail, Gmail…) is refused, as GalaxyNet did. |
| `AUTH <nick> <password>` | Logs you in. Send it to `NS@services.galaxynet.cc` |
| `INFO <nick>` / `WHOIS <nick>` | Shows registration info |
| `WHOAMI` | Shows your own record |
| `PASS <old> <new>` | Changes your password (the old one is checked first) |
| `REMOVE <nick> <password>` | Takes your nick back from whoever is using it |
| `UNREGISTER` | Drops your registration |
| `PERM APPLY <reason>` · `PERM STATUS` · `PERM CANCEL` | A nick is removed after `NICK_EXPIRE` (90 days) without anyone logging in to it. Apply for it to never expire; network admins decide case by case. `STATUS` shows when your nicks expire |
| `PERM LIST` · `APPROVE <nick> [note]` · `REJECT <nick> <reason>` · `ADD <nick> [reason]` · `DEL <nick> [reason]` | Network admins: applications, and nicks that never expire |
| `LOSTPASS <nick>` · `LOSTPASS <nick> <code>` | Lost password: a code goes to the nick's registered address (not shown to the asker); the code, within an hour, gives a new password. One code per 10 minutes |
| `EMAIL <address>` · `EMAIL CONFIRM <code>` | Moves your nick to a new address: a code goes to the new one, and the old one is told. Free mail is refused. `MS EMAIL` does the same |
| `CHANGENICK` | From a new, unregistered nick, while logged in: your registration and every channel access (owner, levels, AOP) move to it, and the old nick is released |
| `BOTFLAG APPLY <bot> <what it does>` · `STATUS` · `CANCEL` | A bot flag: register the bot's nick with your own address, then apply. One bot per person. A flagged bot shows `[BOT]` in `NS INFO` and gets the bot mode (+B) when it logs in |
| `BOTFLAG LIST` · `APPROVE <bot> [note]` · `REJECT <bot> <reason>` · `DEL <bot> [reason]` | Cservice staff (hub and network admins): bot flag applications and flagged bots; the owner gets a memo |
| `VERSION` | Shows the services version (Pulsar v2.5) |

### Q – Channel Services (you need at least the listed level)
| Level | Commands |
| --- | --- |
| 000 | `CHANINFO` `ACCESS` `CHANSUP ON/OFF` `GACCESS` `REMOVEME` `WHOIS` `VERSION` |
| 050 | `VOICEME` `DEVOICEME` `INVITE` `KEY` |
| 100 | `OPME [#chan]` (with no channel: every channel you have access on) `DEOPME` `VOICE` `DEVOICE` `CHTOPIC` |
| 150 | `OP` `DEOP` |
| 200 | `BAN` `BANS` `KICK` `KICKBAN` `UNBAN` |
| 300 | `PBAN` `PBANS` `UNPBAN` (permanent bans) |
| 350 | `CLEAR` `CLEARBANS` `CLEARMODES` `CLEAROPS` `CLEARVOICE` |
| 400 | `AOP` / `AVOICE <#chan> <nick> ON/OFF` `DEOPNU` `STATUS` |
| 450 | `ADD` `CHLV` `REMOVE` `LIST` `CHECK` `SET` (see below) |
| 499 | `CYCLE` `CHANNOTELVL <#chan> <level>` (at least 100) |
| 500 | `CLEARLIST` `CLEARPBANS` `FORGET` `RESET` `TRANSFER` (owner) |

To change which level a command needs, edit the `privilege` blocks in `anope/conf/chanserv.conf`. This changes the defaults for new channels.

#### Channel transfers and Spam-Com

| Command | What it does |
| --- | --- |
| `TRANSFER <#chan> <nick>` | The owner hands the channel on. The channel must have been registered for `TRANSFER_MIN_AGE` (60 days), and the new owner must already have `TRANSFER_LEVEL` (499). The new owner gets a memo |
| `TRANSFER <#chan> ACCEPT` · `CANCEL` · `STATUS` | The new owner accepts; either of them can cancel or check until staff decide |
| `TRANSFER LIST` · `TRANSFER <#chan> APPROVE` · `REJECT <reason>` | Cservice staff (hub and network admins): on approval the new owner gets 500 and the old owner keeps 499; both get a memo either way |
| `SPAM <#chan> WARN <reason>` | Spam-Com: warns the owner by memo and notice |
| `SPAM <#chan> NOOP <reason>` | Spam-Com: Q gives no ops there and removes the ops there are. The owner can't turn it off with `SET NOOP` |
| `SPAM <#chan> SUSPEND <reason>` · `LIFT [reason]` | Spam-Com: suspends the channel; `LIFT` undoes NOOP and SUSPEND |
| `SPAM <#chan>` · `SPAM LIST` | Spam-Com: a channel's record (the last 20 actions), and every channel Spam-Com acted on |

Spam-Com is an oper role (`./scripts/oper.sh add <nick> spamcom`): a helper who can also use `Q SPAM`. Hub and network admins can use it too.

#### `/msg Q SET <#chan> <setting> [value]` (level 450)

| Setting | What it does |
| --- | --- |
| `CHANINFO <text>` | Channel description, shown by `CHANINFO` |
| `DEFMODE <+modes>` | Default modes. A new channel starts with `+tn` |
| `DEFTOPIC <topic>` | Default topic. With `STRICTTOPIC ON` it stays the same all the time |
| `NOOP ON/OFF` | Nobody may be opped. Q removes every op. When Spam-Com set it, only Spam-Com can lift it |
| `STRICTMODE ON/OFF` | Q enforces DEFMODE (default ON) |
| `STRICTOPS ON/OFF` | Only users on Q's list can be opped. Anyone else who is opped gets deopped at once |
| `STRICTTOPIC ON/OFF` | Lock the topic to DEFTOPIC |
| `CHANNOTELVL <level>` | Who may send channel notes (499 level, at least 100) |
| `NOCHANNOTES ON/OFF` | Turn channel notes off and on |

`/msg Q STATUS #chan` shows all of these. `/msg Q HELP SET` and `/msg Q HELP SET <setting>` explain each one, and `/msg Q HELP COMMANDS` lists every command.

### MS – Memo Services
`NOTE <nick|#chan> <text>` · `LIST` · `READ <n>` · `ERASE <n>` · `EMAIL <addr>` (as `NS EMAIL`: confirmed by mail) · `SET SHOWEMAIL ON/OFF` · `SET EMAILFWD ON/OFF` · `VERSION`

A channel note (`NOTE #chan …`) needs level 100 on that channel by default. The owner changes this with `/msg Q SET #chan CHANNOTELVL <level>`, or turns channel notes off with `SET #chan NOCHANNOTES ON`.

### NOVA – Channel registration
`REGISTER <#chan> <6 supporter nicks>` · `STATUS` · `CANCEL`. Staff also have `LIST`, `APPROVE <#chan>` and `REJECT <#chan> [reason]`. Network admins can skip the application: `FORCEREGISTER <#chan> [#chan ...] <rnick>` registers the channels to that registered nick at once, with no supporters, whatever applications are pending or were rejected. The owner gets a memo and the registration mail, and a pending application for one of the channels is closed, with a memo to its applicant. Supporters must be registered with NS. They get a memo when someone names them, and they can opt out with `/msg Q CHANSUP OFF`. A rejected channel may be applied for again after 14 days (`nova_reapply_wait` in `galaxynet.conf`), by anyone; `STATUS` tells the applicant why it was rejected and from when.

### OS – for opers: helper training and trial links
| Command | What it does |
| --- | --- |
| `TRAINING ADD <trainee> <mentor> [+period]` | Cservice staff (hub and network admins): starts helper training with a mentor, who must be an oper, for 14 days (`training_period`). Both get a memo |
| `TRAINING NOTE <trainee> <text>` · `INFO <trainee>` · `LIST [ALL]` | The mentor or staff add notes; any oper reads the records. Trainees can't see them |
| `TRAINING RESULT <trainee> PASS\|FAIL\|PROBATION [note]` · `DEL <trainee>` | Staff: the result goes to the mentor, not the trainee. PROBATION adds 14 days (`training_probation`); after PASS, `./scripts/oper.sh add <nick> helper` |
| `SERVER TRIAL [+period] <server> [note]` | Network admins: a new server on trial for `SERVERPOLICY_TRIAL_PERIOD` (30 days). It may link in ALLOWLIST mode, only while one of its own opers is online, and flooding denies it at once |
| `SERVER TRIAL PASS <server> [note]` · `TRIAL FAIL <server> <reason>` | Ends the trial: the allow list, or the deny list. A trial that runs out with no decision is dropped, and the opers are told |

The rest of `OS SERVER` (deny and allow lists) is in the [oper guide](OPERS.md).

## Where this differs from the original

* The original code is gone, so behaviour is rebuilt from the command reference, not from the real Pulsar source.
* GalaxyNet ran a modified Undernet **ircu**; the revival runs UnrealIRCd 6, because Anope 2.0 cannot link to ircu (P10). The [roadmap](ROADMAP.md#ircd-compatibility) tracks which other IRCds could work.
* `UNBAN <#chan> <nick>` removes bans matching that user. To remove a mask, use `CLEARBANS`.
* `SET … ALLOWCHANSPAM` is not implemented.
* `RESET` resets the channel's level table only.
* Auto-op by level is given to the owner only (level 500). Everyone else gets auto-op through `AOP … ON`.
* Users cannot register channels directly. Everything goes through NOVA, as on GalaxyNet. Staff create channels by approving an application, and network admins also with `NOVA FORCEREGISTER`, which needs no application or supporters (the revival's own addition).

## Adding servers

See the **[server owners guide](docs/SERVER-OWNERS.md)**: a server on this machine, a server or hub on another machine running the same Docker setup, turning a leaf into a hub, what to share with another server's owner, and the firewall. In short, for a third leaf here:

```sh
# .env: LEAVES=sg1,sg2,sg3 ; then
./scripts/issue-cert.sh sg3
./scripts/compose-servers.sh                  # its container (docker-compose.override.yml)
docker compose up -d --remove-orphans && ./scripts/reload.sh
```

## Running without Docker

`scripts/install-native.sh` builds UnrealIRCd or Anope from source into `/opt`, exactly as the Docker images do, and adds systemd units that generate the same configs from `.env` and `secrets/`:

```sh
sudo ./scripts/install-native.sh ircd && sudo systemctl enable --now galaxynet-ircd@sg1
sudo ./scripts/install-native.sh services && sudo systemctl enable --now galaxynet-services@services
```

The [deployment guide](docs/DEPLOYMENT.md#quick-start-without-docker) has the details, and the database for failover.

## Repository layout

| Path | Purpose |
| --- | --- |
| `.env` | Network name, domain, servers (HUBS / LEAVES / SERVER_*), linking, policy, e-mail |
| `setup.sh` | Secrets generator (run once) |
| `docker-compose.yml` | Hub + sg1 + sg2 + services (+ services2, the database, dbproxy, web chat, test, mail and website) |
| `scripts/topology.sh` | The servers from .env (ids, names, addresses, regions, SIDs) |
| `scripts/gen-unreal-topology.sh` | Per-server UnrealIRCd config: me, listeners, links, its own admin |
| `scripts/gen-unreal-opers.sh` | Oper blocks from secrets/opers.conf, plus the hub admins' link scopes |
| `scripts/gen-anope.sh` | Services uplinks (SERVICES_HUBS) and oper rights |
| `scripts/gen-twins.sh` | The twins NS2, Q2, MS2 and NOVA2 (SERVICES_TWINS) |
| `scripts/linkd.py` | Automatic linking: best hub, failover, back to the core, emergency links |
| `scripts/oper.sh` | Grant / remove oper roles (netadmin, hubadmin, serveradmin, helper) |
| `scripts/motd.sh` | The servers' MOTD from `unrealircd/conf/motd/`: `show <id>` previews it, `apply` applies it |
| `scripts/gen-unreal-motd.sh`, `scripts/motd-info.py` | Fill in the MOTD per server: location by GeoIP, opers and channels from the website |
| `scripts/reload.sh` | Apply .env / secrets / opers changes to running servers and services (Docker or systemd) |
| `scripts/services-status.sh` | Which services process runs, and the failover lease |
| `scripts/backup.sh` | Saves the services data (file or database dump) and secrets/ |
| `scripts/install-native.sh` | Installs UnrealIRCd, Anope, the database, a cluster node or dbproxy without Docker |
| `scripts/db-cluster.sh` | The database cluster: init, up, node, status, switchover, bootstrap |
| `scripts/regen.sh`, `scripts/load-env.sh` | Used inside the containers by the scripts above |
| `scripts/network-defaults.sh` | Defaults for empty .env values |
| `scripts/render-conf.sh` | Fills {{NAME}} placeholders in the Anope configs |
| `scripts/issue-cert.sh` | Issues / renews certificates (self-signed or from your CA) with SANs |
| `scripts/cert-fingerprints.sh` | Shows certificates and updates the *_SPKIFP fingerprints |
| `scripts/letsencrypt.sh` | Let's Encrypt / ACME certificates (DNS-01): renew, issue, status, revoke |
| `scripts/mail.sh` | The SMTP relay services send through: setup (key given or asked), test, status, off |
| `scripts/sync-secrets.sh` | Copies `secrets/` to the other machines over SSH, then reloads them |
| `scripts/firewall.sh` | The database ports only from the network's machines (iptables `DOCKER-USER`) |
| `scripts/compose-servers.sh` | Containers for servers other than hub, sg1, sg2 (docker-compose.override.yml) |
| `unrealircd/conf/common.conf` | Shared by all servers: operclasses, ulines, aliases, cloaking |
| `unrealircd/conf/server.conf` | Every server's main config (the generated parts are included) |
| `unrealircd/modules/galaxynet_linkpolicy.c` | Who may /CONNECT and /SQUIT what (hub admins, server admins) |
| `anope/modules/galaxynet.cpp` | Custom module: NS REGISTER, Q ACCESS/OPME/AOP/..., NOVA |
| `anope/modules/galaxynet_serverpolicy.cpp` | OS SERVER: allow / deny lists, trials, flood/bot detection |
| `anope/conf/galaxynet.conf` | The GalaxyNet command map (Q/NS/MS/NOVA -> Anope) and the registration mail texts |
| `anope/sendmail.sh` | Delivers Anope's mail (MAIL_MODE file / smtp) |
| `anope/failover.sh` | Runs services only while this process holds the lease (SERVICES_DB mysql / pgsql) |
| `anope/modules/m_pgsql.cpp` | PostgreSQL for Anope's SQL modules (Anope 2.0 has MySQL and SQLite only) |
| `db/` | The bundled shared database: MariaDB or PostgreSQL, one server or a cluster node |
| `dbproxy/` | HAProxy in front of a database cluster |
| `webchat/` | The web chat: The Lounge, from the browser over HTTPS to the servers with SSL |
| `anope/conf/*.conf` | Anope configs, services renamed to Q/NS/MS/BS/OS |
| `test/smoke_test.py` | End-to-end test of the normal flow |
| `test/edge_test.py` | Permission checks, bad input, rarely used commands |
| `test/irctest.py` | Small IRC client shared by both tests |
| `test/link_test.py` | Who may link / unlink servers and services |
| `test/multihub_test.sh` | Two hubs, three leaves: linkd, failover, roles, WALLOPS, leaf -> hub |
| `test/policy_test.sh` | OS SERVER allow / deny policy |
| `test/letsencrypt_test.sh` | Let's Encrypt certificates against Pebble, the test CA |
| `test/perm_test.sh` | Nick expiry and NS PERM |
| `test/mail_test.sh` | Mail sending and receiving through Mailpit |
| `test/commands_test.sh` | Every services command, checked and recorded for the website |
| `test/failover_test.sh` | services2 takes over from services and hands back |
| `test/dbcluster_test.sh` | Services on a 3-node database cluster that loses a node |
| `test/cservice_test.sh` | Cservice by services: LOSTPASS, EMAIL, CHANGENICK, BOTFLAG, NOVA's 14 days, TRANSFER, SPAM, TRAINING |
| `test/dbreplica_test.sh` | Two database machines: replication, takeover, rejoin, a third node |
| `test/dbwitness_test.sh` | Two database machines and a witness: automatic failover, a cut-off primary |
| `test/webchat_test.sh` | The web chat from a real browser, through WEBIRC, with SSL |
| `test/firewall_test.sh` | The rules firewall.sh writes, saved addresses, refusals |
| `docs/screenshots/` | One picture per services command (web/scripts/shots.mjs) |
| `web/` | The website (Astro + TypeScript); web/src/lib/network.ts reads .env |
| `.github/workflows/pages.yml` | Builds the website and publishes it on GitHub Pages |
| `OPERS.md` | Oper guide |
| `docs/` | Guides for users, channel owners and server owners |


## Documentation

- [docs/USERS.md](docs/USERS.md): users: connecting (mIRC, other clients, the web chat), NS, MS, channels
- [docs/CHANNEL-OWNERS.md](docs/CHANNEL-OWNERS.md): channel owners: NOVA, Q levels, settings, keeping order
- [OPERS.md](OPERS.md): opers: roles and how to grant them, linking, server policy, WALLOPS, services
- [docs/SERVER-OWNERS.md](docs/SERVER-OWNERS.md): adding servers on this or another machine, hubs, firewall
- [ARCHITECTURE.md](ARCHITECTURE.md): how the servers, services, database, web chat and website fit together
- [docs/DEPLOYMENT.md](docs/DEPLOYMENT.md): the recommended setup, quick starts with and without Docker, the database cluster, the witness, the web chat and the firewall
- [docs/LETSENCRYPT.md](docs/LETSENCRYPT.md): Let's Encrypt certificates for every server, with DNS at Porkbun or Cloudflare
- [docs/MAINTENANCE.md](docs/MAINTENANCE.md): everyday commands, failover, backups, certificates, upgrades
- [docs/SCREENSHOTS.md](docs/SCREENSHOTS.md): what every services command looks like
- [ROADMAP.md](ROADMAP.md): delivery phases
- [CHANGELOG.md](CHANGELOG.md): notable changes
- [SECURITY.md](SECURITY.md): reporting vulnerabilities and hardening advice
- [CONTRIBUTING.md](CONTRIBUTING.md): how to contribute
- [CREDITS.md](CREDITS.md): GalaxyNet, and the software this builds on
- [AGENTS.md](AGENTS.md): conventions for automated contributors

## Licence

GPL-2.0, see [LICENSE](LICENSE). Credits for GalaxyNet and the software this builds on are in [CREDITS.md](CREDITS.md).

## Support

- 🐛 Issues: [GitHub Issues](https://github.com/kyroskoh/GalaxyNet-Revival/issues)
- 🔒 Security: see [SECURITY.md](SECURITY.md)
- 💬 On IRC: `#Cservice` on `irc.galaxynet.cc`, or [in your browser](https://chat.galaxynet.cc)

---

Made with ❤️ by [Kyros Koh](https://github.com/kyroskoh)
