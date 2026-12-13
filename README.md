# GalaxyNet revival

A working replica of the old Singapore **GalaxyNet** IRC network: a **hub** with **leaf** servers, and services that answer to the
old names and commands, **Q**, **NS**, **MS** and **NOVA**, the way mIRC users typed them in the 2000s:

```
/msg NS REGISTER me@myisp.com.sg
/msg NS@services.galaxynet.org AUTH mynick mypassword
/msg NOVA REGISTER #mychan nick1 nick2 nick3 nick4 nick5 nick6
/msg Q OPME
/msg Q ADD #mychan friend 100
/msg MS NOTE friend see you at Lucky Plaza
```

The original "Pulsar v2.5" services code was never published. This project rebuilds them on open-source software:

| Part | Software |
|---|---|
| IRC servers (hub + leaves) | UnrealIRCd 6 |
| Services | Anope 2.0.21 |
| GalaxyNet behaviour | `anope/modules/galaxynet.cpp` (custom module) and `anope/conf/galaxynet.conf` (command map) |

The command set comes from the old *GalaxyNet HelpDesk* online-help page (Q levels 000–500, NS, MS, NOVA).

## Network layout

```
                 services.galaxynet.org   (Anope: Q, NS, MS, NOVA, OS, BS, Global)
                          |  port 7001 (private)
                   hub.galaxynet.org      (SID 001, routes only)
                   /               \      port 7000, TLS
       sg1.galaxynet.org       sg2.galaxynet.org      <- users connect here
       :6667  :6697 TLS        :6668  :6698 TLS
```

* **The hub takes no clients.** It has only server ports (7000 for leaves, 7001 for services). Users and opers connect
  to `irc.<domain>` (DNS round-robin over the leaves) or to a leaf by name.
* Each leaf is linked with `leaf *;`, so it can never link a second server. The hub is the only place servers join.
* Leaves never link to services. Only the hub does.
* Servers recognise each other by **certificate fingerprint** (UnrealIRCd `spkifp`), not by a shared password. A server
  with the right name but a different certificate is refused.
* Services link only to the hub, over TLS, on a port that is not published.

## Quick start (Docker, on a Linux VM)

You need Docker with the compose plugin, on Ubuntu or Debian. A small Linux VM works best. Docker on Windows Server is awkward for this.
The images are based on Ubuntu 24.04.

```sh
./setup.sh kyros                 # your nick here: it becomes Services Root
docker compose up -d --build     # builds UnrealIRCd + Anope; the first build takes a few minutes
docker compose logs -f           # watch hub, sg1, sg2 and services link up
```

`setup.sh` creates `./secrets/` with the services link password, cloak keys, TLS certificates (and their fingerprints)
and your `/oper` password. It prints the `/oper` password at the end. Keep that folder private, and copy it to any other
machine that runs a leaf.

### Network settings (`.env`)

Everything that names the network is in **`.env`**, and nothing in the `.conf` files needs editing:

| Setting | Default | Used for |
|---|---|---|
| `NETWORK_NAME` | `GalaxyNet` | Network name everywhere: IRC, services, e-mails |
| `NETWORK_DOMAIN` | `galaxynet.org` | The base for every default below |
| `NETWORK_LOCATION` | `Singapore` | Server descriptions, /ADMIN |
| `HUB_NAME`, `LEAF1_NAME`, `LEAF2_NAME` | `hub.`, `sg1.`, `sg2.` + domain | Server names |
| `SERVICES_NAME` | `services.` + domain | Services server: `/msg NS@<this> AUTH …` |
| `IRC_HOSTNAME` | `irc.` + domain | The address users connect to |
| `HELP_CHANNEL`, `ABUSE_CHANNEL`, `OPER_CHANNEL` | `#Cservice`, `#Outerlimits`, `#opers` | Help channel, e-mail texts, oper auto-join |
| `ADMIN_EMAIL`, `CLOAK_PREFIX`, `SERVICE_HOST` | `admin@` + domain, network name, domain | /ADMIN, hidden hosts, `NS!nickserv@<this>` |
| `MAIL_FROM`, `CSERVICE_EMAIL`, `WEBSITE_URL`, `GUIDELINES_URL`, `BOTFLAG_URL` | `pulsar@`, `cservice@`, `www.`, `http://cservice.` + domain… | The e-mail templates |

