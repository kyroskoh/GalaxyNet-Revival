# Changelog

All notable changes are documented here, following [Keep a Changelog](https://keepachangelog.com/en/1.1.0/) and [Semantic Versioning](https://semver.org/spec/v2.0.0.html). No tagged release has been published yet; deployment tracks `main`.

## [Unreleased]

### Added
- **Website: a server map** on the Servers page: a world map drawn at build time (Natural Earth land from world-atlas, d3-geo; no map service, no script), a marker for each place with servers and a line to the core hub's, and a card per place with its hubs, leaves and services and their roles; a marker links to its card. A place comes from `SERVER_<ID>_COORDS` (new, optional) or the location in `web/src/data/places.json`; the services servers from the new `SERVICES_LOCATION` and `SERVICES2_LOCATION` (Toronto and Salt Lake City here). On a phone the map keeps a readable size and scrolls sideways, starting at the core.
- **Website: Guides** (`/guides/`): the user, channel owners, server owners and oper guides, published from `docs/` and `OPERS.md` (one copy each, `web/src/lib/guide-list.mjs`), and the operations runbooks (architecture, deployment, maintenance, Let's Encrypt) encrypted at build time with `OPS_DOCS_PASSWORD`, opened in the browser with it or with an invite link that expires (`scripts/docs-invite.sh`, list in `web/src/data/invites.json`). The Pages workflow passes the secret and rebuilds daily. Links between documents become links between pages; links to other files of the project become plain text.
- **Server MOTD from a template:** `unrealircd/conf/motd/` holds `default.motd` and `hub.motd` (a server may also have `<id>.motd`, or use `leaf.motd`), with placeholders filled per server by `scripts/gen-unreal-motd.sh` whenever `regen.sh` runs. The location comes from a GeoIP lookup of the machine (`MOTD_LOCATION`, `MOTD_GEOIP_URL`), cached 7 days, else `SERVER_<ID>_LOCATION`. The opers and channels come from the website's new `web/src/data/opers.json` and `web/src/data/channels.json`, which the Operators and Support pages read too. `scripts/motd.sh show <id>` previews, and `scripts/motd.sh apply` applies without a restart. See docs/MAINTENANCE.md, "MOTD".
- **Web chat themes:** the web chat now follows the device by default, light (The Lounge's Default) or dark (Morning) as the device is set, through a new "Automatic (light or dark)" theme. A new **Night** theme is darker than Morning, text boxes included. Settings > Appearance offers Automatic, Default, Morning and Night. The packages live in `webchat/lounge/<package>/`, and `webchat/entrypoint.sh` installs every one at each start.
- **Website: the Connect buttons choose for you** (the header, the home page's two, and Connect and apply on the bot-flag page). Phones, tablets, macOS and Linux open the web chat. Windows opens mIRC through `irc://<irc host>:+6697` (the `+` means SSL), and goes to the web chat after 1.5 seconds when nothing opens the link. Without JavaScript, or with no `WEBCHAT_HOST`, the buttons keep their `ircs://` link. macOS and Linux clients are on the roadmap.
- **`scripts/firewall.sh`:** the database ports only from the network's own machines. It writes iptables' `DOCKER-USER` chain (Docker publishes ports past ufw): an ACCEPT for every machine in `.env` (`SERVER_<ID>_ADDRESS`, `DB_NODE_<NODE>_ADDRESS`, `FIREWALL_PEERS`), then a DROP. `install` also applies it at every boot through a systemd unit, from saved addresses, with no DNS needed; `show`, `apply` and `off`. A name that does not resolve, or no machine at all, stops it before anything changes. Settings `FIREWALL_PEERS`, `FIREWALL_PORTS`, `FIREWALL_INTERFACE`.
- **A witness for the database cluster (`DB_WITNESS`):** a third machine that only votes (an etcd member, no database, no secrets), set up with `scripts/compose-servers.sh --db-witness`. With it, two PostgreSQL nodes fail over by themselves: the side that reaches two of the three machines keeps or takes the primary, and a primary cut off from both stops taking writes. `db-cluster.sh status` lists the members of the cluster state; `takeover` is refused while they can decide. `.env` adds `db-witness` at `tnahosting.layeredserver.com`.
- **Web chat (`webchat/`):** The Lounge in public mode at `WEBCHAT_HOST` (`chat.galaxynet.cc`), started with `scripts/compose-servers.sh --webchat` on any machine. From the browser over HTTPS, it connects each user to `irc.<domain>` with SSL on 6697 (the round-robin DNS picks the leaf), with the server, port and SSL locked. The leaves accept it through WEBIRC (`WEBCHAT_WEBIRC_PASSWORD`, made by `--webchat`), so users show with their own address. Its certificate comes from `letsencrypt.sh issue webchat <name>`; `reload.sh` restarts it on a new one. The website links to it. Settings `WEBCHAT_*` in both `.env` files.
- **`scripts/sync-secrets.sh`:** copies `secrets/` (and with `--env`, `.env`) to the machines in `SYNC_HOSTS` with rsync over SSH, then runs `reload.sh` on each one that changed and on this machine. `--setup-key` makes a key pair for it (`SYNC_SSH_KEY`, default `~/.ssh/galaxynet_sync`) and installs it on the machines; every run then logs in with that key only and never asks for a password. `--dry-run` shows what would change. New settings `SYNC_HOSTS`, `SYNC_PATH` and `SYNC_SSH_KEY`; `.env` sends Toronto's secrets to Utah.
- **Database replication across two machines:** with `DB_CLUSTER=cluster` and one node per machine (`scripts/compose-servers.sh --db-node <node>`), PostgreSQL runs a primary (Toronto) and a live copy (Utah), with dbproxy on each services machine. The cluster state is on the first node only (`DB_ETCD_NODES`), so a split cannot make two primaries. `db-cluster.sh takeover` makes the copy the primary when the primary's machine is lost; the old primary then waits until `db-cluster.sh rejoin`. `db-cluster.sh migrate` copies the single database into the cluster, and `db-cluster.sh add <node> <address>` grows it to three nodes, which fail over by themselves. `.env` now describes the real network this way. A machine with a node and no IRC server needs no server ids.
- **`NOVA FORCEREGISTER <#chan> [#chan ...] <rnick>`:** network admins (Services Administrator, `nova/forceregister`) register one or more channels to a registered nick at once, with no application, supporters, or limits on pending and rejected applications. The owner gets a memo and the registration mail; a pending application for one of the channels is closed and its applicant told. Registered and invalid channels are reported and skipped.
- **Servers from `.env`, on any number of machines:** `scripts/compose-servers.sh` writes the server containers (`docker-compose.override.yml`) for the servers in `HUBS`/`LEAVES` that run on this machine, with any ids (`hub-na`, `toronto`, ...), and says in `.env.local` which of services, services2 and the database run here (`--services services|services2|both|none`, `--db`). `.env` is the same file on every machine: servers on one machine reach each other inside Docker, the others by `SERVER_<ID>_ADDRESS`. Ports: `SERVER_<ID>_PORTS`. `setup.sh` runs it.
- **`SERVER_<ID>_LOCATION`**: where a server is (Toronto, Salt Lake City), shown in `/LINKS` and on the website.
- **Mail guide:** `docs/DEPLOYMENT.md` sets up sending through Resend's SMTP relay (DKIM and DMARC for the domain) and receiving through Porkbun's free forwarding, with the DNS records, checks, common failures, and what Brevo and SMTP2GO need before they send.
- **`scripts/mail.sh`:** `setup resend|brevo|smtp2go|custom` writes the SMTP settings to `secrets/galaxynet.env`, with the key given after the provider or with `--key`, read from `--key-file`, or asked for without showing it; `--apply` restarts services; `test <address>` sends a mail the way services do and says why it was refused; `status` and `off`.
- **`.env.example`**: every setting at its default, for a new network or another machine; `setup.sh` copies it when `.env` is missing, and `scripts/check-env.sh` (a check on every pull request) keeps it in step with `.env`.
- **Let's Encrypt certificates:** `CERT_MODE=acme` and `scripts/letsencrypt.sh` (`renew`, `issue`, `status`, `revoke`, `cron`) get and renew certificates from Let's Encrypt, ZeroSSL or a private ACME CA with the DNS-01 challenge. Each server keeps its own key, so its fingerprint stays the same; shared keys, private names and IP addresses are refused or left out; a failed try backs off and never touches the certificate in use. Guide: `docs/LETSENCRYPT.md`; test: `test/letsencrypt_test.sh` (against Pebble).
- **Cservice by services:** what Cservice staff used to do by hand, NS now does, as on the old Cservice pages:
  - **`NS LOSTPASS <nick>`** mails a code to the registered address (never shown to the asker); the code, within an hour, gives a new password. One code per 10 minutes.
  - **`NS EMAIL <address>`** moves a nick to a new address once the code sent there is confirmed (`EMAIL CONFIRM <code>`); free mail is refused, and the old address is told.
  - **`NS CHANGENICK`** moves a registration, with every channel access (owner, levels, AOP), to the nick in use; the old nick is released.
  - **`NS BOTFLAG`**: owners apply for their bot (registered with the owner's address, one per person); Cservice staff approve, reject or remove. A flagged bot shows `[BOT]` in `NS INFO` and gets the bot mode on login.
  - **NOVA:** a rejected channel may be applied for again after 14 days (`nova_reapply_wait`), and `STATUS` says why and from when.
  - Mail texts `lostpass_*`, `newemail_*` and `oldemail_*` in `galaxynet.conf`; `test/cservice_test.sh`.
  - **`Q TRANSFER <#chan> <nick>`** hands a channel on: the channel must be 60 days old (`TRANSFER_MIN_AGE`) and the new owner already at 499 (`TRANSFER_LEVEL`). The new owner accepts, staff approve or reject (`TRANSFER LIST`), and the old owner keeps 499.
  - **`Q SPAM`** for Spam-Com: `WARN`, `NOOP` (the owner can't turn it off), `SUSPEND` and `LIFT`, each with a memo to the owner pointing to `SPAM_CHANNEL`; `Q SPAM <#chan>` shows a channel's record and `SPAM LIST` every channel acted on. A new oper role, `spamcom` (`scripts/oper.sh`), gives it to helpers; hub and network admins have it.
  - **`OS TRAINING`** for helper training: staff add a trainee with a mentor (an oper) for 14 days, the mentor and staff keep notes, and staff give the result (`PASS`, `FAIL`, or `PROBATION` for 14 more days). Only opers see the records; the mentor is told the result, the trainee isn't.
- **Trial links:** `OS SERVER TRIAL [+period] <server>` lets a new server link for `SERVERPOLICY_TRIAL_PERIOD` (30 days), in ALLOWLIST mode too, only while one of its own opers is online; flooding denies it at once. `TRIAL PASS` allows it for good and `TRIAL FAIL` denies it; a trial that runs out with no decision is dropped and the opers are told.
- **services2:** as on the old network, two services servers are shown: `services.<domain>` with NS, Q, OS and Global, and `services2.<domain>` with MS and NOVA (`SERVICES2_NAME`, `SERVICES2_BOTS`). `/msg MS@services2.<domain>` works like `/msg NS@services.<domain>`. One services process shows both; empty `SERVICES2_BOTS` keeps a single server.
- **Twins:** NS2, Q2, MS2 and NOVA2 answer every command their bot does, each from the other services server, so `/msg Q2 OPME #chan` works like `/msg Q OPME #chan`. Q2 also stands in for Q in a registered channel Q is not in, and leaves when Q is back (`SERVICES_TWINS`, `SERVICES_TWIN_SUFFIX`; the IRC servers reserve the twins' nicks).
- **Services failover:** with `SERVICES_DB=mysql` or `pgsql`, a second services process (the `services2` container) shares the data and takes over within about 30 seconds when the first one stops, and hands back when it returns (`SERVICES_PREFERRED`, `SERVICES_FAILBACK`, `SERVICES_LEASE_TTL`). Only one runs at a time, through a lease in the database. The existing data file is imported the first time.
- **MySQL, MariaDB and PostgreSQL:** a bundled database image (`db/`, profile `db`) for either, or your own server (`DB_HOST`, `DB_PORT`, `DB_NAME`, `DB_USER`, `DB_PASSWORD`). `anope/modules/m_pgsql.cpp` adds PostgreSQL to Anope 2.0, which has MySQL and SQLite only. `setup.sh` now writes a `DB_PASSWORD`.
- **Tests:** `test/failover_test.sh mysql|pgsql`; `commands_test.sh` checks which server each bot sits on.
- **Database clusters:** `DB_CLUSTER=cluster` runs the shared database on three nodes: PostgreSQL with Patroni and etcd, which promotes a standby when the primary dies (synchronous with `DB_SYNC=yes`), or MariaDB Galera. Services reach it through `dbproxy` (HAProxy), which follows the node that takes writes. `scripts/db-cluster.sh` sets it up (`init`, `up`, `node`, `status`, `switchover`, `bootstrap`); compose profiles `dbcluster` (three nodes on one machine), `dbnode` (one per machine) and `dbproxy`.
- **Services ride out a database failover:** with a cluster the lease is 30 seconds, and when the database is back after an outage services write everything again, so changes made meanwhile are kept.
- **Deployment and maintenance guides:** `docs/DEPLOYMENT.md` (the recommended layout, its settings, and quick starts with and without Docker) and `docs/MAINTENANCE.md` (everyday commands, failover, backups, certificates, upgrades, troubleshooting).
- **Without Docker:** `scripts/install-native.sh ircd|services|db|dbnode|dbproxy` builds UnrealIRCd or Anope into `/opt` as the images do, or sets up the database, a cluster node or dbproxy, and adds the systemd units `galaxynet-ircd@<id>`, `galaxynet-services@services|services2`, `galaxynet-db` and `galaxynet-dbproxy`.
- **Helpers:** `scripts/services-status.sh` (which services process runs, and the lease) and `scripts/backup.sh` (the services data as a file copy or database dump, and `secrets/`).
- **Settings:** `DB_MYSQL_PUBLISH` and `DB_PGSQL_PUBLISH` publish the bundled database for services2 on another machine (127.0.0.1 by default). `DB_HOST` now defaults to `db`, or `dbproxy` with a cluster, and `SERVICES_LEASE_TTL` to 20 seconds, or 30 with a cluster.

### Changed
- **Website: the Servers page shows only the leaves people connect to:** hubs take no clients, so they are off the server map (and with them the core marker and the lines to it) and the page's Hubs list is gone. The services servers are off it too, and the settings `SERVICES_LOCATION` and `SERVICES2_LOCATION` are removed. The map and its cards show each place's leaves only. The Operators page still lists every server with its admin.
- **Website: no links to the source:** the footer's "Source code" link and its setting `SITE_SOURCE_URL` are gone; the Servers page and the Gazette link to the server owners guide on the site. The server owners and deployment guides say to ask the network admins for the project instead of cloning it.
- **Docs: the MOTD:** docs/MAINTENANCE.md says how to set it up on a running network, what to edit for each change, and how to look the location up again; README (scripts), ARCHITECTURE and SERVER-OWNERS mention it.
- **MOTD contact:** the Contact line (`{CONTACT}`) gives the server admins' addresses, else the network opers', else `ADMIN_EMAIL`. An oper's address is `email` in `web/src/data/opers.json`, else `<nick>@<domain>` (Kyros: kyros@galaxynet.cc). The website does not show it.
- **Website: the Support page lists #Cservice, #Help and #Outerlimits**, from `web/src/data/channels.json`; #GalaxySchool and #Spam keep their own pages.
- **Website: Kyros is listed as Founder of every team** (Net-Com, Cservice, the helpers, Spam-Com, GalaxySchool, the Gazette and Web-Com), on the Committees page and each team's own page. A team with members now shows its remaining open seats after them, up to three.
- **Website: the Operators page lists every server and its admin:** the hubs and leaves from `.env` with their place, and both services servers, each with its admins from `serverOpers` in `web/src/data/staff.ts`. Kyros is server admin of `hub-na`, `hub-na2`, `toronto` and `utah`, and kyroskoh of `services` and `services2`. A server without an admin shows an open seat. Below, under Network-wide, Kyros is Network admin.
- **Website: the web chat in "Pick your client":** with `WEBCHAT_HOST` set, a "Your browser" card comes first, with an **Open the web chat** button, and the four clients sit two by two (one column on phones). The sentence it replaces ran into the one before it ("SSL on.No client?"). The note on self-signed certificates now says it is about IRC clients.
- **Documentation:** every Markdown file follows one style, with paragraphs and list items on one line and tables with `| --- |` separators. The README has an up-to-date status table, the web chat in its features, the network diagram and its own section, a repository layout table, a Support section and a footer. New [ARCHITECTURE.md](ARCHITECTURE.md) explains how the parts fit together. The user and server owner guides, the Connect lesson, the ROADMAP and CREDITS cover the web chat, the witness and the software they use.
- **`sync-secrets.sh` with a user other than root:** `SYNC_PATH` may be relative to that user's home, and before copying the script checks that the user owns `secrets/` there and can use Docker for the reload, printing the command that fixes each. `.env` syncs to `kyroskoh@hub-na2.galaxynet.cc`, folder `GalaxyNet-Revival`.
- **Website: connecting with SSL.** The home page, the servers page and the Connect lesson give port `+6697` (the `+` turns SSL on in mIRC), with the line for mIRC, HexChat, irssi and WeeChat, how to keep it in mIRC, and how to check SSL with `/whois`. With self-signed or network-CA certificates (`CERT_MODE`), the home page says what the certificate warning means. `docs/USERS.md`, the README and OPERS.md use `+6697` too.
- **The network is now Toronto and Salt Lake City** (`.env`): hubs `hub-na` (core) and `hub-na2`, leaves `toronto` and `utah`, services and PostgreSQL in Toronto, services2 in Salt Lake City. The one-machine example (hub, sg1, sg2) lives in `.env.example`, which the tests use (`test/env.sh`).
- `docker-compose.yml` has no fixed `hub`, `sg1` and `sg2` containers any more: `compose-servers.sh` writes them.
- A server's description is now "<network> <location> (<role>, <region>)", e.g. `GalaxyNet Toronto (hub, na)`, instead of "<network> <region> <network location> (<role>)"; the website lists leaves by their location.
- The network's domain is now **galaxynet.cc** (`NETWORK_DOMAIN`), and the website's address `https://www.galaxynet.cc` (`SITE_URL`). The guides' examples use it; the history keeps galaxynet.org, the original network's domain.
- The website workflow builds for wherever GitHub Pages serves the site, and warns while `SITE_URL` in `.env` names a custom domain that is not active yet, so the site never breaks while the domain is set up.
- `MS EMAIL` now changes the address the same way as `NS EMAIL` (confirmed, no free mail). The hidden `MS SETMAIL` and `NS SET PASSWORD` are gone: they skipped those checks and `PASS`'s old-password check.
- The website's Cservice pages and bot flag page describe the services commands instead of mailing Cservice.
- `scripts/reload.sh` also reloads `services2`, and the systemd units when run without Docker.
- NS's reminder on a registered nick says `/msg NS AUTH nick password`, as GalaxyNet did, instead of `IDENTIFY` (which still works).

### Upgrading
- Run `./scripts/compose-servers.sh` once (with `--services` and `--db` as this machine needs), then `docker compose up -d --remove-orphans`. The containers keep their names and data volumes (`hub-data`, ...); the former `HUB_SERVER_PORT` and `LEAF<n>_*` port settings still apply to `hub` and `sg<n>`.
- Rebuild the images (`docker compose build`) and recreate the hubs and leaves (`docker compose up -d`): they learn the services2 name. Nothing else changes until you set `SERVICES_DB`.

### Fixed
- **Web chat on phones:** a small package in `webchat/lounge`, copied in by `webchat/entrypoint.sh` at every start, adds a stylesheet to The Lounge under every theme. Text boxes are 16px on phones and tablets, so Safari no longer zooms the page in when you tap one (The Lounge turns pinch-zoom off, so it stayed zoomed), and the connect form's labels no longer wrap.
- **Oper passwords in the generated server configs are argon2 hashes:** `OPER_PASSWORD` and each server's admin password were written in plaintext, and every rehash advised against it. UnrealIRCd hashes them as the configs are generated (`topo_oper_password` in `scripts/topology.sh`); a password that is a hash already is kept.
- **`reload.sh` applies changes to `unrealircd/conf/common.conf` and `server.conf`:** they were copied only when a server's container started.
- **No advice about port 6667 at each rehash:** it stays open without TLS on purpose, for older clients (`set::best-practices::listen-tls-only no`). The advice about an untrusted certificate stays until the servers use Let's Encrypt.
- **The web chat image did not build:** The Lounge 4.5.2 installs a dependency from GitHub, which needs git (now installed, over HTTPS) and cannot be built by `npm install -g`; it is now installed into `/opt/thelounge`.
- **`reload.sh` stopped reloading the servers after `firewall.sh install`:** it took the `galaxynet-firewall` unit for a server installed without Docker. It now looks only for the server and services units that `install-native.sh` makes.
- **The web chat's certificate needed `CERT_MODE=acme`:** `letsencrypt.sh issue webchat <name>` now works while the servers keep their own certificates, and `renew` includes it on a machine that runs the web chat.
- **`docker compose up -d --build` with two servers on one machine** failed with "failed to execute bake": both built the same image at once. `scripts/compose-servers.sh` now lets the first server build it and the others use it; run the script again to rewrite `docker-compose.override.yml`.
- A leaf on another machine could not link to a hub there: linkd's latency probes counted against the hub's limit of 3 unknown connections per IP. Hubs, which take servers only, now allow 20.
- linkd named the wrong hub in "link to ... failed"; scripts accept `GALAXYNET_ENV` without a leading `./`.
- The website workflow builds a custom domain's links with `https://` and no longer warns that `http://www.<domain>` differs from `SITE_URL`: Pages reports `http://` until HTTPS is enforced.
- A renewed certificate is applied by `scripts/reload.sh`: `regen.sh` now copies it into the server, only when it matches its key, and reloads TLS. Before, a server kept its old certificate until it restarted.

## [0.9.0] - 2026-12-14

### Added
- **Website sections:** the original sites' sections, in the revival's own words and one dark design, each with one nod to its original:
  - **Network:** history, servers by region (numbered .01, .02), policy, committees, operators and support.
  - **Cservice:** six numbered services (rejected channels, lost password, channel transfer, email changes, nick changes, bot flags) and the helpers page, with slanted tabs, recruitment open or closed (`HELPERS_RECRUITING`), rules, training and guides for mentors and trainees.
  - **Spam-Com:** what counts as spam, reporting in `SPAM_CHANNEL`, what happens to channels that spam, questions.
  - **GalaxySchool:** lessons as Markdown (connect, your nick, your channel, IRC basics), the next class from `web/src/data/school.ts`, and a star band drawn at build time.
  - **Gazette:** one Markdown file per issue with an archive, under a vertical issue tab. Issue 1 is out.
  - **Teams:** names go in `web/src/data/staff.ts`; a team without names shows open seats.
- **Every command, checked and shown:** `test/commands_test.sh` sends every Q, NS, MS and NOVA command as the right person and checks each reply. The services page shows what services really answered, and `npm run shots` draws one screenshot per command into `docs/screenshots/`.
- **Branding in `.env`:** `SITE_NAME`, `SITE_LOGO`, `SITE_FAVICON`, `SITE_TAGLINE`, `SITE_LEAD`, `SITE_DESCRIPTION`, `SITE_ACCENT`, `SITE_HEADING_FONT`, `SITE_HEADING_FONT_CSS`, `SITE_FOOTER_NOTE` and `SITE_SOURCE_URL` change the website's name, logo, words, accent colour and heading font. Button text on the accent stays readable by itself, and the build warns about an accent below 4.5:1 contrast.
- **Settings:** `SPAM_CHANNEL` (`#Spam`), `SCHOOL_CHANNEL` (`#GalaxySchool`) and `HELPERS_RECRUITING` (`no`).
- **Documentation:** `ROADMAP.md`, `CONTRIBUTING.md`, `SECURITY.md`, `AGENTS.md` and `docs/SCREENSHOTS.md`; the README has badges, a status table and a documentation index.

### Changed
- The top menu is Connect, Services, Cservice, School, Gazette and Network. The channel guide, guidelines and bot flag pages sit under Cservice.

### Fixed
- **`NS PASS <old> <new>` checks the old password.** It used to set the new one whatever the old one was. A wrong old password now answers "Password incorrect." and counts as a bad password.

## [0.8.0] - 2026-12-14

The network's website.

### Website (`web/`)
- Astro and TypeScript, static output: the home page walks a newcomer through connecting, registering a nick, joining a channel and running one, with NS's real replies; a searchable reference of every Q, NS, MS and NOVA command (the search sits in the address, `?q=`); the channel owners guide; the user guidelines; bot flag requests; a 404 page.
- Built from the network's own `.env`: name, domain, `irc.` address, leaves, channels, contact addresses and the nick expiry all follow it.
- Hosting: locally (`npm run dev`), GitHub Pages (`.github/workflows/pages.yml`), or the new `web` service in `docker-compose.yml` (profile `web`, nginx).
- Dark design with 4.5:1 contrast, 44px targets, visible keyboard focus and reduced motion.

### Mail
- `GUIDELINES_URL` and `BOTFLAG_URL` now default to the website's pages (`https://<WEBSITE_URL>/guidelines/` and `/botflag/`) instead of the old `cservice.<domain>` PHP addresses.

### Upgrading from 0.7.0
- Set `WEBSITE_URL` in `.env` to where the site lives, so the mails link to it.
- For GitHub Pages: Settings > Pages > Source: GitHub Actions.

## [0.7.0] - 2026-12-14

Nicks expire after 90 days without a login; network admins can keep a nick forever, and users can apply for it. A bundled Mailpit inbox to test mail.

### Nick expiry
- A registered nick is removed when nobody has logged in to it (AUTH) for `NICK_EXPIRE` (default **90d**, was 30d). Logging in, or staying connected while logged in, restarts the period. `EXPIRE_CHECK_INTERVAL` sets how often services check (default 30m).
- **`NS PERM`**: users `APPLY <reason>`, see `STATUS` (pending, or when each nick expires) and `CANCEL`. Network admins (Services Administrator, Services Root) `LIST`, `APPROVE` / `REJECT` with a memo to the user, and `ADD` / `DEL` any nick. Hub admins, server admins, helpers and users are refused. `DEL` gives the nick a fresh period.
- New applications and decisions are logged to the oper channel.

### Mail
- Mailpit in `docker-compose.yml` (profile `mail`): a local SMTP server with a web inbox (`MAILPIT_UI_PORT`, default 127.0.0.1:8025). README: how to test with it, and how to send real mail through a relay such as Brevo or SMTP2GO.
- `test/mail_test.sh`: registers a nick, reads the password from the received mail, logs in with it, checks memo forwarding by mail. It leaves your mail settings as they were.

### Tests
- `test/perm_test.sh` (54 checks) with a real expiry on a 2-minute test timer. Smoke, edge and link tests pass.
- The tests that restart services now wait until NS answers, and no longer recreate the hub (`--no-deps`).

### Upgrading from 0.6.0
- Rebuild the services image (`docker compose up -d --build services`).
- Nicks now last 90 days instead of 30: set `NICK_EXPIRE` in `.env` to keep another value.

## [0.6.0] - 2026-12-13

More than one hub, with automatic linking by region and ping. Oper roles you can grant per person. Network admins decide which servers may join. Guides for every kind of user.

### Network and linking
- **Several hubs** (`HUBS=hub,ushub` in `.env`, priority order): the first hub that is up is the core, the others link to it. Every server is described by an id and `SERVER_<ID>_NAME / _ADDRESS / _REGION / _SID`, and all configs are generated from that, so adding a server no longer means editing `.conf` files.
- **linkd** runs next to every UnrealIRCd and links it by itself: leaves to the best hub (same region, then the lowest ping, random on a tie), hubs to the core. After a netsplit it relinks, moves leaves to a better hub and hubs back under the core when they return (`LINK_AUTOCONNECT`, `LINK_OPTIMIZE`, `LINK_REQUIRE_LOCAL_OPER`, timers). A link that keeps failing is retried less and less often (`LINK_MAX_BACKOFF`).
- **Emergency leaf-to-leaf links**: only a network admin, only by hand; linkd moves the leaves back to a hub once one is reachable.
- **Turn a leaf into a hub** by moving its id from `LEAVES` to `HUBS`.
- **Services link only to hubs** (`SERVICES_HUBS`, default all hubs, tried in order), never to a leaf.
- **`scripts/reload.sh`** applies changes to `.env`, `secrets/galaxynet.env` and `secrets/opers.conf` to the running servers and services without restarting them.
- **External servers** running the same Docker setup on other machines: see `docs/SERVER-OWNERS.md`. A server no longer needs `OPER_PASSWORD` (without it there is no break-glass `/oper admin` on that server) or `SERVICES_LINK_PASSWORD` (only hubs that services link to need it), so another server's owner gets only what their server needs.

### Opers
- **Oper roles** with `scripts/oper.sh add <name> netadmin | hubadmin <hubs> | serveradmin <servers> | helper`: one login per person, argon2-hashed, applied at once. Each role also gets matching services rights when that nick AUTHs (Services Administrator / Services Operator / Helper).
- **Hub admins** may link and unlink only their hubs and the servers directly under them. **Server admins** may only link their own server to a hub (UnrealIRCd module `third/galaxynet_linkpolicy`).
- **Every oper can use WALLOPS**, helpers included.

### Server policy (`/msg OS SERVER`, network admins)
- **Deny list** with categories (malicious, low security, flooding/botting, other) and **allow list**, both with wildcards, several masks at once and optional expiry. A deny wins over an allow.
- **MODE OPEN** (everything but denied servers) or **MODE ALLOWLIST** (only allowed servers; switching allows the servers linked at that moment).
- A refused server is split off and services hold its name. Services and their uplink hub cannot be denied; a hub with servers behind it needs `FORCE`.
- **REQUIREOPER**: a server may stay linked only while one of its own opers is online.
- **Flood/bot detection**: too many connections or "Excess Flood" quits from one server in a minute warns the opers, or denies the server (`SERVERPOLICY_*` in `.env`).

### Guides
- `docs/USERS.md`, `docs/CHANNEL-OWNERS.md`, `docs/SERVER-OWNERS.md`, and a rewritten `OPERS.md`.

### Tests
- `test/multihub_test.sh` (15 checks) and `test/policy_test.sh` (44 checks), plus the existing smoke (66), edge (175) and link (19) tests on the new layout.

### Upgrading from 0.5.0
- The server configs are generated now: `unrealircd/conf/hub.conf` and `leaf.conf` are gone, replaced by `server.conf` plus generated parts. Each container needs `SERVER_ID` (`docker-compose.yml` sets it); the old `LEAF_NUMBER` and `SERVER_CONF=hub.conf` still work.
- `.env`: `HUB_NAME` / `HUB_ADDRESS` and `LEAF<n>_NAME` / `LEAF<n>_ADDRESS` still work, but the new names are `SERVER_<ID>_NAME` / `SERVER_<ID>_ADDRESS`. Add `HUBS`, `LEAVES` and the regions from the new `.env`.
- `secrets/galaxynet.env`: rename `LEAF<n>_ADMIN_PASSWORD` to `SERVER_SG<n>_ADMIN_PASSWORD` (the old name still works). The leaf admin login is now `/oper serveradmin` (`leafadmin` still works).
- `secrets/` is mounted into the containers as a folder, and the project folder read-only (for `reload.sh`).
- The services `uplink` is generated from `SERVICES_HUBS`; an `uplink` block in `secrets/anope-secrets.conf` is ignored.
- Rebuild both images (`docker compose up -d --build`): UnrealIRCd gets the link-policy module and Python for linkd, Anope the server-policy module.

## [0.5.0] - 2026-12-13

TLS certificates from your own CA, or from any trusted CA, with SANs. The hub takes no clients. Oper roles for linking. An oper guide.

### Network and linking
- **The hub takes no clients**: no ports 6667/6697, only 7000 (leaves) and 7001 (services). Users connect to `irc.<domain>` or a leaf. Leaf ports are set in `.env` (`LEAF<n>_PORT`, `LEAF<n>_TLS_PORT`, optionally `IP:port`).
- **Network admins** (`/oper admin`, on any leaf) can link and unlink any server: from the leaf side, or from the hub side (`/CONNECT <leaf> 7000 <hub>`, where the hub dials the leaf on its private port 7000).
- **Leaf server admins** (`/oper leafadmin`, password `LEAF<n>_ADMIN_PASSWORD`) work only on their own leaf, and can link or unlink only that leaf to the hub (`locop` rights).
- `LINK_AUTOCONNECT=yes|no`, plus `HUB_ADDRESS` and `LEAF<n>_ADDRESS`, in `.env`.
- **Services link**: network admins can `/SQUIT` services, and services come back by themselves. A Services Root can keep a server off the network with `OS JUPE`. `SERVICES_RETRYWAIT` sets the relink delay after a split.
- **[OPERS.md](OPERS.md)**: the oper guide.
- `test/link_test.py` tests all of the above.

### Fixed
- **Services lost data when unlinked.** Anope exits without saving when the hub sends it ERROR (`/SQUIT services`), so every registration since the last periodic save was lost. The GalaxyNet module now saves on every shutdown.

### Added
- **`CERT_MODE`** in `.env`:
  - `selfsigned` (default)
  - `ca`: a network CA in `secrets/ca/` signs every certificate. It is created by `setup.sh`, or you can bring your own trusted, company or intermediate CA, including `chain.pem`
  - `external`: certificates from a public CA such as Let's Encrypt
- **SANs** on every certificate: the server's name, `IRC_HOSTNAME` on leaves, `*.<domain>` with `CERT_WILDCARD=yes`, and any names or IPs in `CERT_EXTRA_SANS`.
- **`scripts/issue-cert.sh`** issues or renews a certificate for a hub, a leaf or any host on the domain. It keeps the key on renewal, so the pinned fingerprint doesn't change, and updates `*_SPKIFP` itself. `--new-key` replaces the key.
- **`scripts/cert-fingerprints.sh`** shows the certificates and writes their fingerprints, for external certificates.
- When the CA is an intermediate, servers send it (and `chain.pem`) with their certificate, so clients only need to trust the root.
- `CERT_KEY_TYPE` (`ec` / `rsa`), `CERT_DAYS` (default 825), `CA_NAME`, `CA_DAYS`.

### Changed
- `setup.sh` issues the hub and leaf certificates through `issue-cert.sh`. Server certificates now last 825 days by default instead of 3650, so that clients accept them.

### Upgrading from 0.4.0
Run `docker compose up -d --build`. To use the leaf admin logins, add `LEAF1_ADMIN_PASSWORD=` and `LEAF2_ADMIN_PASSWORD=` (with passwords) to `secrets/galaxynet.env`. Without them, `/oper leafadmin` is disabled. Existing certificates and fingerprints keep working. To move to a CA, set `CERT_MODE=ca` in `.env`, run `./scripts/issue-cert.sh hub`, `sg1` and `sg2`, then `docker compose up -d --force-recreate`.


## [0.4.0] - 2026-12-13

The whole network identity is now set in `.env`: names, domain, servers, channels, and the e-mail addresses and links.

### Added
- New **`.env`** sets the network name, domain, location, hub, leaf and services server names, IRC hostname, help, abuse and oper channels, admin e-mail, cloak prefix, the services' host, and every address and URL used in the e-mails. Empty values get defaults from `NETWORK_DOMAIN` (`scripts/network-defaults.sh`). Changing it only needs `docker compose up -d`.
- UnrealIRCd reads the values with `@define … environment()`. The Anope configs use `{{NAME}}` placeholders, which `scripts/render-conf.sh` fills in when the container starts. The e-mail templates use them for channels, links and addresses.
- One `leaf.conf` replaces `leaf-sg1.conf` and `leaf-sg2.conf`. Each leaf container sets `LEAF_NUMBER`, and its name, SID and certificate follow from it.
- Tested by turning the network into "StarNet" (`starnet.sg`, leaves `jurong` / `tampines`, services `pulsar`) through `.env` alone. Servers linked under the new names, `/msg NS@pulsar.starnet.sg AUTH` worked, all three e-mails used the new names, links and channels, and both test suites passed.

### Upgrading from 0.3.0
Delete the `MAIL_FROM=` line from `secrets/galaxynet.env`: it now lives in `.env`, and a value in the secrets file would override it. Then run `docker compose up -d --build`.


## [0.3.0] - 2026-12-13

Q's channel settings and the channel registration letter, based on the 2010 Cservice mails.

### Added
- **Channel registration letter.** `NOVA APPROVE` e-mails the owner "Channel registration for #chan has been completed", with *The GalaxyNet Cservice Quick Start Guide for New Channel Owners* enclosed (`chanreg_subject` / `chanreg_message` in `galaxynet.conf`). New placeholders: `%c` channel, `%Q` Q's nick, `%W` `website_url`, `%M` `cservice_email`.
- **`/msg Q SET <#chan> <setting>`** is now a real command, with the GalaxyNet setting names: `CHANINFO`, `DEFMODE`, `DEFTOPIC`, `NOOP`, `STRICTMODE`, `STRICTOPS`, `STRICTTOPIC`, `CHANNOTELVL`, `NOCHANNOTES`. The old names `INFO`, `MODES` and `TOPIC` still work. `/msg Q HELP SET` shows the settings table from the guide, and `HELP SET <setting>` explains each one.
- **NOOP**: nobody keeps ops. Existing ops are removed, and OPME, OP, auto-op and ops given by hand are refused or reverted.
- **STRICTMODE OFF**: stops enforcing DEFMODE. Previously STRICTMODE mapped to KEEPMODES.
- **`/msg Q STATUS #chan`** (level 400) shows Owner, ChanInfo, DefMode, DefTopic, StrictMode, StrictOps, StrictTopic, NoOp and ChanNoteLvl.
- **`/msg Q CHANNOTELVL #chan <level>`**: a 499-level command. The level cannot be set under 100.
- **`/msg Q HELP COMMANDS`** lists every Q command.
- Edge tests for all of the above (175 checks).


## [0.2.1] - 2026-12-13

### Added
- **Registration e-mails like the 2010 Pulsar ones.** `NS REGISTER` sends "Your AUTH password" and then "Welcome to GalaxyNet!" from `pulsar@galaxynet.org`. The texts are templates in `galaxynet.conf`, with placeholders `%n %p %e %N %S %H %G %B`; start a line with `|` to keep its indentation.
- `MAIL_MODE=off|file|smtp` (with `MAIL_FROM` and `SMTP_*`) in `secrets/galaxynet.env`. The services image includes `msmtp`, and `file` mode writes the mails to `/opt/anope/data/outbox/`.

### Upgrading from 0.2.0
Nothing is required. To turn on mail, add `MAIL_MODE`, `MAIL_FROM` and the `SMTP_*` lines (see `setup.sh`) to `secrets/galaxynet.env`, then run `docker compose up -d --build`.

## [0.2.0] - 2026-12-13

Docker stack built and tested end to end. Fixes for problems that showed up only in Docker or under edge cases.

### Fixed
- **Services could not link in Docker.** UnrealIRCd refuses plaintext server links that do not come from localhost. Anope now links over TLS (`m_ssl_openssl`, `uplink { ssl = yes }`, port 7001 is TLS).
- **Containers could not read `secrets/`.** `setup.sh` makes it private (mode 600). Containers now start as root, copy the secrets in, then drop to the `ircd` / `anope` user with `setpriv`.
- **A refused `NS REGISTER` showed a password.** If REGISTER was refused (nick already registered, or "please wait"), it still printed a newly generated password that was never set. It now prints a password only when the nick was really registered.
- **`MS NOTE #chan` ignored Q's settings.** `SET #chan NOCHANNOTES ON` and `CHANNOTELVL` now control who can send channel notes. The default is level 100.
- **`CLEAROPS` / `CLEARVOICE` sent one error per user.** They are now done by the GalaxyNet module: one summary line, and users with a higher level than you are left alone. `CLEARBANS` and `CLEAR` work the same way.

### Changed
- Server links are verified by **certificate fingerprint** (`spkifp`) instead of a shared password. This removes the "server link is not verified" warning, which UnrealIRCd plans to make a fatal error in Q1 2027. `setup.sh` writes `HUB_SPKIFP`, `SG1_SPKIFP` and `SG2_SPKIFP` to `secrets/galaxynet.env`. `LEAF_LINK_PASSWORD` is gone.
- Images are now based on Ubuntu 24.04. Source code is downloaded as tarballs (`UNREAL_URL`, `ANOPE_URL` build args).
- All three IRC servers share one image (`galaxynet/unrealircd`).
- The test container is built locally (`test/Dockerfile`) and runs both test suites.
- `/oper` from tests now uses TLS. UnrealIRCd allows `/oper` only over TLS.

### Added
- `test/edge_test.py`: 141 checks for permissions, bad input and rarely used commands.
- `test/irctest.py`: the IRC client shared by both tests.
- `LICENSE`: GPL-2.0.


## [0.1.0] - 2026-12-13

First version of the GalaxyNet revival.

### Network
- UnrealIRCd 6 hub (`hub.galaxynet.org`, SID 001) and two leaves (`sg1`, `sg2`), linked over TLS on port 7000.
- Leaves use `leaf *;`, so they can never link another server. The hub is the only routing point.
- Services link to the hub on a private port (7001), as `services.galaxynet.org`.
- Shared `common.conf` holds the network name, cloaking, opers, U-lines, reserved service nicks and `/ns` `/q` `/ms` `/nova` aliases.
- Secrets (link passwords, oper password, cloak keys, TLS certs) are generated by `setup.sh` and read from the environment, never committed.

### Services (Anope 2.0.21)
- Bots renamed to the GalaxyNet names: **Q**, **NS**, **MS**, **NOVA** (plus OS, BS, Global for staff).
- `galaxynet.conf` maps the GalaxyNet HelpDesk command set onto Anope commands (plain and `m_rewrite` aliases).
- Q access levels 0–500, as on GalaxyNet (privilege defaults in `chanserv.conf`).
- Q joins every registered channel (`bs_autoassign`).

### Custom module `galaxynet.cpp`
- `NS REGISTER <email>`: generates the password and refuses free-mail domains.
- `Q ACCESS`, `OPME`/`DEOPME` (all channels when none is given), `REMOVEME`, `BANS`, `AOP`/`AVOICE`, `DEOPNU`, `CYCLE`, `CLEAR`, `CHANSUP`.
- NOVA: channel applications with 6 registered supporters, plus staff `LIST` / `APPROVE` / `REJECT`. Applications are saved in the services database.
- `VERSION` on every service reports "Pulsar v2.5".

### Tooling
- `docker-compose.yml` for hub + sg1 + sg2 + services, and a `test` profile.
- `test/smoke_test.py`: end-to-end test, 66 checks across leaf and hub.

### Known gaps
- Docker images have not been built yet. The same configs were tested on native builds of UnrealIRCd 6.2.8 and Anope 2.0.21.
- See "Where this differs from the original" in the README.
