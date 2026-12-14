# Server owners guide

How to add servers to the network: on the same machine, or on **another machine running the same Docker setup**. Also
how to turn a leaf into a hub, what to share with another server's owner, and how to firewall the links.
For the oper commands, see [OPERS.md](../OPERS.md).

## How the network fits together

* **Hubs** (`HUBS` in `.env`) route only. They take no clients. The first hub in `HUBS` that is up is the **core**; the
  other hubs link to it. Each hub listens on **7000** for servers, and hubs in `SERVICES_HUBS` also on **7001** for
  services.
* **Leaves** (`LEAVES`) take the users (6667, 6697 SSL). Each leaf links to the best hub: same region first, then the
  lowest ping. Leaves never link to each other, except by a network admin when every hub is down.
* **Services** link only to hubs, never to a leaf.
* Servers recognise each other by **certificate fingerprint** (`<ID>_SPKIFP`), not by a shared password. A server with
  the right name but the wrong key is refused.
* Every server generates its own config from `.env` and `secrets/` when it starts. After a change,
  `./scripts/reload.sh` applies it to the running servers on that machine **without a restart**.
* The network admins also decide **which servers may join at all**: `/msg OS SERVER` (allow and deny lists,
  [OPERS.md](../OPERS.md#server-policy-which-servers-may-join)). Ask them to allow your server if they run in
  ALLOWLIST mode.

Each server has an **id** (`sg1`, `ushub`, ...). Its settings use the id in capitals, `<ID>` (`sg1` → `SG1`):

| Setting (`.env`) | Default | Meaning |
|---|---|---|
| `SERVER_<ID>_NAME` | `<id>.<domain>` | server name |
| `SERVER_<ID>_ADDRESS` | `<id>` (the Docker service name) | how **this machine** reaches it: an IP or DNS name for a server elsewhere |
| `SERVER_<ID>_REGION` | none | region tag (`sg`, `us`, `eu`, ...). Leaves prefer hubs in their own region |
| `SERVER_<ID>_SID` | from the id | UnrealIRCd server id. Set it only if two ids clash (`setup.sh` and `reload.sh` check) |

| Secret (`secrets/galaxynet.env`) | Meaning |
|---|---|
| `<ID>_SPKIFP` | the server's certificate fingerprint, written by `scripts/issue-cert.sh` |
| `SERVER_<ID>_ADMIN_PASSWORD` | the server's own admin login: `/oper serveradmin <password>`, on that server only |

## Add a server on the same machine

Example: a third leaf `sg3`.

1. In `.env`: add it to `LEAVES=sg1,sg2,sg3`, and set `SERVER_SG3_REGION=sg` (optional).
2. Issue its certificate and admin password:
   ```sh
   ./scripts/issue-cert.sh sg3          # writes secrets/tls/sg3.* and SG3_SPKIFP
   echo "SERVER_SG3_ADMIN_PASSWORD=$(LC_ALL=C tr -dc A-Za-z0-9 </dev/urandom | head -c 16)" >> secrets/galaxynet.env
   ```
   With `CERT_MODE=external`, put `sg3.cert.pem` / `sg3.key.pem` in `secrets/tls/` and run
   `./scripts/cert-fingerprints.sh sg3` instead.
3. Give it a container. Create `docker-compose.override.yml` (Docker Compose reads it automatically):
   ```yaml
   services:
     sg3:
       image: galaxynet/unrealircd
       build: ./unrealircd
       restart: unless-stopped
       env_file: ["${GALAXYNET_ENV:-./.env}", ./secrets/galaxynet.env]
       environment: { SERVER_ID: sg3, GALAXYNET_ENV_PATH: "${GALAXYNET_ENV:-.env}" }
       networks: [galaxynet]
       volumes:
         - ./unrealircd/conf:/galaxynet/conf:ro
         - ./scripts:/galaxynet/scripts:ro
         - ./secrets:/galaxynet/secrets:ro
         - .:/galaxynet/project:ro
         - sg3-data:/opt/unrealircd/data
       ports: ["6669:6667", "6699:6697"]
   volumes:
     sg3-data:
   ```
   A hub gets no client ports, only `"127.0.0.1:17003:7000"` (or `7000:7000` if servers elsewhere link to it).
4. Start it and tell the other servers about it:
   ```sh
   docker compose up -d sg3
   ./scripts/reload.sh                  # the hubs learn sg3's fingerprint; sg3 links by itself
   ```
5. Add `sg3` to the DNS round-robin for `irc.<domain>`, and give the owner their login (`scripts/oper.sh add <name>
   serveradmin sg3`, or `SERVER_SG3_ADMIN_PASSWORD`).

## Add a server on another machine

The other machine runs the same repository with Docker, but starts **only its own server**. Example: a leaf `us1` on
`203.0.113.21`, linking to the hub on `198.51.100.10`.

### On the network's main machine (a network admin)

1. In `.env`: add `us1` to `LEAVES`, and set `SERVER_US1_ADDRESS=203.0.113.21` and `SERVER_US1_REGION=us`.
2. Issue its certificate (`./scripts/issue-cert.sh us1`) and admin password (as above). In `CERT_MODE=ca` the network
   CA signs it, so clients trust it too.
3. **Publish the hub's server port** so the new server can reach it: in `.env`, `HUB_SERVER_PORT=7000` (or
   `198.51.100.10:7000`), then `docker compose up -d hub`. Firewall it (below).
4. `./scripts/reload.sh`, so the hub accepts `us1`'s fingerprint.
5. In ALLOWLIST mode: `/msg OS SERVER ALLOW us1.galaxynet.org`.

### What the server's owner gets

Send these over a private channel (not IRC, not e-mail in plain text):

| Item | Why |
|---|---|
| the network's `.env` | names, ids, regions and network settings must be the **same** on every machine |
| `secrets/tls/us1.cert.pem` and `us1.key.pem` | its own certificate. **Only its own key**, never another server's |
| `secrets/ca/ca.crt` (`CERT_MODE=ca`; **not** `ca.key`) | so their users can check the chain |
| a `secrets/galaxynet.env` with **only**: `CLOAK_KEY_1..3`, every `*_SPKIFP`, `SERVER_US1_ADMIN_PASSWORD` | cloak keys must match network-wide; fingerprints pin the links |
| `secrets/opers.conf` (optional) | the named opers, so they can `/oper` on this server too |

Do **not** send `OPER_PASSWORD` (the break-glass network admin login: a server without it simply has no
`/oper admin`), `SERVICES_LINK_PASSWORD` (only hubs that services link to need it), `DIE_PASSWORD` (each server makes
its own if it is missing), SMTP settings or `anope-secrets.conf`.

### On the other machine (the server's owner)

```sh
git clone https://github.com/kyroskoh/GalaxyNet-Revival.git && cd GalaxyNet-Revival
# put .env, secrets/galaxynet.env, secrets/tls/us1.* (and secrets/opers.conf) in place
chmod 700 secrets && chmod 600 secrets/galaxynet.env secrets/tls/*.key.pem
```

In **this machine's** `.env`, point at the servers it links to by their public addresses:

```sh
SERVER_HUB_ADDRESS=198.51.100.10      # every hub it may link to
SERVER_USHUB_ADDRESS=203.0.113.20
```

`SERVER_<ID>_ADDRESS` is the only thing that differs between machines: it says how **this machine** reaches each
server. Everything else in `.env` stays as the network admin sent it.

Create `docker-compose.override.yml` with the server's container, as in *Add a server on the same machine* step 3
(`SERVER_ID: us1`, ports `6667:6667` and `6697:6697`), then start **only that service**:

```sh
docker compose up -d --build us1      # builds the UnrealIRCd image the first time
docker compose logs -f us1            # "linkd: linking us1... to hub...", then "Server linked"
```

The leaf dials the hub on port 7000. The hub does not need to reach the leaf, unless a network admin wants to link it
from the hub side (`/CONNECT us1.galaxynet.org 7000 hub.galaxynet.org`): then publish the leaf's 7000 too
(`LEAF<n>_SERVER_PORT` in the default compose file, or a `7000:7000` port in your override).

### An external hub

The same, with three differences: put the id in `HUBS` (not `LEAVES`); publish its port **7000** to every server that
links to it; and if services should be able to link to it, add it to `SERVICES_HUBS` (on the services machine), publish
its port **7001** to the services machine, and give its owner `SERVICES_LINK_PASSWORD` too.

## Turn a leaf into a hub (or back)

Move its id from `LEAVES` to `HUBS` in `.env`, on **every machine**, then run `./scripts/reload.sh` on every machine.
The server stops taking new clients (its 6667/6697 listeners close; ask the users still on it to reconnect to
`irc.<domain>`), links to the core hub as a hub, and leaves may start using it. To turn it back into a leaf, move the id back. The published client ports in
the compose file stay mapped but nothing listens behind them; remove them when convenient (`docker compose up -d <id>`
after editing).

Where a hub sits in the priority order matters: the first hub in `HUBS` that is up is the core.

## services2 on another machine

With a shared database (`SERVICES_DB=mysql` or `pgsql`, see the README's
[Services failover](../README.md#services-failover)), the standby services process can run on its own machine, so
services survive that machine going down.

1. **Give it the network's settings:** the same `.env`, and a `secrets/galaxynet.env` with `SERVICES_LINK_PASSWORD`
   and `DB_PASSWORD`. Copy `secrets/anope-secrets.conf` too: it holds the services secrets.
2. **Point it at the database:** set `DB_HOST` to the database's address. The database must accept connections from
   both services machines (3306 for MySQL and MariaDB, 5432 for PostgreSQL), and nothing else.
3. **Start only services2:** `docker compose up -d --no-deps services2`, with `COMPOSE_PROFILES=failover`.

It links to the same hubs (`SERVICES_HUBS`), so open port 7001 on those hubs to this machine as well. The hubs already
accept both names, `services.<domain>` and `services2.<domain>`.

## Firewall

| Port | Open to | Why |
|---|---|---|
| 6667, 6697 on leaves | everyone | users |
| 7000 on hubs | the other servers' IPs only | server links |
| 7000 on leaves | the hubs' IPs only, and only if hub-side `/CONNECT` is wanted | |
| 7001 on hubs in `SERVICES_HUBS` | the services machines only (services and services2) | services link |
| 3306 or 5432 on the database | the services machines only | the shared services database (failover) |

Example with `ufw` on a hub: `ufw allow from 203.0.113.21 to any port 7000 proto tcp`. The links are TLS and pinned by
fingerprint either way, but a closed port cannot be probed or flooded.

## Running a server well

* Keep the machine patched, and keep `secrets/` private (`chmod 700`). A leaked key means a new key and certificate:
  the network admin runs `./scripts/issue-cert.sh --new-key <id>`, sends you the new files, and runs
  `./scripts/reload.sh`; the new fingerprint goes to every machine.
* Be reachable: the network admins can make your server stay linked only while one of your opers is online
  (`OS SERVER REQUIREOPER`). With `LINK_REQUIRE_LOCAL_OPER=yes` in your `.env`, your server waits for one of its own
  opers before it links by itself.
* Watch for floods and bots on your server: a server that sends too many connections or floods is reported to the
  network admins, and can be denied automatically (`SERVERPOLICY_FLOOD_ACTION=deny`).
* Before maintenance: `/oper` on your server, `/SQUIT <its hub> :maintenance`. linkd relinks it when it is back.
* `docker compose logs <id>` shows the server and linkd; `/LINKS` and `/MAP` show where it is linked.