Leave a setting empty to use its default. After a change, run `docker compose up -d` to restart the containers with the
new values. Passwords and keys don't depend on any of these names, so you don't need to run `setup.sh` again.

How it works: the UnrealIRCd configs read the values with `@define $NAME environment("NAME")`. The Anope configs contain
`{{NAME}}` placeholders, which `scripts/render-conf.sh` fills in when the container starts. Defaults for empty values
come from `scripts/network-defaults.sh`. Don't use double quotes inside a value.

### TLS certificates

Every server has a certificate (`secrets/tls/<id>.cert.pem` + `.key.pem`). Each one carries **SANs** (subject
alternative names): the server's own name, and for leaves also `IRC_HOSTNAME`, so users can connect to
`irc.<domain>` on any leaf. Choose how certificates are made with `CERT_MODE` in `.env` **before** running `setup.sh`:

| `CERT_MODE` | Who signs | What users see on port 6697 |
|---|---|---|
| `selfsigned` (default) | each server itself | a certificate warning |
| `ca` | **your network CA** in `secrets/ca/`, created by `setup.sh`. Or put your own trusted, company or intermediate CA's `ca.crt` + `ca.key` (+ `chain.pem`) there first | no warning once they trust `secrets/ca/ca.crt` (or none at all if your CA is already trusted) |
| `external` | a public CA (Let's Encrypt, a commercial CA…). You put its files in `secrets/tls/` | no warning |

More settings: `CERT_WILDCARD=yes` adds `*.<domain>` to every certificate, `CERT_EXTRA_SANS` adds names or IPs,
`CERT_KEY_TYPE` is `ec` or `rsa`, and `CERT_DAYS` and `CA_DAYS` set how long certificates last.

Issuing more certificates with the same CA, for a new leaf or any host on your domain:

```sh
./scripts/issue-cert.sh sg3                                   # leaf 3: LEAF3_NAME (sg3.<domain>) + irc.<domain>
./scripts/issue-cert.sh webchat webchat.galaxynet.org 203.0.113.7   # any host, extra SANs
./scripts/issue-cert.sh sg1 && docker compose up -d --force-recreate sg1   # renew
```

Servers recognise each other by their key's fingerprint (`spkifp`), not by who signed the certificate. `issue-cert.sh`
keeps the existing key when it renews, so the fingerprint stays the same and nothing else needs changing. It writes
`HUB_SPKIFP` / `SG<n>_SPKIFP` to `secrets/galaxynet.env` for you. Use `--new-key` to replace a key, then restart the hub too.

With `CERT_MODE=external`, put each server's certificate (with its intermediate chain) and key in `secrets/tls/`
as `hub`, `sg1`, `sg2`… `.cert.pem` / `.key.pem`. Then run `./scripts/cert-fingerprints.sh` and `docker compose up -d`.
When you renew, keep the same key (certbot: `--reuse-key`), or run `cert-fingerprints.sh` again and restart everything.

`ca.crt` is safe to hand out: it lets mIRC or Windows trust your network. **Never share `ca.key`**: anyone with it can
issue certificates for your domain.

### Connect with mIRC

`/server irc.galaxynet.org 6667`, or port `6697` with SSL ticked. On the Docker host itself, port `6667` is leaf 1
and `6668` is leaf 2. The hub cannot be connected to.

For `irc.<domain>` to spread users over the leaves, give it one DNS A record per leaf (round-robin), plus a name for
each leaf (`sg1.<domain>`, …). If every leaf has its own public IP, bind each one to its IP with `LEAF<n>_PORT` /
`LEAF<n>_TLS_PORT` in `.env`, so all of them use the standard ports 6667 and 6697.

### First steps as the admin

```
/nick kyros
/msg NS REGISTER kyros@yourisp.com.sg     <- NS replies with your password
/msg NS@services.galaxynet.org AUTH kyros <password>
/oper admin <password printed by setup.sh>
```

UnrealIRCd only accepts `/oper` on an **SSL connection** (port 6697 or 6698). Plain port 6667 is fine for everything else.
**[OPERS.md](OPERS.md)** is the oper guide: network admins, leaf server owners (`/oper leafadmin`, which works only on
their own leaf) and Services Root. It covers linking and unlinking servers and services, `OS JUPE`, bans and passwords.

You are now Services Root. Users apply for channels through NOVA, and you handle the applications:

```
/msg NOVA LIST
/msg NOVA APPROVE #mychan          (or: REJECT #mychan reason...)
```

When an application is approved, Q joins the channel and the applicant becomes its owner at level 500.

Tip for mIRC: under *Options → Connect → Perform*, add `/msg NS@services.galaxynet.org AUTH yournick yourpassword`.

### E-mail (optional)

As on the old network, services can send these e-mails from `pulsar@galaxynet.org`:

* `NS REGISTER`: **"Your AUTH password"** and **"Welcome to GalaxyNet!"**
* `NOVA APPROVE`: **"Channel registration for #chan has been completed"**, the letter to the new owner with the
  *Cservice Quick Start Guide for New Channel Owners* enclosed

The texts are in `anope/conf/galaxynet.conf` (`auth_message`, `welcome_message`, `chanreg_message`).
Set `MAIL_MODE` in `secrets/galaxynet.env`, then run `docker compose up -d`:

| `MAIL_MODE` | What happens |
|---|---|
| `off` (default) | No mail. NS shows the password on IRC |
| `file` | Mails are saved in the services container under `/opt/anope/data/outbox/` (handy to check the texts) |
| `smtp` | Mails are sent through `SMTP_HOST` / `SMTP_PORT` / `SMTP_USER` / `SMTP_PASSWORD` (Gmail, SendGrid, your ISP, ...) |

Set `MAIL_FROM` in `.env` to an address on a domain you control, or receiving servers will likely mark the mail as spam.

### Smoke test

```sh
docker compose --profile test run --rm test
```

This runs two suites against sg1 and sg2:

* `smoke_test.py` (66 checks), including that the hub refuses clients: the normal flow of NS register and AUTH, NOVA apply and approve, Q levels, OPME, AOP, bans, MS and NS REMOVE.
* `edge_test.py` (175 checks): what each Q level may *not* do, bad NOVA applications (duplicate, unregistered or own-nick
  supporters, CHANSUP OFF), CANCEL and REJECT, INVITE, KEY, KICKBAN and UNBAN, every CLEAR command, DEOPNU, AVOICE, the SET
  settings (CHANINFO, DEFMODE, DEFTOPIC, NOOP, STRICTMODE, STRICTOPS, STRICTTOPIC), STATUS, CHANNOTELVL, HELP SET and
  HELP COMMANDS, channel notes, NS PASS and UNREGISTER, a refused REGISTER, and chat across leaves.
Run the tests with `MAIL_MODE=off`, because they read the password from NS's reply on IRC. Run them **before** you register your own nick: the test registers the `setup.sh` nick itself. If you already registered it, put
its password in `OPER_NICK_PASS=` in `secrets/galaxynet.env`. The test leaves its test nicks in the services database.

## What has been tested

* Both Docker images were built and the full stack (hub, sg1, sg2, services) was run with `docker compose`. All 204 checks
  in the two test suites passed.
* Restarting the stack keeps its data (nicks, channels, levels). Tested by restarting a leaf (a netsplit), the hub
  (leaves and services link back by themselves), services, and a full `docker compose down` and `up`.
* A fake `sg2` with a different certificate is refused by the hub (`spkifp mismatch`).
* All three certificate modes were tested on the full stack:
  * Self-signed.
  * A network CA, checked by a client that verifies the full chain and the hostname against `ca.crt` on
    `irc.<domain>`, a leaf's name and the hub. A wrong hostname was rejected.
  * An imported intermediate CA, with the chain sent by the server and only the root trusted by the client.
  * External certificates with a chain.
  * Renewing a certificate with the same key kept the links up.
* The build test used UnrealIRCd 6.2.8 and Anope 2.0.21 source code copied in locally, because the test machine could not
  download from unrealircd.org. Your first `--build` downloads them from the default URLs in the Dockerfiles.
* Registration and channel-registration mail was tested in `file` mode and in `smtp` mode against a test SMTP server.
  It was not tested with a real mail provider.

## Command reference

### NS – Nickname Services
| Command | What it does |
|---|---|
| `REGISTER <email>` | Registers your current nick. The password is **generated** and e-mailed to you, followed by a welcome mail. It is shown on IRC if mail is off. Free mail (Yahoo, Hotmail, Gmail…) is refused, as GalaxyNet did. |
| `AUTH <nick> <password>` | Logs you in. Send it to `NS@services.galaxynet.org` |
| `INFO <nick>` / `WHOIS <nick>` | Shows registration info |
| `WHOAMI` | Shows your own record |
| `PASS <old> <new>` | Changes your password |
| `REMOVE <nick> <password>` | Takes your nick back from whoever is using it |
| `UNREGISTER` | Drops your registration |
| `VERSION` | Shows the services version (Pulsar v2.5) |

### Q – Channel Services (you need at least the listed level)
| Level | Commands |
|---|---|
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
| 500 | `CLEARLIST` `CLEARPBANS` `FORGET` `RESET` (owner) |

To change which level a command needs, edit the `privilege` blocks in `anope/conf/chanserv.conf`. This changes the
defaults for new channels.

#### `/msg Q SET <#chan> <setting> [value]` (level 450)

| Setting | What it does |
|---|---|
| `CHANINFO <text>` | Channel description, shown by `CHANINFO` |
| `DEFMODE <+modes>` | Default modes. A new channel starts with `+tn` |
| `DEFTOPIC <topic>` | Default topic. With `STRICTTOPIC ON` it stays the same all the time |
| `NOOP ON/OFF` | Nobody may be opped. Q removes every op |
| `STRICTMODE ON/OFF` | Q enforces DEFMODE (default ON) |
| `STRICTOPS ON/OFF` | Only users on Q's list can be opped. Anyone else who is opped gets deopped at once |
| `STRICTTOPIC ON/OFF` | Lock the topic to DEFTOPIC |
| `CHANNOTELVL <level>` | Who may send channel notes (499 level, at least 100) |
| `NOCHANNOTES ON/OFF` | Turn channel notes off and on |

`/msg Q STATUS #chan` shows all of these. `/msg Q HELP SET` and `/msg Q HELP SET <setting>` explain each one, and
`/msg Q HELP COMMANDS` lists every command.

### MS – Memo Services
`NOTE <nick|#chan> <text>` · `LIST` · `READ <n>` · `ERASE <n>` · `EMAIL <addr>` · `SET SHOWEMAIL ON/OFF` · `SET EMAILFWD ON/OFF` · `VERSION`

A channel note (`NOTE #chan …`) needs level 100 on that channel by default. The owner changes this with
`/msg Q SET #chan CHANNOTELVL <level>`, or turns channel notes off with `SET #chan NOCHANNOTES ON`.

### NOVA – Channel registration
`REGISTER <#chan> <6 supporter nicks>` · `STATUS` · `CANCEL`. Staff also have `LIST`, `APPROVE <#chan>` and `REJECT <#chan> [reason]`.
Supporters must be registered with NS. They get a memo when someone names them, and they can opt out with `/msg Q CHANSUP OFF`.

## Where this differs from the original

* The original code is gone, so behaviour is rebuilt from the command reference, not from the real Pulsar source.
* `NS PASS` does not re-check the old password. You are already logged in when you use it.
* `UNBAN <#chan> <nick>` removes bans matching that user. To remove a mask, use `CLEARBANS`.
* `SET … ALLOWCHANSPAM` is not implemented.
* `RESET` resets the channel's level table only.
* Auto-op by level is given to the owner only (level 500). Everyone else gets auto-op through `AOP … ON`.
* Users cannot register channels directly. Everything goes through NOVA, as on GalaxyNet. A Services Root can still create
  channels by approving an application.

## Adding a leaf

Every leaf uses the same `leaf.conf`. A container's `LEAF_NUMBER` decides its name (`LEAF<n>_NAME` in `.env`, or
`sg<n>.<domain>`), its SID (`n+1`, so `004` for leaf 3) and its certificate (`secrets/tls/sg<n>.*`).

