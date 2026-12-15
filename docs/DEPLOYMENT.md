# Deployment guide

How to run the network for real: the recommended layout, its settings, and a quick start with Docker and without it. For day-to-day commands (status, logs, reloads, backups, upgrades) see the [maintenance guide](MAINTENANCE.md); for the network's roles and IRC commands, the [oper guide](../OPERS.md).

## The ideal setup

| Machine | Runs | Size | Open ports |
| --- | --- | --- | --- |
| **hub** | the core hub (`hub`) | 1 vCPU, 1 GB | 7000 to the other servers, 7001 to both services machines |
| **leaf 1, leaf 2** | a leaf each (`sg1`, `sg2`), in different data centres | 1 vCPU, 1 GB | 6667 and 6697 to everyone |
| **services A** | `services` and the shared database (`db`, PostgreSQL or MariaDB) | 1 vCPU, 2 GB | 5432 or 3306 to services B only |
| **services B** | `services2`, standing by | 1 vCPU, 1 GB | none in |
| optional | a second hub in another region (`ushub`) with its own leaves | 1 vCPU, 1 GB | as the hub |

```
                services A: services ── db ── services B: services2 (stands by)
                         \ port 7001             /
                          hub.galaxynet.cc   ───┘        (ushub in another region, optional)
                         /                \  port 7000
            sg1.galaxynet.cc           sg2.galaxynet.cc      <- users: irc.galaxynet.cc
```

Why this layout:

