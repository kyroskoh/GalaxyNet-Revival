# Maintenance guide

The commands for running the network day to day, with Docker and without it ([install-native.sh](DEPLOYMENT.md#quick-start-without-docker)). Run them in the project folder. For setting the network up, see the [deployment guide](DEPLOYMENT.md); for IRC commands as an oper, the [oper guide](../OPERS.md).

## Everyday

| Task | With Docker | Without Docker |
| --- | --- | --- |
| What is running | `docker compose ps` | `systemctl list-units 'galaxynet-*'` |
| Which services process runs, and the failover lease | `./scripts/services-status.sh` | same |
| Follow a log | `docker compose logs -f sg1` | `journalctl -u galaxynet-ircd@sg1 -f` |
| Services' log | `docker compose logs -f services` | `journalctl -u galaxynet-services@services -f` |
| Start everything | `docker compose up -d` | `systemctl start galaxynet-ircd@sg1 galaxynet-services@services` |
| Stop one server | `docker compose stop sg2` | `systemctl stop galaxynet-ircd@sg2` |
| Restart one server | `docker compose restart sg2` | `systemctl restart galaxynet-ircd@sg2` |
| Apply `.env`, secrets or opers changes without restarting | `./scripts/reload.sh` | `./scripts/reload.sh` (it runs `systemctl reload` on each unit) |
| After changing `HUBS`, `LEAVES`, addresses or ports | `./scripts/compose-servers.sh && docker compose up -d --remove-orphans` | |
| Copy `secrets/` to the other machines and reload everywhere | `./scripts/sync-secrets.sh` (see below) | |
| Web chat here or not | `./scripts/compose-servers.sh --webchat` (or `--no-webchat`), then `docker compose up -d --build --remove-orphans` | |
| The database ports only from the network's machines | `sudo ./scripts/firewall.sh install`; after an address changes, `apply` on every machine | |
| What runs on this machine | `cat .env.local` (`LOCAL_SERVERS`, `SERVICES_HERE`, `DB_HERE`) | |

`reload.sh` covers links, listeners, opers, regions, `SERVICES_HUBS` and certificates. Ports, `LINK_*` settings and the services2 or twin names need a restart: `docker compose up -d` (it recreates what changed), or `systemctl restart` without Docker.

### Copying secrets to the other machines

`./scripts/sync-secrets.sh` copies `secrets/` from this machine to every machine in `SYNC_HOSTS` with rsync over SSH, then runs `./scripts/reload.sh` on each one that changed, and here. It logs in only with its own key pair, and never asks for a password.

```sh
./scripts/sync-secrets.sh --setup-key     # once: makes ~/.ssh/galaxynet_sync and installs it (password asked once)
./scripts/sync-secrets.sh --dry-run       # what would change
./scripts/sync-secrets.sh                 # copy and reload
./scripts/sync-secrets.sh --env           # .env too, when it was changed here and not yet pushed
```

| Setting | Meaning | Default |
| --- | --- | --- |
| `SYNC_HOSTS` | ssh targets, comma separated (an alias from `~/.ssh/config` works, for another port) | none |
| `SYNC_PATH` | the project folder on them; a relative path is from that user's home | the same path as here |
| `SYNC_SSH_KEY` | the private key | `~/.ssh/galaxynet_sync` |

The user on the other machine need not be root. It must own the project's `secrets/` there and be allowed to use Docker, which the reload needs. The script checks both and prints the fix:

```sh
sudo chown -R kyroskoh: ~kyroskoh/GalaxyNet-Revival/secrets
sudo usermod -aG docker kyroskoh            # then log in again
```

rsync must be installed on both ends (`apt install rsync`). Files that exist only on the other machine are kept, and `.env.local` is never copied. The private key stays on this machine: whoever holds it can log in to the others, so keep it only on the machine you sync from.

## Opers

```sh
./scripts/oper.sh add alice netadmin            # network admin: prints her password once
./scripts/oper.sh add bob hubadmin hub          # hub admin of hub
./scripts/oper.sh add carol serveradmin sg1     # admin of leaf sg1 only
./scripts/oper.sh add dave helper
./scripts/oper.sh list
./scripts/oper.sh del dave
```

Each change is applied at once (`reload.sh`). Servers on other machines: `./scripts/sync-secrets.sh` copies `secrets/opers.conf` there and reloads them. Roles and rights: [OPERS.md](../OPERS.md#roles).

## MOTD

Each server's MOTD (`/MOTD`, and shown on connecting) is made from a template in `unrealircd/conf/motd/`. A server uses the first of these files that exists:

| File | Used by |
| --- | --- |
| `<id>.motd` (`toronto.motd`) | that server only |
| `hub.motd` or `leaf.motd` | servers with that role; clients only reach leaves |
| `default.motd` | every other server |

Placeholders like `{SERVER}`, `{LOCATION}` and `{CHANNELS}` are filled in per server; the list is at the top of `default.motd`. A line whose placeholder has no value is left out.

* **Location:** with `MOTD_LOCATION=geoip` (the default) each server looks up its machine's public address (`MOTD_GEOIP_URL`, default ipwho.is) and keeps the answer for 7 days. When the lookup fails it uses `SERVER_<ID>_LOCATION`; `MOTD_LOCATION=env` always does.
* **Opers and channels:** from the website's `web/src/data/opers.json` and `web/src/data/channels.json`, the same lists as the Operators and Support pages.

### Setting it up

A server makes its MOTD whenever it starts, so a new server has one from the first start. On a network that was running before the MOTD existed, run this once on **each machine**, after pulling (with `sudo` where your user is not root):

```sh
git pull
./scripts/motd.sh apply            # prints "new MOTD on <id> (<name>)" for each running server
```

Then `/motd` in your IRC client shows it. No restart is needed.

### Changing it

| To change | Edit | Also changes |
| --- | --- | --- |
| The text on the leaves | `unrealircd/conf/motd/default.motd` | |
| The text on the hubs | `unrealircd/conf/motd/hub.motd` | |
| One server only | a new `unrealircd/conf/motd/<id>.motd` (copy `default.motd`) | |
| The opers, and the Contact address | `web/src/data/opers.json` (an oper's `email`, else `<nick>@<domain>`; the site does not show it) | the website's Operators page |
| The channels | `web/src/data/channels.json` (`env` for a channel set in `.env`, `name` for a fixed one) | the website's Support page |

1. Edit the file and preview it: `./scripts/motd.sh show toronto` shows what `toronto` would show, from the files here, and changes nothing.
2. Commit and push.
3. On each machine: `git pull`, then `./scripts/motd.sh apply`.

`./scripts/reload.sh` and a server's restart rebuild the MOTD too, so a server never keeps an old one after a pull and either of these.

### The location

Each server remembers its looked-up location for 7 days, in its data volume. To look it up again at once (after moving a server to another machine, say), on that machine:

```sh
docker compose exec toronto rm -f /opt/unrealircd/data/motd-location.json
./scripts/motd.sh apply
```

If a server shows its `.env` location instead, the lookup failed: `docker compose logs toronto | grep GeoIP` says why. Set `MOTD_LOCATION=env` in `.env` to always use `SERVER_<ID>_LOCATION`, or `MOTD_GEOIP_URL` to use another lookup service that answers JSON with `city` and `country` (`https://ipinfo.io/json`, say).

## Services failover

| Task | Command |
| --- | --- |
| Turn it on | `.env`: `SERVICES_DB=pgsql` (or `mysql`); `./scripts/compose-servers.sh --services both --db` (or services2 on another machine: [deployment guide](DEPLOYMENT.md#quick-start-with-docker)); then `docker compose up -d --build` (with a [database cluster](DEPLOYMENT.md#database-cluster): `COMPOSE_PROFILES=failover,dbcluster`) |
| See who runs | `./scripts/services-status.sh` |
| Planned switch to services2 (maintenance on services) | `docker compose stop services`: services2 takes over within about 30 seconds |
| Switch back | `docker compose start services`: it takes over again (`SERVICES_FAILBACK=yes`) |
| Keep services2 running after a switch | `SERVICES_FAILBACK=no`, then `docker compose up -d services services2` |
| Without Docker | the same with `systemctl stop` or `start galaxynet-services@services` |

`services-status.sh` prints something like:

```
database: pgsql
services: Up 2 hours, Anope running
services2: Up 2 hours, standing by
lease: held by services, 18s left; data imported: yes
```

Good to know:

- **Only one runs at a time.** The other one waits for the lease to run out (`SERVICES_LEASE_TTL`, 20 seconds) before it starts, so they never answer at once.
- **The database must stay up.** Services that cannot renew the lease stop when it runs out, rather than risk two running. Back the database up ([Backups](#backups)), or use a managed one.
- **The first time,** `services` copies its data file into the database, and `services2` waits until it has. Start `services` first.
- **Turning it off:** set `SERVICES_DB=flatfile` and recreate `services`. It goes back to its data file, as it was before the switch: anything changed while on the database stays in the database, and there is no tool yet to copy it back into the file. Take a backup before you switch.

## Database cluster

| Task | Command |
| --- | --- |
| The nodes, who takes writes, and where dbproxy sends services | `./scripts/db-cluster.sh status` |
| PostgreSQL: move the primary (before maintenance on it) | `./scripts/db-cluster.sh switchover db2` |
| Two nodes, the primary's machine is lost: the copy takes over | `./scripts/db-cluster.sh takeover` (on the copy) |
| The old primary is back after a takeover | `./scripts/db-cluster.sh rejoin` (on it); it prints how to move the primary home |
| Copy the single database into the cluster | `./scripts/db-cluster.sh migrate` |
| Add a node | `./scripts/db-cluster.sh add <node> <address>` on every machine |
| Take a node down for maintenance | `docker compose stop db1` (or `dbnode`); the others carry on |
| Bring it back | `docker compose start db1`: it catches up by itself |
| dbproxy's status page | `http://127.0.0.1:8404/` (`DBPROXY_STATS`) |
| Without Docker | `systemctl stop`, `start` or `status galaxynet-db`; `journalctl -u galaxynet-db -f` |

Good to know:

- **Two nodes (Toronto and Utah):** Toronto holds the cluster state. Utah down: nothing to do, it catches up when back. Toronto down: Utah has everything but waits for `takeover`; see [Two machines](DEPLOYMENT.md#two-machines-a-primary-and-a-live-copy). With a witness ([DB_WITNESS](DEPLOYMENT.md#a-witness-automatic-failover-with-two-nodes)), Utah takes over by itself, and Toronto comes back as a replica by itself.
- **Two of three must be up.** With only one node left, PostgreSQL stops taking writes and Galera stops answering (so a split network cannot end up with two databases). Services stop when their lease runs out, and carry on by themselves when a second node is back.
- **MariaDB, after all three were down:** the node that stopped last starts the cluster by itself. If it cannot start, start the cluster from the node with the newest data: run `docker compose exec db2 cat /var/lib/galaxynet-db/mysql-cluster/grastate.dat` on each one, pick the highest `seqno`, then `./scripts/db-cluster.sh bootstrap db2`. The others join it.
- **PostgreSQL, after all three were down:** Patroni starts them again by itself, with the most up-to-date node as the primary.
- **Replacing a node's machine** (its data is gone): start the new one with the same `DB_NODE_ID`; Galera copies everything to it. With PostgreSQL, also remove the old etcd member first: `docker compose exec db1 etcdctl member list`, then `etcdctl member remove <id>`.
- **Backups** work as with one server: `backup.sh` dumps through dbproxy, from the node that takes writes.

## Backups

```sh
./scripts/backup.sh                 # into backups/ (kept out of git)
./scripts/backup.sh /srv/backups
```

It saves the services data, as a copy of `anope.db` (`SERVICES_DB=flatfile`) or a compressed dump of the database (`mysql`, `pgsql`), and `secrets/` with `.env`. Both files hold passwords: keep them private, and off the server. Every night at 03:30, keeping 14 days:

```sh
30 3 * * * cd /srv/GalaxyNet-Revival && ./scripts/backup.sh /srv/backups && find /srv/backups -mtime +14 -delete
```

**Restoring.** Stop services first, so nothing writes while you restore.

| `SERVICES_DB` | Restore |
| --- | --- |
| `flatfile` | `docker compose stop services`, then `docker compose cp backups/anope-<time>.db services:/opt/anope/data/anope.db` and `docker compose start services` |
| `pgsql` | `docker compose stop services services2`, then `gunzip -c backups/anope-<time>.sql.gz \| docker compose exec -T -e PGPASSWORD="$DB_PASSWORD" db psql -h 127.0.0.1 -U anope -q anope`, then start them |
| `mysql` | `docker compose stop services services2`, then `gunzip -c backups/anope-<time>.sql.gz \| docker compose exec -T -e MYSQL_PWD="$DB_PASSWORD" db mariadb -h 127.0.0.1 -u anope anope`, then start them |

Load `DB_PASSWORD` first: `set -a; . secrets/galaxynet.env; set +a`. The dumps replace the tables they hold. Without Docker, run `psql` or `mariadb` against your database server directly, and copy `anope.db` into `/opt/anope/data/` (owner `anope`).

## Mail

```sh
./scripts/mail.sh status                    # the relay in use, the key hidden
./scripts/mail.sh test you@example.com      # a test mail through it
./scripts/mail.sh setup resend --apply      # a new Resend key, asked for (rotate it here after revoking the old one)
 ./scripts/mail.sh setup resend re_... --apply   # or given (the leading space keeps it out of bash's history)
./scripts/mail.sh off --apply               # stop sending mail
```

Setting it up: the [deployment guide](DEPLOYMENT.md#mail-with-resend-and-porkbun).

## Certificates

```sh
./scripts/issue-cert.sh sg1 && ./scripts/reload.sh    # renew sg1's certificate, same key: nothing else changes
./scripts/issue-cert.sh sg3                           # a certificate for a new leaf
./scripts/cert-fingerprints.sh                        # after replacing certificates by hand (CERT_MODE=external)
```

Renew before `CERT_DAYS` runs out (825 days by default). A new key changes the server's fingerprint: then restart the hub as well. More in the README's [TLS certificates](../README.md#tls-certificates).

With Let's Encrypt (`CERT_MODE=acme`, the [Let's Encrypt guide](LETSENCRYPT.md)), cron renews them; by hand:

```sh
./scripts/letsencrypt.sh status            # exit 1: one is past its renewal time; 2: one has expired
./scripts/letsencrypt.sh renew             # what is due, for the leaves running here
./scripts/letsencrypt.sh renew --force sg1 # now
./scripts/letsencrypt.sh revoke sg1 && ./scripts/letsencrypt.sh issue --new-key sg1   # a key was exposed
```

## Upgrading

```sh
git pull
docker compose build                # new images
docker compose up -d                # recreates the containers that changed
```

Without Docker: `git pull`, then `sudo ./scripts/install-native.sh ircd --rebuild` (or `services --rebuild`) and `systemctl restart` the units. Read the [CHANGELOG](../CHANGELOG.md) first: its "Upgrading" notes say when a release needs more than this.

## The website

| Task | Command |
| --- | --- |
| Rebuild after `.env` or text changes | GitHub Pages rebuilds itself on push; your own server: `docker compose --profile web up -d --build web` |
| Preview on your computer | `cd web && npm install && npm run dev` |
| Refresh the services replies and screenshots | `./test/commands_test.sh`, then `cd web && npm run shots` |
| Team names | `web/src/data/staff.ts` |
| Next GalaxySchool class | `web/src/data/school.ts` |
| A new Gazette issue | a Markdown file in `web/src/content/gazette/` |
| The server map (Servers page) | a server's place: its location in `web/src/data/places.json`, or `SERVER_<ID>_COORDS=lat,lon` in `.env`; services: `SERVICES_LOCATION`, `SERVICES2_LOCATION` |
| The guides | the documents themselves (`docs/*.md`, `OPERS.md`, `ARCHITECTURE.md`); which ones and in what order: `web/src/lib/guide-list.mjs` |

### Protected guides and invites

The operations runbooks (architecture, deployment, maintenance, Let's Encrypt) are published under `/guides/` encrypted. A page opens in the browser with the operations password, or with an invite link; anyone else gets only the encrypted text, and the pages are kept out of search engines.

**Once:** make the password and give it to the website's build:

```sh
./scripts/docs-invite.sh password       # adds OPS_DOCS_PASSWORD to secrets/galaxynet.env and prints it
```

Put the same value in the repository's Actions secret `OPS_DOCS_PASSWORD` (Settings > Secrets and variables > Actions), run the *Website* workflow, and copy `secrets/` to the other machines (`./scripts/sync-secrets.sh`). Without the secret, the build leaves the runbooks out; a build on your own server (`docker compose --profile web`) always does.

**Invite links:** for someone without the password, for a while:

```sh
./scripts/docs-invite.sh new --ttl 7d                    # all the runbooks, for 7 days (m, h, d or w)
./scripts/docs-invite.sh new --ttl 12h --page maintenance  # one page (or several: deployment,maintenance)
./scripts/docs-invite.sh list                            # the invites, open or expired
./scripts/docs-invite.sh link <id>                       # the link again
./scripts/docs-invite.sh revoke <id>                     # withdraw one
./scripts/docs-invite.sh prune                           # drop the expired ones from the list
```

The list, `web/src/data/invites.json`, holds only ids, expiry times and pages; each link's secret is made from the password and travels after the `#`, which browsers never send to the server. After `new`, `revoke` or `prune`, commit and push the list: a link works once the website is rebuilt, and a withdrawn one stops opening the rebuilt pages. The browser refuses a link after its expiry time, and the daily build drops expired invites and makes new keys, so an old link opens nothing new. What someone already opened stays in their hands: send links only to people you trust.


## Tests

Run them on a test copy of the network, never on the live one: some empty the services database. They use the example network in `.env.example` (hub, sg1, sg2), not your `.env`. The list and what each checks is in the README's [tests](../README.md#smoke-test) and [Verification](../README.md#verification).

```sh
export GALAXYNET_ENV=.env.example               # the example network
./scripts/compose-servers.sh && docker compose up -d --build
docker compose --profile test run --rm test     # smoke and edge tests
./test/commands_test.sh                         # every services command
./test/failover_test.sh pgsql                   # services2 takes over (or: mysql)
```

## Troubleshooting

| Symptom | Look at |
| --- | --- |
| Services do not link | `docker compose logs services`: the hub must be in `SERVICES_HUBS` and reachable on 7001, and `SERVICES_LINK_PASSWORD` the same on both sides |
| A leaf does not link | `docker compose logs sg1`: a "spkifp mismatch" means its certificate changed; run `./scripts/cert-fingerprints.sh` and `./scripts/reload.sh` |
| services2 never takes over | `./scripts/services-status.sh`: "data imported: no" means `services` has not run on the database yet; start it once |
| Both services stopped | the database is unreachable: `docker compose logs db` (or `./scripts/db-cluster.sh status`), and check `DB_HOST` and `DB_PASSWORD` |
| A cluster node does not join | `docker compose logs db2`: the other nodes' addresses (`DB_NODE_<ID>_ADDRESS`) and ports must be reachable from it |
| Nobody gets mail | `MAIL_MODE` in `secrets/galaxynet.env`; test with the bundled inbox, `./test/mail_test.sh` |
| A user lost their password | `/msg NS LOSTPASS <nick>` mails a code to the registered address (it needs mail: `MAIL_MODE`); if they lost that mailbox too, staff decide case by case |