1. Add `LEAF3_NAME=` to `.env` (leave it empty for `sg3.<domain>`).
2. Issue its certificate: `./scripts/issue-cert.sh sg3`. This signs it with your CA in `ca` mode, and writes
   `SG3_SPKIFP` to `secrets/galaxynet.env`. With `CERT_MODE=external`, put `sg3.cert.pem` / `sg3.key.pem` in
   `secrets/tls/` and run `./scripts/cert-fingerprints.sh sg3`.
3. In `hub.conf`, copy the `LEAF2` lines for leaf 3. At the top add `@define $LEAF3_NAME environment("LEAF3_NAME")` and
   `@define $SG3_SPKIFP environment("SG3_SPKIFP")`, then add
   `link $LEAF3_NAME { incoming { mask *; } password $SG3_SPKIFP { spkifp; }; leaf *; class servers; }`.
   Also add a default for `LEAF3_NAME` in `scripts/network-defaults.sh`, the same way as `LEAF2_NAME`.
4. Add an `sg3` service to `docker-compose.yml`, copied from `sg2`, with `LEAF_NUMBER: 3` and new ports.
   Then run `docker compose up -d`. This also restarts the hub with its new config.

For a leaf on **another machine**: publish the hub's port 7000 (see the comment in the compose file), and set
`HUB_ADDRESS` in the leaf's environment to the hub's IP or DNS name. Give the leaf a copy of `secrets/` and `.env`.

