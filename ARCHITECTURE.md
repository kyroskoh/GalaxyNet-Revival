# Architecture

How the parts of GalaxyNet Revival fit together: the IRC servers, services, the database, the web chat and the website. For running them, see the [deployment guide](docs/DEPLOYMENT.md); for everyday tasks, [MAINTENANCE.md](docs/MAINTENANCE.md).

| Part | What it is | Where |
| --- | --- | --- |
| Hubs | UnrealIRCd 6 servers that carry the network between leaves; no clients | `unrealircd/`, `scripts/gen-unreal-topology.sh` |
| Leaves | UnrealIRCd 6 servers that users connect to (`irc.<domain>`) | the same image as the hubs |
| linkd | Links each server to the best hub, and back after a netsplit | `scripts/linkd.py`, in every server container |
| Services | Anope 2.0 with the GalaxyNet module: Q, NS, MS, NOVA, OS | `anope/` |
| services2 | A second services process that stands by and takes over | `anope/failover.sh` |
| Database | PostgreSQL (Patroni and etcd) or MariaDB (Galera), one server or a cluster | `db/` |
| dbproxy | HAProxy that sends services to the database primary | `dbproxy/` |
| Witness | An etcd member that only votes, on a third machine | `db/cluster.sh` |
| Web chat | The Lounge, a gateway from the browser to the servers | `webchat/` |
| Website | Astro and TypeScript, built from `.env` | `web/` |

## One settings file

Everything about the network is in `.env`: its name and domain, every server (`HUBS`, `LEAVES`, `SERVER_<ID>_*`), services, the database, mail, the web chat and the website. It is the same file on every machine. Passwords and keys are in `secrets/` (made by `setup.sh`, copied between machines by `scripts/sync-secrets.sh`). What runs on a machine is in its own `.env.local`, written by `scripts/compose-servers.sh`, which also writes the machine's `docker-compose.override.yml`.

Configuration is generated, not edited: each server's links, listeners and opers come from `scripts/gen-unreal-topology.sh` and `scripts/gen-unreal-opers.sh`, and services' uplinks and rights from `scripts/gen-anope.sh`. Each server's MOTD comes from a template in `unrealircd/conf/motd/` (`scripts/gen-unreal-motd.sh`), with its location from a GeoIP lookup and the opers and channels from the website's `web/src/data/opers.json` and `channels.json`, so the site and the servers show the same. `scripts/reload.sh` regenerates them all and rehashes, without a restart.

## IRC servers and linking

The network is a tree. Hubs link to each other and take servers only; leaves link to one hub; services link to hubs (`SERVICES_HUBS`), never to a leaf. Server links use TLS, and each side checks the other's certificate fingerprint (`*_SPKIFP`).

linkd runs inside every server. It picks the best hub (same region first, then the lowest ping), links to it, and moves back when a better hub returns after a netsplit. When every hub is down, only a network admin may link two leaves; linkd moves them back once a hub returns. The UnrealIRCd module `galaxynet_linkpolicy` decides who may `/CONNECT` and `/SQUIT` what, and the Anope module `galaxynet_serverpolicy` (`OS SERVER`) decides which servers may join at all.

## Services and services2

Services are Anope with `anope/modules/galaxynet.cpp`, which rebuilds the GalaxyNet commands, and `anope/conf/galaxynet.conf`, which maps the old names (Q, NS, MS, NOVA) onto Anope's. As on the old network, two services servers are shown: `services.<domain>` and `services2.<domain>`, with the bots split between them (`SERVICES2_BOTS`). One running process shows both.

With a shared database (`SERVICES_DB=mysql` or `pgsql`), a second process can stand by: `services2`, on another machine. Each process runs Anope only while it holds a lease in the database, renewed every few seconds (`SERVICES_LEASE_TTL`). When the running process stops, or loses the database, the other takes the lease and starts within about 30 seconds; it hands back when the first returns.

## The database

Services keep their data in the database, reached through **dbproxy** on the same machine, which sends them to whichever node takes writes.

- **PostgreSQL:** Patroni runs PostgreSQL on each node and elects the primary through etcd; the other nodes stream from it. When the primary dies, Patroni promotes a replica.
- **Two machines:** the real network has `db-toronto` (primary) and `db-utah` (a live copy). Two etcd members cannot outvote each other, so a **witness**, a third machine with only an etcd member and no database, gives the majority: the side that reaches two of the three machines keeps or takes the primary, and a primary cut off from both stops taking writes. Without a witness, `scripts/db-cluster.sh takeover` does the same by hand.
- **MariaDB:** Galera, where every node takes writes, confirmed on all.

`scripts/db-cluster.sh` manages it: status, switchover, takeover, rejoin, migrating a single database in, and adding nodes. `scripts/firewall.sh` lets only the network's own machines reach its ports.

## The web chat

Browsers cannot open IRC connections, so the web chat is a gateway: The Lounge in public mode, at `WEBCHAT_HOST` (`chat.<domain>`). The browser talks to it over HTTPS; it connects each user to `irc.<domain>` with SSL on 6697, where the round-robin DNS picks the leaf. The leaves trust it through WEBIRC (`WEBCHAT_WEBIRC_PASSWORD`), so each web user shows with their own address, cloaked like everyone's. It stores nothing, and can run on several machines behind the same name.

## The website

`web/` is an Astro site built from `.env`, so it follows the network: its servers, channels, settings and every services command, with services' real replies recorded by `test/commands_test.sh` in `web/src/data/replies.json`. GitHub Pages builds it on every push (`.github/workflows/pages.yml`), or it runs in the `web` container.

## Certificates and mail

Servers use certificates from `scripts/issue-cert.sh` (self-signed or a network CA) or Let's Encrypt (`scripts/letsencrypt.sh`, DNS-01 through the DNS provider's API), kept in `secrets/tls/`; the web chat's certificate comes the same way. Services send mail (registration, lost passwords) through an SMTP relay set up by `scripts/mail.sh`, or into Mailpit for tests.

## Tests

Each part has a test in `test/`, listed in the README's [Verification](README.md#verification). They run on the example network in `.env.example` (one machine: `hub`, `sg1`, `sg2`), never on the real one; the database and web chat tests simulate several machines on one host.
