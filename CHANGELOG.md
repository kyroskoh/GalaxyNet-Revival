# Changelog

## 0.5.0 – 2026-12-13

TLS certificates from your own CA, or from any trusted CA, with SANs. The hub takes no clients. Oper roles for
linking. An oper guide.

### Network and linking
- **The hub takes no clients**: no ports 6667/6697, only 7000 (leaves) and 7001 (services). Users connect to
  `irc.<domain>` or a leaf. Leaf ports are set in `.env` (`LEAF<n>_PORT`, `LEAF<n>_TLS_PORT`, optionally `IP:port`).
- **Network admins** (`/oper admin`, on any leaf) can link and unlink any server: from the leaf side, or from the hub
  side (`/CONNECT <leaf> 7000 <hub>`, where the hub dials the leaf on its private port 7000).
- **Leaf server admins** (`/oper leafadmin`, password `LEAF<n>_ADMIN_PASSWORD`) work only on their own leaf, and can
  link or unlink only that leaf to the hub (`locop` rights).
- `LINK_AUTOCONNECT=yes|no`, plus `HUB_ADDRESS` and `LEAF<n>_ADDRESS`, in `.env`.
- **Services link**: network admins can `/SQUIT` services, and services come back by themselves. A Services Root can
  keep a server off the network with `OS JUPE`. `SERVICES_RETRYWAIT` sets the relink delay after a split.
- **[OPERS.md](OPERS.md)**: the oper guide.
- `test/link_test.py` tests all of the above.

### Fixed
- **Services lost data when unlinked.** Anope exits without saving when the hub sends it ERROR (`/SQUIT services`),
  so every registration since the last periodic save was lost. The GalaxyNet module now saves on every shutdown.

### Added
- **`CERT_MODE`** in `.env`:
  - `selfsigned` (default)
  - `ca`: a network CA in `secrets/ca/` signs every certificate. It is created by `setup.sh`, or you can bring your own
    trusted, company or intermediate CA, including `chain.pem`
  - `external`: certificates from a public CA such as Let's Encrypt
- **SANs** on every certificate: the server's name, `IRC_HOSTNAME` on leaves, `*.<domain>` with `CERT_WILDCARD=yes`, and
  any names or IPs in `CERT_EXTRA_SANS`.
- **`scripts/issue-cert.sh`** issues or renews a certificate for a hub, a leaf or any host on the domain. It keeps the
  key on renewal, so the pinned fingerprint doesn't change, and updates `*_SPKIFP` itself. `--new-key` replaces the key.
- **`scripts/cert-fingerprints.sh`** shows the certificates and writes their fingerprints, for external certificates.
- When the CA is an intermediate, servers send it (and `chain.pem`) with their certificate, so clients only need to
  trust the root.
- `CERT_KEY_TYPE` (`ec` / `rsa`), `CERT_DAYS` (default 825), `CA_NAME`, `CA_DAYS`.

### Changed
- `setup.sh` issues the hub and leaf certificates through `issue-cert.sh`. Server certificates now last 825 days by
  default instead of 3650, so that clients accept them.

### Upgrading from 0.4.0
Run `docker compose up -d --build`. To use the leaf admin logins, add `LEAF1_ADMIN_PASSWORD=` and
`LEAF2_ADMIN_PASSWORD=` (with passwords) to `secrets/galaxynet.env`. Without them, `/oper leafadmin` is disabled.
Existing certificates and fingerprints keep working. To move to a CA, set `CERT_MODE=ca` in
`.env`, run `./scripts/issue-cert.sh hub`, `sg1` and `sg2`, then `docker compose up -d --force-recreate`.


## 0.4.0 – 2026-12-13

The whole network identity is now set in `.env`: names, domain, servers, channels, and the e-mail addresses and links.

### Added
- New **`.env`** sets the network name, domain, location, hub, leaf and services server names, IRC hostname, help, abuse
  and oper channels, admin e-mail, cloak prefix, the services' host, and every address and URL used in the e-mails.
  Empty values get defaults from `NETWORK_DOMAIN` (`scripts/network-defaults.sh`). Changing it only needs
  `docker compose up -d`.
- UnrealIRCd reads the values with `@define … environment()`. The Anope configs use `{{NAME}}` placeholders, which
  `scripts/render-conf.sh` fills in when the container starts. The e-mail templates use them for channels, links and
  addresses.
- One `leaf.conf` replaces `leaf-sg1.conf` and `leaf-sg2.conf`. Each leaf container sets `LEAF_NUMBER`, and its name,
  SID and certificate follow from it.
- Tested by turning the network into "StarNet" (`starnet.sg`, leaves `jurong` / `tampines`, services `pulsar`)
  through `.env` alone. Servers linked under the new names, `/msg NS@pulsar.starnet.sg AUTH` worked, all three e-mails
  used the new names, links and channels, and both test suites passed.

### Upgrading from 0.3.0
Delete the `MAIL_FROM=` line from `secrets/galaxynet.env`: it now lives in `.env`, and a value in the secrets file
would override it. Then run `docker compose up -d --build`.