## Running without Docker

The same files work on a plain Linux box:

1. Build UnrealIRCd 6 with `./Config` and Anope 2.0 with `./Config`. Before building Anope, copy `anope/modules/galaxynet.cpp`
   into `anope/modules/third/` and run `./extras`, then enable `m_ssl_openssl`. Services need TLS to link to the hub.
2. For each server, copy `common.conf` plus `hub.conf` or `leaf.conf` (renamed to `unrealircd.conf`) into UnrealIRCd's
   `conf/`. Put that server's cert and key into `conf/tls/server.cert.pem` and `server.key.pem`.
3. Load the settings into the environment before starting. A leaf also needs `LEAF_NUMBER`, `LEAF_NAME`, `LEAF_SID`
   and `HUB_ADDRESS`, which `unrealircd/entrypoint.sh` works out in Docker:
   `set -a; . ./.env; . secrets/galaxynet.env; . scripts/network-defaults.sh; set +a; ./unrealircd start`
4. Copy `anope/conf/*.conf` into Anope's `conf/`, then fill in the placeholders with the same environment, plus
   `MAIL_ENABLED=yes` or `no`: `scripts/render-conf.sh conf/*.conf`. Copy `secrets/anope-secrets.conf` to
   `conf/secrets.conf` and set `uplink::host` to the hub's IP.
