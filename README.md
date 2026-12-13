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

* Each leaf is linked with `leaf *;`, so it can never link a second server. The hub is the only place servers join.
* Services link only to the hub, on a port that is not published.

## Quick start (Docker, on a Linux VM)

You need Docker with the compose plugin, on Ubuntu or Debian. A small Linux VM works best. Docker on Windows Server is awkward for this.

```sh
./setup.sh kyros                 # your nick here: it becomes Services Root
docker compose up -d --build     # builds UnrealIRCd + Anope; the first build takes a few minutes
docker compose logs -f           # watch hub, sg1, sg2 and services link up
```

`setup.sh` creates `./secrets/` with link passwords, cloak keys, TLS certificates and your `/oper` password. It prints the
`/oper` password at the end. Keep that folder private, and copy it to any other machine that runs a leaf.

### Connect with mIRC

`/server your.vm.address 6667`, or port `6697` with SSL ticked. You land on **sg1**. Port `6668` gives you **sg2**.

### First steps as the admin

```
/nick kyros
/msg NS REGISTER kyros@yourisp.com.sg     <- NS replies with your password
/msg NS@services.galaxynet.org AUTH kyros <password>
/oper admin <password printed by setup.sh>
```

You are now Services Root. Users apply for channels through NOVA, and you handle the applications:

```
/msg NOVA LIST
/msg NOVA APPROVE #mychan          (or: REJECT #mychan reason...)
```

When an application is approved, Q joins the channel and the applicant becomes its owner at level 500.

Tip for mIRC: under *Options → Connect → Perform*, add `/msg NS@services.galaxynet.org AUTH yournick yourpassword`.

### Smoke test

```sh
docker compose --profile test run --rm test
```

The test connects about 12 clients to sg1 and the hub and runs 60+ checks covering NS, NOVA, Q levels, OPME, AOP, bans, MS and NS REMOVE.
Run it **before** you register your own nick: the test registers the `setup.sh` nick itself. If you already registered it, put
its password in `OPER_NICK_PASS=` in `secrets/galaxynet.env`. The test leaves its test nicks in the services database.

## Command reference

### NS – Nickname Services
| Command | What it does |
|---|---|
| `REGISTER <email>` | Registers your current nick. The password is **generated** and e-mailed to you; it is shown on IRC if mail is off. Free mail (Yahoo, Hotmail, Gmail…) is refused, as GalaxyNet did. |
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
| 450 | `ADD` `CHLV` `REMOVE` `LIST` `CHECK` `SET <#chan> INFO/TOPIC/MODES/STRICTOPS/STRICTTOPIC/STRICTMODE/CHANNOTELVL/NOCHANNOTES` |
| 499 | `CYCLE` |
| 500 | `CLEARLIST` `CLEARPBANS` `FORGET` `RESET` (owner) |

To change which level a command needs, edit the `privilege` blocks in `anope/conf/chanserv.conf`. This changes the
defaults for new channels.

### MS – Memo Services
`NOTE <nick|#chan> <text>` · `LIST` · `READ <n>` · `ERASE <n>` · `EMAIL <addr>` · `SET SHOWEMAIL ON/OFF` · `SET EMAILFWD ON/OFF` · `VERSION`

### NOVA – Channel registration
`REGISTER <#chan> <6 supporter nicks>` · `STATUS` · `CANCEL`. Staff also have `LIST`, `APPROVE <#chan>` and `REJECT <#chan> [reason]`.
Supporters must be registered with NS. They get a memo when someone names them, and they can opt out with `/msg Q CHANSUP OFF`.

## Where this differs from the original

* The original code is gone, so behaviour is rebuilt from the command reference, not from the real Pulsar source.
* `NS PASS` does not re-check the old password. You are already logged in when you use it.
* `UNBAN <#chan> <nick>` removes bans matching that user. To remove a mask, use `CLEARBANS`.
* `SET … STRICTMODE` maps to Anope's KEEPMODES. `SET … NOOP` and `ALLOWCHANSPAM` are not implemented.
* `RESET` resets the channel's level table only.
* Auto-op by level is given to the owner only (level 500). Everyone else gets auto-op through `AOP … ON`.
* Users cannot register channels directly. Everything goes through NOVA, as on GalaxyNet. A Services Root can still create
  channels by approving an application.

## Adding a leaf

1. Copy `unrealircd/conf/leaf-sg2.conf` to `leaf-sg3.conf`. Change `me::name` to `sg3.galaxynet.org` and `me::sid` to a new unique value such as `004`.
2. In `hub.conf`, add `link sg3.galaxynet.org { incoming { mask *; } password $LEAF_LINK_PASSWORD; leaf *; class servers; }`.
3. Create a certificate: `openssl req -x509 -nodes -newkey ec -pkeyopt ec_paramgen_curve:secp384r1 -keyout secrets/tls/sg3.key.pem -out secrets/tls/sg3.cert.pem -days 3650 -subj /CN=sg3.galaxynet.org`
4. Add an `sg3` service to `docker-compose.yml`, copied from `sg2`, with new ports.

For a leaf on **another machine**, publish the hub's port 7000 (see the comment in the compose file). Set the leaf's
`link::outgoing::hostname` to the hub's IP, and give the leaf a copy of `secrets/`.

## Running without Docker

The same files work on a plain Linux box:

1. Build UnrealIRCd 6 with `./Config` and Anope 2.0 with `./Config`. Before building Anope, copy `anope/modules/galaxynet.cpp` into `anope/modules/third/`.
2. For each server, copy `common.conf` plus `hub.conf` or `leaf-sgN.conf` (renamed to `unrealircd.conf`) into UnrealIRCd's `conf/`. Put that server's cert and key into `conf/tls/server.cert.pem` and `server.key.pem`.
3. Load the variables into the environment before starting: `set -a; . secrets/galaxynet.env; set +a; ./unrealircd start`
4. Copy `anope/conf/*.conf` into Anope's `conf/`. Copy `secrets/anope-secrets.conf` to `conf/secrets.conf` and set `uplink::host` to the hub's IP.
5. Several servers on one machine need different client ports in each `listen` block.

## Files

```
setup.sh                      secrets generator (run once)
docker-compose.yml            hub + sg1 + sg2 + services (+ test profile)
unrealircd/conf/common.conf   shared by all servers: network name, opers, ulines, aliases, cloaking
unrealircd/conf/hub.conf      the hub
unrealircd/conf/leaf-sg*.conf the leaves
anope/modules/galaxynet.cpp   custom module: NS REGISTER, Q ACCESS/OPME/AOP/..., NOVA
anope/conf/galaxynet.conf     the GalaxyNet command map (Q/NS/MS/NOVA -> Anope)
anope/conf/*.conf             Anope configs, services renamed to Q/NS/MS/BS/OS
test/smoke_test.py            end-to-end test
```
