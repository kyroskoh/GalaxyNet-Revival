# Deployment guide

How to run the network for real: the recommended layout, its settings, and a quick start with Docker and without it.
For day-to-day commands (status, logs, reloads, backups, upgrades) see the [maintenance guide](MAINTENANCE.md); for
the network's roles and IRC commands, the [oper guide](../OPERS.md).

## The ideal setup

| Machine | Runs | Size | Open ports |
|---|---|---|---|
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
- **Two services machines:** if services A dies, services B takes over within about 30 seconds with every nick and
  channel ([Services failover](../README.md#services-failover)). The database lives on A, so back it up nightly
  ([Backups](MAINTENANCE.md#backups)); for no single point at all, run it as a [cluster](#database-cluster) on
  three machines, or use a managed database.
- **TLS everywhere:** a network CA (`CERT_MODE=ca`) for the links, and a public certificate for `irc.<domain>` if users
  should see no warning (`CERT_MODE=external`).

On a budget, **one machine** running everything with Docker works well for a small network; you can split it later
without changing any names.

### DNS

| Record | Points to |
|---|---|
| `irc.<domain>` | every leaf (several A records, or GeoDNS by region) |
| `sg1.<domain>`, `sg2.<domain>` | each leaf |
| `hub.<domain>` | the hub (only the other servers use it) |
| `www.<domain>` | the website (GitHub Pages or your web server) |

`services.<domain>` and `services2.<domain>` need no DNS: services connect out to the hub.

Do not add a wildcard record (`*.<domain>`): GitHub warns that it lets others take over subdomains of a Pages site.
A wildcard *certificate* (`CERT_WILDCARD=yes`) needs no wildcard record.

### The website on your own domain (GitHub Pages)

`SITE_URL=https://www.galaxynet.cc` in `.env` says where the site belongs. GitHub serves it there once the domain is
set up, in this order (GitHub's own advice, so no one else can claim the subdomain in between):

1. **Verify the domain** for your account: GitHub, *Settings > Pages > Add a domain*: `galaxynet.cc`. Add the TXT
   record it shows (`_github-pages-challenge-<user>.galaxynet.cc`) and press *Verify*.
2. **Set the custom domain** for the repository: *Settings > Pages > Custom domain*: `www.galaxynet.cc`.
3. **Add the DNS records**:

   | Record | Type | Value |
   |---|---|---|
   | `www.galaxynet.cc` | CNAME | `<user>.github.io` (no repository name) |
   | `galaxynet.cc` (optional: redirects to www) | A | `185.199.108.153`, `185.199.109.153`, `185.199.110.153`, `185.199.111.153` |
   | `galaxynet.cc` (optional, IPv6) | AAAA | `2606:50c0:8000::153`, `2606:50c0:8001::153`, `2606:50c0:8002::153`, `2606:50c0:8003::153` |

4. When GitHub shows the DNS check passed, tick **Enforce HTTPS**, then run the *Website* workflow again (or push).

Until step 2, the workflow keeps building for `<user>.github.io/<repo>` and warns that `.env` names another address,
so the site never breaks on the way. The mails' links (`WEBSITE_URL`, `www.<domain>` by default) work from step 4.

### Mail with Brevo and Porkbun

Services send mail for nick registration, lost passwords, email changes and channel approvals. Sending goes through
**Brevo**'s free SMTP relay (300 mails a day); mail *to* the domain (`cservice@`, `admin@`) arrives through
**Porkbun**'s free forwarding. Nothing to run yourself, and both keep working when a server is down.

| Direction | Service | What it does |
|---|---|---|
| Out: services to users | Brevo SMTP relay | Signs every mail with DKIM for `galaxynet.cc`, so Gmail, Outlook and Yahoo accept it |
| In: users to the network | Porkbun email forwarding | Up to 20 addresses (`cservice@`, `admin@`, ...) forwarded to inboxes you already have; no catch-all |

**1. Brevo: the sending domain**

1. Sign up at [brevo.com](https://www.brevo.com) (the free plan needs no card).
2. On Brevo's **Domains** page, add `galaxynet.cc`. Brevo can add the records at
   Porkbun itself if you log in from there; otherwise add them by hand:

   | Record | Type | Value |
   |---|---|---|
   | `galaxynet.cc` | TXT | `brevo-code:...` (proves the domain is yours) |
   | `brevo1._domainkey.galaxynet.cc`, `brevo2._domainkey.galaxynet.cc` | CNAME | the two DKIM targets Brevo shows (or one TXT `mail._domainkey`) |
   | `_dmarc.galaxynet.cc` | TXT | `v=DMARC1; p=none; rua=mailto:...` (Brevo suggests one) |

   Copy the values from Brevo's page: they are unique to your account. A domain has **one** DMARC record: if you
   already have one, keep it and don't add a second.
3. Press *Authenticate this email domain*. DNS can take up to a day; Brevo shows a green tick for each record.
4. On Brevo's **Senders** page, add `pulsar@galaxynet.cc` (`MAIL_FROM`) as a sender.

No SPF record is needed for Brevo: it sends with its own return address, and DMARC passes through the DKIM
signature for `galaxynet.cc`. Later, start DMARC at `p=none`, read the reports for a few weeks, then tighten it to
`p=quarantine`.

**2. Brevo: the SMTP login**

On Brevo's [SMTP settings](https://app.brevo.com/settings/keys/smtp), *SMTP* tab, copy the **login** and generate an
**SMTP key** (not an API key). Put them in
`secrets/galaxynet.env`, never in `.env`, which is committed:

```sh
MAIL_MODE=smtp
SMTP_HOST=smtp-relay.brevo.com
SMTP_PORT=587          # STARTTLS; 2525 if your host blocks 587
SMTP_TLS=on
SMTP_USER=<the login from the SMTP tab>
SMTP_PASSWORD=<the SMTP key>
```

**Authorise the sending machines.** Brevo blocks SMTP from IP addresses it does not know: on the same page, follow the
link to the authorised IP addresses and add the public address of the machine running `services`, and of the
`services2` machine if you use failover (`curl -4 ifconfig.me` on each shows it). A machine whose address changes
(a home line, a VPS without a static IP) is blocked again until you add the new one. Keep the check on: a leaked key
is then useless anywhere else.

`MAIL_FROM` (`pulsar@<domain>` by default) must be on the domain you authenticated. Apply it with
`docker compose up -d services` (and `services2` too if you run [failover](MAINTENANCE.md#services-failover)), or
`systemctl restart galaxynet-services@services` without Docker.

**3. Porkbun: mail to the domain**

Porkbun, *Domain Management > galaxynet.cc > Email (envelope icon) > Email Forwarding*: add `cservice`, `admin` and
any other address, each forwarded to an inbox you read. Porkbun adds its own MX records when its nameservers serve
the domain. Replies leave from that inbox's own address, not from `@galaxynet.cc`.

**4. Check it**

1. `docker compose logs services | grep -i mail` shows `Mail: smtp (from pulsar@galaxynet.cc)`.
2. Register a test nick with your own address (`/msg NS REGISTER you@example.com`). The mail arrives within a minute.
3. In Gmail, *Show original* says `DKIM: PASS` with domain `galaxynet.cc` and `DMARC: PASS`.
4. Send a mail to `cservice@galaxynet.cc`: it lands in the forwarding inbox.

**When it fails**

| Symptom | Cause |
|---|---|
| No mail, and Brevo's transactional logs show nothing | The login fails: `SMTP_USER` is not the SMTP tab's login, or `SMTP_PASSWORD` is an API key, not an SMTP key |
| The login fails although the key is right | The machine's IP address is not among Brevo's authorised IPs (or it changed) |
| Brevo refuses or blocks the mail | `MAIL_FROM` is not a sender on the authenticated domain |
| Mail lands in spam, `DKIM: FAIL` or `none` | The DKIM records are missing or not yet visible: check Brevo's Domains page |
| Mail stops for the rest of the day | The free plan's 300 a day is used up; it starts again the next day. SMTP2GO's free plan (1,000 a month) is a second relay: change `SMTP_*` |
| Nothing reaches `cservice@` | The forward is missing, or the domain's MX records point elsewhere |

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

And in `secrets/galaxynet.env` (made by `setup.sh`, never committed): the passwords, `DB_PASSWORD`, and real mail
through a provider: `MAIL_MODE=smtp`, `SMTP_HOST`, `SMTP_PORT`, `SMTP_USER`, `SMTP_PASSWORD` (see the README's
[E-mail](../README.md#e-mail-optional)).

## Quick start with Docker

On Ubuntu 24.04 or Debian 12 or newer, with Docker and its compose plugin
(`curl -fsSL https://get.docker.com | sh`).

**One machine, everything:**

```sh
git clone https://github.com/kyroskoh/GalaxyNet-Revival.git && cd GalaxyNet-Revival
nano .env                          # at least NETWORK_NAME, NETWORK_DOMAIN, CERT_MODE (before setup.sh)
./setup.sh yournick                # secrets, certificates, your /oper password (printed once)
docker compose up -d --build       # hub, sg1, sg2 and services; the first build takes a few minutes
./scripts/services-status.sh       # services running?
```

Then connect to port 6697 of this machine and register your nick (see the README's
[First steps as the admin](../README.md#first-steps-as-the-admin)).

**With services failover on the same machine:** in `.env` set `SERVICES_DB=pgsql` (or `mysql`) and
`COMPOSE_PROFILES=failover,db`, then `docker compose up -d --build` again. `setup.sh` already wrote a `DB_PASSWORD`;
on an older install add one: `echo "DB_PASSWORD=$(openssl rand -hex 16)" >> secrets/galaxynet.env`.

**Several machines:** run `./setup.sh` once, on the hub, then copy the project folder with `.env` and `secrets/` to
each machine and start only what runs there:

| Machine | Command |
|---|---|
| hub | `docker compose up -d --build hub` |
| leaf | `docker compose up -d --build sg1` |
| services A | `COMPOSE_PROFILES=db docker compose up -d --build db services` |
| services B | `COMPOSE_PROFILES=failover docker compose up -d --build --no-deps services2` |

Each machine publishes its own ports; set these in that machine's `.env` (the defaults keep them on 127.0.0.1):

| Machine | In `.env` |
|---|---|
| hub | `HUB_SERVER_PORT=7000`, `HUB_SERVICES_PORT=7001` |
| leaf 2 (on its own machine) | `LEAF2_PORT=6667`, `LEAF2_TLS_PORT=6697` (the defaults 6668 and 6698 are for two leaves on one machine) |
| services A | `DB_PGSQL_PUBLISH=5432` (or `DB_MYSQL_PUBLISH=3306`), firewalled to services B |
| services B | `DB_HOST=<services A's address>`, `DB_PORT=5432` (or 3306) |

A leaf or hub on another machine only needs part of `secrets/`: see the
[server owners guide](SERVER-OWNERS.md#add-a-server-on-another-machine), which also covers ports and firewalls.

## Quick start without Docker

The same software, built from source into `/opt` and run by systemd, on Ubuntu 24.04 or Debian 12 or newer.
`scripts/install-native.sh` installs the build tools, builds UnrealIRCd or Anope exactly as the Docker images do, and
adds the systemd units.

```sh
git clone https://github.com/kyroskoh/GalaxyNet-Revival.git && cd GalaxyNet-Revival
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
|---|---|
| Programs | `/opt/unrealircd`, `/opt/anope` (users `ircd` and `anope`) |
| Settings | the project folder: `.env`, `secrets/`, `unrealircd/conf/`, `anope/conf/`, through `/galaxynet` links |
| Units | `galaxynet-ircd@<id>`, `galaxynet-services@services`, `galaxynet-services@services2` |
| Logs | `journalctl -u galaxynet-ircd@sg1 -f`, `journalctl -u galaxynet-services@services -f` |

Without Docker there is no bundled database: for failover, install PostgreSQL or MariaDB from the distribution
(`apt install postgresql`), create the database and user, and set `DB_HOST`:

```sh
sudo -u postgres psql -c "CREATE ROLE anope LOGIN PASSWORD 'the DB_PASSWORD'" -c "CREATE DATABASE anope OWNER anope"
```

Leave the services machines' database port closed to everything but the two services machines.

## Database cluster

With one database server, the database is the last single point: if it dies, services stop after the lease runs
out. A cluster keeps it running on three machines. Pick one in `.env`:

| Choice | `.env` | What runs | When |
|---|---|---|---|
| One server | `DB_CLUSTER=single` | the bundled `db`, or your own server at `DB_HOST` | small networks; back it up nightly |
| Managed | `DB_CLUSTER=single`, `DB_HOST=<the provider's address>` | the provider's high-availability database (RDS Multi-AZ, Cloud SQL HA, DigitalOcean) | the least work |
| PostgreSQL cluster | `SERVICES_DB=pgsql`, `DB_CLUSTER=cluster` | PostgreSQL on each node, run by **Patroni**, which promotes a standby through **etcd** when the primary dies | recommended |
| MariaDB cluster | `SERVICES_DB=mysql`, `DB_CLUSTER=cluster` | **MariaDB Galera**: every node takes writes, each one confirmed on all | if you prefer MariaDB |

Services always reach a cluster through **dbproxy**, an HAProxy on the services machines. It sends them to the node
that takes writes (the Patroni primary, or the first synced Galera node), so services keep one address,
`DB_HOST=dbproxy`, whatever happens. When the database fails over, services keep running (the lease is 30 seconds
with a cluster, and PostgreSQL promotes a standby in about 10 to 15) and write everything again once the database is
back, so nothing changed meanwhile is lost.

| Setting | Meaning | Default |
|---|---|---|
| `DB_CLUSTER` | `single` or `cluster` | `single` |
| `DB_NODES` | the nodes | `db1,db2,db3` |
| `DB_NODE_<ID>_ADDRESS` | where the other nodes and dbproxy reach each node | the node's name (one machine) |
| `DB_SYNC` | PostgreSQL: every commit waits for a standby, so a failover loses nothing | `yes` |
| `DB_CLUSTER_NAME` | the cluster's name | `galaxynet` |
| `DB_NODE_ID`, `DB_NODE_BIND` | on a machine with one node: which node, and the address its ports are published on | `db1`, `127.0.0.1` |
| `DBPROXY_STATS` | dbproxy's status page | `127.0.0.1:8404` |

`./scripts/db-cluster.sh init` writes the passwords (`DB_ADMIN_PASSWORD`, `DB_REPLICATION_PASSWORD`) to
`secrets/galaxynet.env` and sets `DB_CLUSTER=cluster`.

**On one machine** (to try it out, or a single large machine):

```sh
# .env: SERVICES_DB=pgsql   COMPOSE_PROFILES=failover,dbcluster
./scripts/db-cluster.sh init
./scripts/db-cluster.sh up          # db1, db2, db3 and dbproxy
docker compose up -d                # services and services2 use it through dbproxy
./scripts/db-cluster.sh status
```

**One node per machine** (the real thing): three machines for the nodes; they can be the hub and the two services
machines.

1. In `.env`, set `SERVICES_DB`, `DB_NODES=db1,db2,db3` and each `DB_NODE_DB1_ADDRESS` (and DB2, DB3), then run
   `./scripts/db-cluster.sh init` once and copy `.env` and `secrets/` to every machine.
2. **On each node machine,** set `DB_NODE_ID` to its node and `DB_NODE_BIND` to its own address, then
   `./scripts/db-cluster.sh node`. Start them within a few minutes of each other: the cluster forms once two are up.
3. **On each services machine,** `COMPOSE_PROFILES=failover,dbproxy` (`dbproxy` alone on services A if it runs no
   services2), then `docker compose up -d`.
4. `./scripts/db-cluster.sh status` on a node machine.

**Without Docker:** `sudo ./scripts/install-native.sh dbnode` on each node machine (with `DB_CLUSTER=cluster` and
`DB_NODE_ID` in its `.env`) and `sudo ./scripts/install-native.sh dbproxy` on each services machine, then
`systemctl enable --now galaxynet-db` and `galaxynet-dbproxy`, and `DB_HOST=127.0.0.1` in the services machines'
`.env`. `install-native.sh db` installs a single database server the same way.

**Ports between the cluster's machines.** Firewall them to the node machines and the services machines only: etcd
and Galera's replication have no passwords of their own.

| Engine | Ports |
|---|---|
| PostgreSQL | 5432 (database), 8008 (Patroni, also checked by dbproxy), 2379 and 2380 (etcd) |
| MariaDB | 3306 (database), 4567 (Galera), 4568 (incremental transfer), 4444 (full transfer), 9200 (health, checked by dbproxy) |

## After installing

1. **Register your nick and become Services Root**, then give other people their own oper logins
   (`./scripts/oper.sh add alice netadmin`): [OPERS.md](../OPERS.md).
2. **Set up mail** so NS can send passwords ([E-mail](../README.md#e-mail-optional)).
3. **Publish the website** on GitHub Pages or your own server ([Website](../README.md#website)).
4. **Schedule backups:** `./scripts/backup.sh` from cron ([Backups](MAINTENANCE.md#backups)).
5. **Run the tests** on a test copy first if you changed anything ([Verification](../README.md#verification)).