5. Several servers on one machine need different client ports in each `listen` block.

## Files

```
.env                          network name, domain, server names, channels, e-mail addresses
setup.sh                      secrets generator (run once)
docker-compose.yml            hub + sg1 + sg2 + services (+ test profile)
scripts/network-defaults.sh   defaults for empty .env values
scripts/render-conf.sh        fills {{NAME}} placeholders in the Anope configs
scripts/issue-cert.sh         issues / renews certificates (self-signed or from your CA) with SANs
scripts/cert-fingerprints.sh  shows certificates and updates the *_SPKIFP fingerprints
unrealircd/conf/common.conf   shared by all servers: opers, ulines, aliases, cloaking
unrealircd/conf/hub.conf      the hub
unrealircd/conf/leaf.conf     every leaf (LEAF_NUMBER picks name, SID and certificate)
anope/modules/galaxynet.cpp   custom module: NS REGISTER, Q ACCESS/OPME/AOP/..., NOVA
anope/conf/galaxynet.conf     the GalaxyNet command map (Q/NS/MS/NOVA -> Anope) and the registration mail texts
anope/sendmail.sh             delivers Anope's mail (MAIL_MODE file / smtp)
anope/conf/*.conf             Anope configs, services renamed to Q/NS/MS/BS/OS
test/smoke_test.py            end-to-end test of the normal flow
test/edge_test.py             permission checks, bad input, rarely used commands
test/irctest.py               small IRC client shared by both tests
test/link_test.py             who may link / unlink servers and services (see OPERS.md)
OPERS.md                      oper guide: network admin, leaf server admin, Services Root
```

## Licence

GPL-2.0, see `LICENSE`. Credits for GalaxyNet, UnrealIRCd and Anope are in `CREDITS.md`.