## 0.3.0 – 2026-12-13

Q's channel settings and the channel registration letter, based on the 2010 Cservice mails.

### Added
- **Channel registration letter.** `NOVA APPROVE` e-mails the owner "Channel registration for #chan has been
  completed", with *The GalaxyNet Cservice Quick Start Guide for New Channel Owners* enclosed
  (`chanreg_subject` / `chanreg_message` in `galaxynet.conf`). New placeholders: `%c` channel, `%Q` Q's nick,
  `%W` `website_url`, `%M` `cservice_email`.
- **`/msg Q SET <#chan> <setting>`** is now a real command, with the GalaxyNet setting names:
  `CHANINFO`, `DEFMODE`, `DEFTOPIC`, `NOOP`, `STRICTMODE`, `STRICTOPS`, `STRICTTOPIC`, `CHANNOTELVL`, `NOCHANNOTES`.
  The old names `INFO`, `MODES` and `TOPIC` still work. `/msg Q HELP SET` shows the settings table from the guide, and
  `HELP SET <setting>` explains each one.
- **NOOP**: nobody keeps ops. Existing ops are removed, and OPME, OP, auto-op and ops given by hand are refused or reverted.
- **STRICTMODE OFF**: stops enforcing DEFMODE. Previously STRICTMODE mapped to KEEPMODES.
- **`/msg Q STATUS #chan`** (level 400) shows Owner, ChanInfo, DefMode, DefTopic, StrictMode, StrictOps,
  StrictTopic, NoOp and ChanNoteLvl.
- **`/msg Q CHANNOTELVL #chan <level>`**: a 499-level command. The level cannot be set under 100.
- **`/msg Q HELP COMMANDS`** lists every Q command.
- Edge tests for all of the above (175 checks).


## 0.2.1 – 2026-12-13

### Added
- **Registration e-mails like the 2010 Pulsar ones.** `NS REGISTER` sends "Your AUTH password" and then
  "Welcome to GalaxyNet!" from `pulsar@galaxynet.org`. The texts are templates in `galaxynet.conf`, with
  placeholders `%n %p %e %N %S %H %G %B`; start a line with `|` to keep its indentation.
- `MAIL_MODE=off|file|smtp` (with `MAIL_FROM` and `SMTP_*`) in `secrets/galaxynet.env`. The services image includes
  `msmtp`, and `file` mode writes the mails to `/opt/anope/data/outbox/`.

### Upgrading from 0.2.0
Nothing is required. To turn on mail, add `MAIL_MODE`, `MAIL_FROM` and the `SMTP_*` lines (see `setup.sh`) to
`secrets/galaxynet.env`, then run `docker compose up -d --build`.

## 0.2.0 – 2026-12-13

Docker stack built and tested end to end. Fixes for problems that showed up only in Docker or under edge cases.

### Fixed
- **Services could not link in Docker.** UnrealIRCd refuses plaintext server links that do not come from localhost.
  Anope now links over TLS (`m_ssl_openssl`, `uplink { ssl = yes }`, port 7001 is TLS).
- **Containers could not read `secrets/`.** `setup.sh` makes it private (mode 600). Containers now start as root, copy
  the secrets in, then drop to the `ircd` / `anope` user with `setpriv`.
- **A refused `NS REGISTER` showed a password.** If REGISTER was refused (nick already registered, or "please wait"),
  it still printed a newly generated password that was never set. It now prints a password only when the nick was
  really registered.
- **`MS NOTE #chan` ignored Q's settings.** `SET #chan NOCHANNOTES ON` and `CHANNOTELVL` now control who can send channel
  notes. The default is level 100.
- **`CLEAROPS` / `CLEARVOICE` sent one error per user.** They are now done by the GalaxyNet module: one summary line, and
  users with a higher level than you are left alone. `CLEARBANS` and `CLEAR` work the same way.

### Changed
- Server links are verified by **certificate fingerprint** (`spkifp`) instead of a shared password. This removes the
  "server link is not verified" warning, which UnrealIRCd plans to make a fatal error in Q1 2027.
  `setup.sh` writes `HUB_SPKIFP`, `SG1_SPKIFP` and `SG2_SPKIFP` to `secrets/galaxynet.env`. `LEAF_LINK_PASSWORD` is gone.
- Images are now based on Ubuntu 24.04. Source code is downloaded as tarballs (`UNREAL_URL`, `ANOPE_URL` build args).
- All three IRC servers share one image (`galaxynet/unrealircd`).
- The test container is built locally (`test/Dockerfile`) and runs both test suites.
- `/oper` from tests now uses TLS. UnrealIRCd allows `/oper` only over TLS.

### Added
- `test/edge_test.py`: 141 checks for permissions, bad input and rarely used commands.
- `test/irctest.py`: the IRC client shared by both tests.
- `LICENSE`: GPL-2.0.


## 0.1.0 – 2026-12-13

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