- **Users never reach the hub or services.** Hubs take no clients; services only connect out to a hub.
- **Two leaves:** users keep chatting while one leaf is down, and `irc.<domain>` sends them to the other.
- **Two services machines:** if services A dies, services B takes over within about 30 seconds with every nick and channel ([Services failover](../README.md#services-failover)). The database lives on A, so back it up nightly ([Backups](MAINTENANCE.md#backups)); for no single point at all, run it as a [cluster](#database-cluster) on three machines, or use a managed database.
- **TLS everywhere:** a network CA (`CERT_MODE=ca`) for the links, and a public certificate for `irc.<domain>` if users should see no warning (`CERT_MODE=external`).

On a budget, **one machine** running everything with Docker works well for a small network; you can split it later without changing any names.

### DNS

| Record | Points to |
| --- | --- |
| `irc.<domain>` | every leaf (several A records, or GeoDNS by region) |
| `sg1.<domain>`, `sg2.<domain>` | each leaf |
| `hub.<domain>` | the hub (only the other servers use it) |
| `www.<domain>` | the website (GitHub Pages or your web server) |

`services.<domain>` and `services2.<domain>` need no DNS: services connect out to the hub.

Do not add a wildcard record (`*.<domain>`): GitHub warns that it lets others take over subdomains of a Pages site. A wildcard *certificate* (`CERT_WILDCARD=yes`) needs no wildcard record.

### The website on your own domain (GitHub Pages)

`SITE_URL=https://www.galaxynet.cc` in `.env` says where the site belongs. GitHub serves it there once the domain is set up, in this order (GitHub's own advice, so no one else can claim the subdomain in between):

1. **Verify the domain** for your account: GitHub, *Settings > Pages > Add a domain*: `galaxynet.cc`. Add the TXT record it shows (`_github-pages-challenge-<user>.galaxynet.cc`) and press *Verify*.
2. **Set the custom domain** for the repository: *Settings > Pages > Custom domain*: `www.galaxynet.cc`.
3. **Add the DNS records**:

   | Record | Type | Value |
   | --- | --- | --- |
   | `www.galaxynet.cc` | CNAME | `<user>.github.io` (no repository name) |
   | `galaxynet.cc` (optional: redirects to www) | A | `185.199.108.153`, `185.199.109.153`, `185.199.110.153`, `185.199.111.153` |
   | `galaxynet.cc` (optional, IPv6) | AAAA | `2606:50c0:8000::153`, `2606:50c0:8001::153`, `2606:50c0:8002::153`, `2606:50c0:8003::153` |

4. When GitHub shows the DNS check passed, tick **Enforce HTTPS**, then run the *Website* workflow again (or push).

Until step 2, the workflow keeps building for `<user>.github.io/<repo>` and warns that `.env` names another address, so the site never breaks on the way. The mails' links (`WEBSITE_URL`, `www.<domain>` by default) work from step 4.

### Web chat

The web chat (`webchat/`) is The Lounge in public mode: people chat from the browser over HTTPS at `WEBCHAT_HOST`, and the gateway connects each of them to `irc.<domain>` with SSL on 6697, the same way mIRC does with `+6697`. Browsers cannot open IRC connections themselves. The round-robin DNS of `irc.<domain>` spreads web users over the leaves, and a reconnect picks one that is up. Each leaf takes them through WEBIRC, so a web user shows with their own address, cloaked as usual, not the gateway's. Nothing is stored: closing the tab ends the session.

Run it on more than one machine, with `WEBCHAT_HOST` pointing to all of them, so it survives one being down:

1. DNS at Porkbun: `chat` A records to Toronto and Utah.
2. The certificate, on one machine: `./scripts/letsencrypt.sh issue webchat chat.galaxynet.cc`, then `./scripts/sync-secrets.sh` to copy it to the other one.
3. On each machine: `./scripts/compose-servers.sh --webchat`, then `docker compose up -d --build webchat`. The first run makes `WEBCHAT_WEBIRC_PASSWORD` in `secrets/galaxynet.env`: copy `secrets/` to the other machines (`./scripts/sync-secrets.sh`) and run `./scripts/reload.sh` there, so every leaf accepts it.
4. Open 443 to everyone.

| Setting | Meaning | Default |
| --- | --- | --- |
| `WEBCHAT_HOST` | the web chat's name; the website links to it when set | none |
| `WEBCHAT_PUBLISH` | where it listens on the machine | `443` |
| `WEBCHAT_IRC_HOST`, `WEBCHAT_IRC_PORT` | the servers it connects users to, with SSL | `IRC_HOSTNAME`, `6697` |
| `WEBCHAT_CHANNELS` | channels joined at once | `HELP_CHANNEL` |
| `WEBCHAT_NICK` | the nick offered; each `%` a digit | `Galaxy%%%%` |
| `WEBCHAT_VERIFY_TLS` | check the IRC servers' certificates | `yes` with `CERT_MODE=acme` or `external` |
| `WEBCHAT_GATEWAYS` | other machines running it, for WEBIRC | the servers' own machines |

Until `secrets/tls/webchat.cert.pem` exists, the web chat uses a self-signed certificate and browsers warn. Its certificate needs the ACME settings (`ACME_DNS` and the provider's key in `secrets/acme/dns.env`, see [LETSENCRYPT.md](LETSENCRYPT.md#setting-it-up)) but not `CERT_MODE=acme`: the servers can stay on their own certificates. `letsencrypt.sh renew` renews it on a machine that runs the web chat. The server, port and SSL are locked: users choose only a nick and channels. `reload.sh` restarts the web chat when its certificate was renewed; other changes need `docker compose up -d --force-recreate webchat`.

### Mail with Resend and Porkbun

Services send mail for nick registration, lost passwords, email changes and channel approvals. Sending goes through **Resend**'s SMTP relay (free: 3,000 mails a month, at most 100 a day); mail *to* the domain (`cservice@`, `admin@`) arrives through **Porkbun**'s free forwarding. Nothing to run yourself, and both keep working when a server is down.

| Direction | Service | What it does |
| --- | --- | --- |
| Out: services to users | Resend SMTP relay | Signs every mail with DKIM for `galaxynet.cc`, so Gmail, Outlook and Yahoo accept it |
| In: users to the network | Porkbun email forwarding | Up to 20 addresses (`cservice@`, `admin@`, ...) forwarded to inboxes you already have; no catch-all |

**1. Resend: the sending domain**

1. Sign up at [resend.com](https://resend.com) (no card needed for the free plan).
2. On the **Domains** page, add `galaxynet.cc` and add the records Resend shows at Porkbun (*Domain Management > galaxynet.cc > DNS*). They are unique to your account; typically:

   | Record | Type | Purpose |
   | --- | --- | --- |
   | `resend._domainkey.galaxynet.cc` | TXT | the DKIM key that signs every mail |
   | a sending subdomain (Resend names it, e.g. `send.galaxynet.cc`) | MX and TXT (SPF) | where bounces return, and which servers may send for it |
   | `_dmarc.galaxynet.cc` | TXT | your DMARC policy: start with `v=DMARC1; p=none;` |

   Resend's MX record is for its sending subdomain only. **Leave the MX records of `galaxynet.cc` itself alone**: they are Porkbun's forwarding (step 3). A domain has **one** DMARC record.
3. Press **Verify**. DNS can take up to a day; Resend marks each record when it sees it.

Start DMARC at `p=none`, read the reports for a few weeks, then tighten it to `p=quarantine`.

**2. Resend: the SMTP login**

On Resend's **API Keys** page, create a key with *Sending access*, limited to `galaxynet.cc`, and copy it (it is shown once). Then, on the machine that runs services:

```sh
./scripts/mail.sh setup resend --apply      # asks for the key (not shown), saves it, restarts services
./scripts/mail.sh test you@example.com      # sends a test mail the way services do
```

Or pass the key straight away: `./scripts/mail.sh setup resend re_... --apply` (or `--key re_...`). A key on the command line is saved in the shell's history and briefly visible to other users of the machine: start the line with a space (bash then skips it, with `HISTCONTROL=ignorespace`), or use the prompt or `--key-file <file>`.

`mail.sh` writes the settings to `secrets/galaxynet.env` (mode 600, never committed) and never prints the key. It refuses a key that does not start with `re_` and the ports that don't work here, and `test` says why a mail was refused. For scripts, `SMTP_PASSWORD` in the environment works too. `mail.sh status` shows the settings with the key hidden; `mail.sh off` stops sending.

By hand instead, the same lines in `secrets/galaxynet.env` (never in `.env`, which is committed):

```sh
MAIL_MODE=smtp
SMTP_HOST=smtp.resend.com
SMTP_PORT=587          # STARTTLS; 2587 if your host blocks 587
SMTP_TLS=on
SMTP_USER=resend
SMTP_PASSWORD=re_...   # the API key
```

Ports 465 and 2465 (TLS from the start) don't work here: the generated mail configuration always uses STARTTLS. `MAIL_FROM` (`pulsar@<domain>` by default) must be on the domain you verified. Apply hand-made changes with `docker compose up -d services` (and `services2` too if you run [failover](MAINTENANCE.md#services-failover)), or `systemctl restart galaxynet-services@services` without Docker.

**3. Porkbun: mail to the domain**

Porkbun, *Domain Management > galaxynet.cc > Email (envelope icon) > Email Forwarding*: add `cservice`, `admin` and any other address, each forwarded to an inbox you read. Porkbun adds its own MX records when its nameservers serve the domain. Replies leave from that inbox's own address, not from `@galaxynet.cc`.

**4. Check it**

1. `docker compose logs services | grep -i mail` shows `Mail: smtp (from pulsar@galaxynet.cc)`.
2. `./scripts/mail.sh test you@example.com` says the relay took the mail; then register a test nick with your own address (`/msg NS REGISTER you@example.com`). Both arrive within a minute, and Resend's **Emails** page lists them.
3. In Gmail, *Show original* says `DKIM: PASS` with domain `galaxynet.cc` and `DMARC: PASS`.
4. Send a mail to `cservice@galaxynet.cc`: it lands in the forwarding inbox.

**When it fails**

| Symptom | Cause |
| --- | --- |
| No mail, and Resend's Emails page shows nothing | The login fails: `SMTP_USER` must be `resend`, `SMTP_PASSWORD` a current API key with sending access |
| Resend lists the mail as failed: domain not verified | `MAIL_FROM` is not on the verified domain, or the domain's records are not verified yet |
| Mail lands in spam, `DKIM: FAIL` or `none` | The DKIM record is missing or not yet visible: check Resend's Domains page |
| Mail stops for the rest of the day | The free plan's 100 a day is used up; it starts again the next day |
| Nothing reaches `cservice@` | The forward is missing, or the domain's MX records were replaced |

**Other relays.** Any SMTP relay works with the same `SMTP_*` settings: `./scripts/mail.sh setup brevo`, `smtp2go` or `custom --host <host> --user <login>` asks for the rest. Two common free ones ask more of you when signing up:

| Relay | Free plan | Before you can send |
| --- | --- | --- |
| Brevo (`smtp-relay.brevo.com`) | 300 a day | An SMS code to create SMTP keys, and every sending machine's IP address authorised in Brevo |
| SMTP2GO (`mail.smtp2go.com`) | 1,000 a month, 200 a day | An SMS code at sign-up, and an address at your own domain (no Gmail or Yahoo) |

### Settings

The `.env` of the ideal setup. Every machine gets the **same** `.env`; each one only runs its own part.

```sh
NETWORK_NAME=GalaxyNet
NETWORK_DOMAIN=galaxynet.cc
NETWORK_LOCATION=Singapore

HUBS=hub
LEAVES=sg1,sg2
SERVER_HUB_ADDRESS=203.0.113.10       # where the other servers reach each one
SERVER_SG1_ADDRESS=203.0.113.11
SERVER_SG2_ADDRESS=198.51.100.12
SERVER_HUB_REGION=sg
SERVER_SG1_REGION=sg
SERVER_SG2_REGION=sg

# services and services2 share PostgreSQL on services A
SERVICES_DB=pgsql
DB_HOST=203.0.113.20                  # services A; "db" when everything is on one machine
SERVICES_PREFERRED=services
SERVICES_FAILBACK=yes

ADMIN_EMAIL=admin@galaxynet.cc
MAIL_FROM=pulsar@galaxynet.cc
WEBSITE_URL=www.galaxynet.cc

CERT_MODE=ca                           # your network CA; external for a public certificate
```

And in `secrets/galaxynet.env` (made by `setup.sh`, never committed): the passwords, `DB_PASSWORD`, and real mail through a provider: `MAIL_MODE=smtp`, `SMTP_HOST`, `SMTP_PORT`, `SMTP_USER`, `SMTP_PASSWORD` (see the README's [E-mail](../README.md#e-mail-optional)).

## Quick start with Docker

On Ubuntu 24.04 or Debian 12 or newer, with Docker and its compose plugin (`curl -fsSL https://get.docker.com | sh`).

**One machine, everything:**

```sh
# a copy of the project comes from the network admins: ask them (Net-Com)
cd GalaxyNet-Revival
nano .env                          # at least NETWORK_NAME, NETWORK_DOMAIN, CERT_MODE (before setup.sh)
./setup.sh yournick                # secrets, certificates, your /oper password (printed once), the containers
docker compose up -d --build       # the servers in HUBS / LEAVES and services; the first build takes minutes
./scripts/services-status.sh       # services running?
```

Then connect to port 6697 of this machine and register your nick (see the README's [First steps as the admin](../README.md#first-steps-as-the-admin)).

**With services failover on the same machine:** in `.env` set `SERVICES_DB=pgsql` (or `mysql`), run `./scripts/compose-servers.sh --services both --db`, then `docker compose up -d --build` again. `setup.sh` already wrote a `DB_PASSWORD`; on an older install add one: `echo "DB_PASSWORD=$(openssl rand -hex 16)" >> secrets/galaxynet.env`.

**Several machines:** the same `.env` on every machine, naming each server by its public address (`SERVER_<ID>_ADDRESS`) and its published ports (`SERVER_<ID>_PORTS`). Run `./setup.sh` once, on the main machine, copy `secrets/` to the others, and tell each machine what runs there:

| Machine | Command |
| --- | --- |
| main: a hub, a leaf, services and the database | `./scripts/compose-servers.sh --services services --db hub-na toronto` |
| second: a hub, a leaf and services2 | `./scripts/compose-servers.sh --services services2 hub-na2 utah` |
| a leaf only | `./scripts/compose-servers.sh us1` |

then `docker compose up -d --build` on each. The choice is saved in that machine's `.env.local` (never committed), which also lets the database's machine reach it inside Docker while the others use `DB_HOST`. Publish the database for services2 with `DB_PGSQL_PUBLISH=5432` (or `DB_MYSQL_PUBLISH=3306`), firewalled to that machine. A worked example with two machines is in the [server owners guide](SERVER-OWNERS.md#example-toronto-and-salt-lake-city).

A leaf or hub on another machine only needs part of `secrets/`: see the [server owners guide](SERVER-OWNERS.md#add-a-server-on-another-machine), which also covers ports and firewalls.

## Quick start without Docker

The same software, built from source into `/opt` and run by systemd, on Ubuntu 24.04 or Debian 12 or newer. `scripts/install-native.sh` installs the build tools, builds UnrealIRCd or Anope exactly as the Docker images do, and adds the systemd units.

```sh
# a copy of the project comes from the network admins: ask them (Net-Com)
cd GalaxyNet-Revival
nano .env
./setup.sh yournick                               # once, on one machine; copy .env and secrets/ to the others

# a hub or leaf
sudo ./scripts/install-native.sh ircd
sudo systemctl enable --now galaxynet-ircd@hub    # or @sg1, @sg2: the ids in HUBS and LEAVES

# services (and, on another machine, services2)
sudo ./scripts/install-native.sh services
sudo systemctl enable --now galaxynet-services@services     # @services2 on the standby
```

| What | Where |
| --- | --- |
| Programs | `/opt/unrealircd`, `/opt/anope` (users `ircd` and `anope`) |
| Settings | the project folder: `.env`, `secrets/`, `unrealircd/conf/`, `anope/conf/`, through `/galaxynet` links |
| Units | `galaxynet-ircd@<id>`, `galaxynet-services@services`, `galaxynet-services@services2` |
| Logs | `journalctl -u galaxynet-ircd@sg1 -f`, `journalctl -u galaxynet-services@services -f` |

Without Docker there is no bundled database: for failover, install PostgreSQL or MariaDB from the distribution (`apt install postgresql`), create the database and user, and set `DB_HOST`:

```sh
sudo -u postgres psql -c "CREATE ROLE anope LOGIN PASSWORD 'the DB_PASSWORD'" -c "CREATE DATABASE anope OWNER anope"
```

Leave the services machines' database port closed to everything but the two services machines.

## Database cluster

With one database server, the database is the last single point: if it dies, services stop after the lease runs out. A cluster keeps it running on three machines. Pick one in `.env`:

| Choice | `.env` | What runs | When |
| --- | --- | --- | --- |
| One server | `DB_CLUSTER=single` | the bundled `db`, or your own server at `DB_HOST` | small networks; back it up nightly |
| Managed | `DB_CLUSTER=single`, `DB_HOST=<the provider's address>` | the provider's high-availability database (RDS Multi-AZ, Cloud SQL HA, DigitalOcean) | the least work |
| PostgreSQL cluster | `SERVICES_DB=pgsql`, `DB_CLUSTER=cluster` | PostgreSQL on each node, run by **Patroni**, which promotes a standby through **etcd** when the primary dies | recommended |
| MariaDB cluster | `SERVICES_DB=mysql`, `DB_CLUSTER=cluster` | **MariaDB Galera**: every node takes writes, each one confirmed on all | if you prefer MariaDB |

Services always reach a cluster through **dbproxy**, an HAProxy on the services machines. It sends them to the node that takes writes (the Patroni primary, or the first synced Galera node), so services keep one address, `DB_HOST=dbproxy`, whatever happens. When the database fails over, services keep running (the lease is 30 seconds with a cluster, and PostgreSQL promotes a standby in about 10 to 15) and write everything again once the database is back, so nothing changed meanwhile is lost.

| Setting | Meaning | Default |
| --- | --- | --- |
| `DB_CLUSTER` | `single` or `cluster` | `single` |
| `DB_NODES` | the nodes | `db1,db2,db3` |
| `DB_NODE_<ID>_ADDRESS` | where the other nodes and dbproxy reach each node | the node's name (one machine) |
| `DB_SYNC` | PostgreSQL: every commit waits for a standby, so a failover loses nothing (with two nodes: `no`, or writes stop while the copy is down) | `yes` |
| `DB_ETCD_NODES` | PostgreSQL: the nodes that hold the cluster state (etcd) | all nodes with 3 or more, else the first |
| `DB_CLUSTER_NAME` | the cluster's name | `galaxynet` |
| `DB_NODE_ID`, `DB_NODE_BIND` | on a machine with one node: which node, and the address its ports are published on | `db1`, `127.0.0.1` |
| `DBPROXY_STATS` | dbproxy's status page | `127.0.0.1:8404` |

`./scripts/db-cluster.sh init` writes the passwords (`DB_ADMIN_PASSWORD`, `DB_REPLICATION_PASSWORD`) to `secrets/galaxynet.env` and sets `DB_CLUSTER=cluster`.

**On one machine** (to try it out, or a single large machine):

```sh
# .env: SERVICES_DB=pgsql   COMPOSE_PROFILES=failover,dbcluster
./scripts/db-cluster.sh init
./scripts/db-cluster.sh up          # db1, db2, db3 and dbproxy
docker compose up -d                # services and services2 use it through dbproxy
./scripts/db-cluster.sh status
```

**One node per machine** (the real thing): three machines for the nodes; they can be the hub and the two services machines.

1. In `.env`, set `SERVICES_DB`, `DB_NODES=db1,db2,db3` and each `DB_NODE_DB1_ADDRESS` (and DB2, DB3), then run `./scripts/db-cluster.sh init` once and copy `.env` and `secrets/` to every machine.
2. **On each node machine,** `scripts/compose-servers.sh --db-node db1` (its own node; add its servers and `--services` as usual), then `docker compose up -d`. A machine with only a node needs no servers. Start them within a few minutes of each other: the cluster forms once two are up.
3. dbproxy runs wherever services or services2 do. `./scripts/db-cluster.sh status` on a node machine.

### Two machines: a primary and a live copy

The real network runs PostgreSQL in Toronto (the primary) and Utah (a copy, kept up to the second). The cluster state (etcd) is in Toronto only, since two members cannot outvote each other: when Utah is down, Toronto carries on; when Toronto is down, Utah has every write but waits for one command, so a network split cannot make two primaries.

1. In `.env`: `SERVICES_DB=pgsql`, `DB_CLUSTER=cluster`, `DB_NODES=db-toronto,db-utah`, the two `DB_NODE_..._ADDRESS` lines, `DB_HOST=` (empty: dbproxy) and `DB_SYNC=no`. `./scripts/db-cluster.sh init` once, then the same `.env` and `secrets/` on both machines.
2. **Toronto:** `scripts/compose-servers.sh --services services --no-db --db-node db-toronto hub-na toronto`, then `docker compose up -d --build --remove-orphans`.
3. **Utah:** `scripts/compose-servers.sh --services services2 --no-db --db-node db-utah hub-na2 utah`, then the same.
4. If Toronto ran the single database: `./scripts/db-cluster.sh migrate` there copies it into the cluster.
5. Firewall: `sudo ./scripts/firewall.sh install` on each machine lets only the network's machines reach 5432, 8008, 2379 and 2380 (see [The firewall](#the-firewall)). The ports are on 0.0.0.0; `--db-bind` picks another address. The traffic between them is not encrypted: for more, link the two machines with WireGuard and use those addresses.

| When | What to do |
| --- | --- |
| Toronto is down for good, or for long | in Utah, `./scripts/db-cluster.sh takeover`: Utah becomes the primary and keeps the cluster state |
| Toronto comes back after a takeover | its node waits (its log says so) and starts nothing; there, `./scripts/db-cluster.sh rejoin`: it follows Utah, with every write |
| Moving the primary home afterwards | in Utah `docker compose stop dbnode`, in Toronto `./scripts/db-cluster.sh takeover`, in Utah `./scripts/db-cluster.sh rejoin` (about a minute without writes). Not `switchover`: it would leave the cluster state in Utah, and Toronto could not run without Utah |
| A third machine | `./scripts/db-cluster.sh add db-third <address>` on every machine (commit `.env`), then on the new one `scripts/compose-servers.sh --db-node db-third` and `docker compose up -d`; with three nodes a failover needs no one, and `DB_SYNC=yes` is safe again |

Run `takeover` only when Toronto is really gone or kept stopped: it refuses while Toronto's etcd or Patroni still answers. Takeover and rejoin write `DB_ETCD_NODES` to the machine's `.env.local`; `add` removes it again.

### The firewall

Docker publishes ports past ufw, so `scripts/firewall.sh` writes the database rules into iptables' `DOCKER-USER` chain: the database ports (pgsql 5432, 8008, 2379 and 2380; mysql 3306, 4444, 4567, 4568 and 9200) take connections only from the machines in `.env` (every `SERVER_<ID>_ADDRESS` and `DB_NODE_<NODE>_ADDRESS`, the witness included, and `FIREWALL_PEERS`), and drop everyone else's. IRC, the web chat and SSH are not touched: keep SSH under ufw.

```sh
sudo ./scripts/firewall.sh show       # what it would do, the names resolved
sudo ./scripts/firewall.sh install    # apply now and at every boot (a systemd unit, after Docker)
sudo ./scripts/firewall.sh apply      # after an address in .env changed, on every machine
sudo ./scripts/firewall.sh off        # open the ports again, and nothing at boot
```

`apply` resolves the names and saves the addresses in `/etc/galaxynet-firewall.peers`; the boot applies those, so it needs no DNS. A name that does not resolve stops it before anything changes, and so does an `.env` with no machine in it. It replaces whatever was in `DOCKER-USER`. `FIREWALL_INTERFACE` names the network card if the default route's is not the one the outside comes in on; `FIREWALL_PORTS` replaces the port list.

### A witness: automatic failover with two nodes

Two machines cannot tell "the other one is down" from "the line between us is down", so with two nodes a failover waits for `takeover`. A witness is a third machine that only votes: it runs an etcd member, no database, and gets no secrets. With it the cluster state is on all three, and the side that still reaches two of them keeps (or takes) the primary. Toronto down: Utah takes over by itself within about 30 seconds, and Toronto comes back as a replica by itself. Toronto cut off but running: it stops taking writes, so there is never a second primary. The witness down: nothing changes. The witness should not share a provider or a network with Toronto or Utah. It needs Docker and about 100 MB of memory.

1. In `.env`: `DB_WITNESS=db-witness` and `DB_NODE_DB_WITNESS_ADDRESS=<its address>`; commit it, `git pull` on Toronto and Utah.
2. **On the witness:** clone the repository, then `./scripts/compose-servers.sh --db-witness` and `docker compose up -d --build dbnode`. It joins Toronto's cluster state.
3. **On Utah:** `docker compose up -d --force-recreate dbnode`. **Then on Toronto** the same (the primary moves to Utah for a moment; `./scripts/db-cluster.sh switchover db-toronto` brings it back).
4. `./scripts/db-cluster.sh status` lists the three members of the cluster state, all up.
5. Firewall: `sudo ./scripts/firewall.sh install` on all three machines (the witness is in `.env`, so each lets in the other two).

`takeover` is then refused while two of the three answer. It stays for when both Toronto and the witness are lost. An automatic failover can lose the last writes Utah had not received yet (at most 1 MB, `DB_SYNC=no`).

**Without Docker:** `sudo ./scripts/install-native.sh dbnode` on each node machine (with `DB_CLUSTER=cluster` and `DB_NODE_ID` in its `.env`) and `sudo ./scripts/install-native.sh dbproxy` on each services machine, then `systemctl enable --now galaxynet-db` and `galaxynet-dbproxy`, and `DB_HOST=127.0.0.1` in the services machines' `.env`. `install-native.sh db` installs a single database server the same way.

**Ports between the cluster's machines.** Firewall them to the node machines and the services machines only: etcd and Galera's replication have no passwords of their own.

| Engine | Ports |
| --- | --- |
| PostgreSQL | 5432 (database), 8008 (Patroni, also checked by dbproxy), 2379 and 2380 (etcd) |
| MariaDB | 3306 (database), 4567 (Galera), 4568 (incremental transfer), 4444 (full transfer), 9200 (health, checked by dbproxy) |

## After installing

1. **Register your nick and become Services Root**, then give other people their own oper logins (`./scripts/oper.sh add alice netadmin`): [OPERS.md](../OPERS.md).
2. **Set up mail** so NS can send passwords ([E-mail](../README.md#e-mail-optional)).
3. **Publish the website** on GitHub Pages or your own server ([Website](../README.md#website)).
4. **Schedule backups:** `./scripts/backup.sh` from cron ([Backups](MAINTENANCE.md#backups)).
5. **Run the tests** on a test copy first if you changed anything ([Verification](../README.md#verification)).
