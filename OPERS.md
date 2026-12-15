# Oper guide

Who runs what on the network, what each role can do, and the commands they use. Server and network names below are the defaults from `.env`; yours may differ. The other guides are for [users](docs/USERS.md), [channel owners](docs/CHANNEL-OWNERS.md) and [server owners](docs/SERVER-OWNERS.md).

```
                      services.galaxynet.cc           Q, NS, MS, NOVA, OS, BS, Global
                                |  :7001 TLS          (to the first hub in SERVICES_HUBS that is up)
   hub.galaxynet.cc   ───────  ushub.galaxynet.cc     hubs: servers only, no clients
   (core, region sg)  :7000    (region us)            the first hub in HUBS that is up is the core
      /        \                    |
   sg1          sg2                us1                leaves: users and opers connect here
```

Example with two hubs. The default network has one hub (`hub`) and two leaves (`sg1`, `sg2`).

## Roles

| Role | Logs in with | Where | Can |
| --- | --- | --- | --- |
| **Network admin** (`netadmin`) | `/oper <name> <password>` | any server, SSL | everything on every server: link and unlink any server, network-wide kills and G-lines, remote rehash. In services: **Services Administrator** (incl. `OS SERVER` server policy, `OS EXCEPTION`, NOVA and NS PERM decisions, `NOVA FORCEREGISTER`) |
| **Hub admin** (`hubadmin`) | `/oper <name> <password>` | any server, SSL | link and unlink **their hub(s)** and the servers directly under them; network-wide kills and G-lines. In services: **Services Operator** (incl. NOVA `LIST`, `APPROVE`, `REJECT`) |
| **Server admin** (`serveradmin`) | `/oper <name> <password>`, or `/oper serveradmin <SERVER_<ID>_ADMIN_PASSWORD>` | **only on their own server(s)** | link **their server** to a hub (never to another leaf), unlink it; local kills and K-lines; local rehash. In services: **Helper** |
| **Helper** | `/oper <name> <password>` | any server, SSL | sees oper information and notices, `WALLOPS`, oper-only channels. No routing, kills or bans. In services: **Helper** |
| **Spam-Com** (`spamcom`) | `/oper <name> <password>` | any server, SSL | what a helper can, and in services **Spam-Com**: `Q SPAM` (warn, NOOP, suspend and lift channels that spam) |
| **Services Root** | NS AUTH as the nick given to `setup.sh`, then `/oper` | any leaf | every services command |
| **Break-glass admin** | `/oper admin <OPER_PASSWORD>` | any server, SSL | same as a network admin. For setup and emergencies; give people their own login instead |

* A **network admin already has every hub admin right**, so "hub admin and network admin" is simply `netadmin`.
* Hub and network admins can also use `Q SPAM`, so Spam-Com is only needed for people with no other role.
* Every oper can send **`/WALLOPS message`**, and every oper gets `+w`, so all opers see it.
* UnrealIRCd accepts `/oper` **only over SSL** (port 6697/6698). In mIRC: `/server host +6697`.
* The hubs take **no clients**: everyone, opers included, connects to `irc.<domain>` or a leaf by name.

## Granting oper roles

Network admins manage opers with `scripts/oper.sh` on the machine that runs the network. Each login is one line in `secrets/opers.conf` (passwords stored as argon2 hashes), and changes apply **at once** (rehash, nobody is disconnected).

```sh
./scripts/oper.sh add alice netadmin                    # network admin; prints a password once
./scripts/oper.sh add bob   hubadmin    ushub           # hub admin of ushub (several: ushub,hub2)
./scripts/oper.sh add carol serveradmin sg1             # admin of leaf sg1 only
./scripts/oper.sh add dave  helper
./scripts/oper.sh add fay   spamcom                     # a helper on Spam-Com
./scripts/oper.sh add erin  hubadmin hub MyOwnPassw0rd  # with a chosen password
./scripts/oper.sh list
./scripts/oper.sh del bob                               # remove (opered users stay opered until they reconnect)
```

* To **promote** someone (for example hub admin → network admin), `add` them again with the new role: the old line is replaced.
* `<name>` is the `/oper` login. If the same nick is registered with NS, it also gets the matching **services rights** (table above). These apply when they `AUTH`.
* Servers on other machines: copy `secrets/opers.conf` there and run `./scripts/reload.sh` there ([server owners guide](docs/SERVER-OWNERS.md)).

## Linking: hubs, leaves and linkd

Every server runs **linkd** next to UnrealIRCd. linkd links the server by itself and keeps the network a tidy tree:

* **Leaves** link to the **best hub**: a hub in the same region (`SERVER_<ID>_REGION`) first, then the lowest ping (TCP connect time to the hub's server port). When hubs measure the same, it picks one at random.
* **Hubs** link to the **core**: the first hub in `HUBS` that is up. When a higher-priority hub comes back, the hubs move back under it.
* **After a split**, linkd relinks within `LINK_CHECK_INTERVAL` seconds. When a better hub is back (closer, or in the leaf's region), a leaf moves to it after `LINK_REHOME_ROUNDS` checks in a row: no flapping.
* A link that keeps failing, or is cut off soon after linking (for example by the server policy below), is retried less and less often, up to `LINK_MAX_BACKOFF` seconds.

Settings in `.env`:

| Setting | Default | Meaning |
| --- | --- | --- |
| `LINK_AUTOCONNECT` | `yes` | `no` = servers link only when an oper says so |
| `LINK_OPTIMIZE` | `yes` | move leaves to a better hub, hubs back under the core, and leaves off emergency links |
| `LINK_REQUIRE_LOCAL_OPER` | `no` | `yes` = a leaf only links by itself while one of its own opers is online on it |
| `LINK_CHECK_INTERVAL`, `LINK_REHOME_MARGIN_MS`, `LINK_REHOME_ROUNDS`, `LINK_MAX_BACKOFF` | 20, 30, 3, 600 | timing |

### Linking by hand

| Task | Command | Who |
| --- | --- | --- |
| See the network | `/LINKS` &nbsp; `/MAP` | everyone |
| Unlink a server | `/SQUIT sg1.galaxynet.cc :reason` | netadmin; hubadmin (their hub or a server under it); serveradmin (their own server, from it) |
| Link a leaf, leaf side | `/CONNECT hub.galaxynet.cc` (on the leaf) | netadmin; hubadmin of that hub; serveradmin of that leaf |
| Link a leaf, hub side (the hub dials the leaf) | `/CONNECT sg1.galaxynet.cc 7000 hub.galaxynet.cc` | netadmin; hubadmin of that hub |
| Reload a server's config | `/REHASH` &nbsp; `/REHASH sg2.galaxynet.cc` | own server: every admin role; remote: netadmin, hubadmin |

Server admins may only `/CONNECT` a **hub**, and only from their own server. Hub admins are refused for servers outside their hubs ("Hub admins may only ...").

### When every hub is down: emergency leaf-to-leaf links

Leaves normally link only to hubs. If **all hubs are down**, a **network admin** may link leaves to each other by hand to keep users together:

```
/CONNECT sg1.galaxynet.cc           (on sg2, and on every other leaf)
```

Hub admins and server admins are refused. As soon as a hub is reachable again, linkd moves each leaf off the emergency link and back to its best hub (with `LINK_OPTIMIZE=yes`).

### Services link

Services link only to **hubs**, never to a leaf: to the first hub in `SERVICES_HUBS` (default: all `HUBS`, in order) that is up, and to the next one if it goes down.

| Task | Command | Who |
| --- | --- | --- |
| Unlink services (for example to restart them) | `/SQUIT services.galaxynet.cc :maintenance` | netadmin |
| Keep a server off the network for now | `/msg OS JUPE sg2.galaxynet.cc reason` (lift: `/SQUIT sg2.galaxynet.cc`) | Services Root, Services Administrator |

Services save their data when unlinked, exit, and Docker restarts them; they relink after `SERVICES_RETRYWAIT`.

## Server policy: which servers may join

Network admins decide which servers may be part of the network with `/msg OS SERVER` (Services Administrator or Services Root; network admins get Services Administrator when they `AUTH`). A server that may not join is **split off**, and services **hold its name** so it cannot come back.

| Task | Command |
| --- | --- |
| Keep servers out | `/msg OS SERVER DENY [+expiry] <mask[,mask...]> <category> [FORCE] [reason]` |
| Categories | `malicious`, `lowsec` (low security), `flood` (flooding/botting), `other` |
| Allow servers | `/msg OS SERVER ALLOW [+expiry] <mask[,mask...]> [reason]` |
| Only allowed servers may link | `/msg OS SERVER MODE ALLOWLIST` (back: `MODE OPEN`) |
| Only while one of its own opers is online | `/msg OS SERVER REQUIREOPER <mask> ON` (`OFF` to stop) |
| A new server on trial | `/msg OS SERVER TRIAL [+period] <server> [note]` (30 days unless a period is given) |
| End a trial | `/msg OS SERVER TRIAL PASS <server> [note]` (allowed for good) &nbsp; `/msg OS SERVER TRIAL FAIL <server> <reason>` (denied) |
| Remove entries | `/msg OS SERVER DEL <mask[,mask...]> [ALLOW\|DENY\|REQUIREOPER\|TRIAL]` |
| Show the lists | `/msg OS SERVER LIST [ALLOW\|DENY\|REQUIREOPER\|TRIAL]` |
| May this server link, and why not? | `/msg OS SERVER CHECK <server>` |

Rules and edge cases:

* Masks may use `*` and `?`: `SERVER DENY *.botnet.example malicious`. Several at once, comma separated.
* **A deny always wins** over an allow.
* **OPEN** (default): every server may link except denied ones. **ALLOWLIST**: only allowed servers may link. Switching to ALLOWLIST first allows every server that is linked at that moment, so nothing splits.
* A denied name without wildcards is held **before it ever links**.
* Services and their **uplink hub cannot be denied** (move services to another hub with `SERVICES_HUBS` first). `DENY *` is refused: use `MODE ALLOWLIST`.
* Denying a linked **hub with servers behind it** needs `FORCE` after the category, because they split off with it.
* `DEL` and expiry **release** the name, so the server can link again (linkd retries by itself).
* **REQUIREOPER**: the server is split off when none of its own opers has been online on it for `SERVERPOLICY_REQUIREOPER_GRACE` (2 minutes). Its name is not held, so it can relink once one of its opers is online. With `LINK_REQUIRE_LOCAL_OPER=yes` on that server, it does not even try until then.
* **Flood/bot detection**: when one server sends more than `SERVERPOLICY_FLOOD_CONNECTS` client connections, or more than `SERVERPOLICY_FLOOD_QUITS` "Excess Flood" quits, in a minute, services warn the opers in `#opers`. With `SERVERPOLICY_FLOOD_ACTION=deny`, the server is also denied (category `flood`) for `SERVERPOLICY_FLOOD_DENY_TIME`.
* **Trial links**: a new server on `TRIAL` may link even in ALLOWLIST mode, but only while one of its own opers is online (as with REQUIREOPER), and flooding denies it at once whatever `SERVERPOLICY_FLOOD_ACTION` says. The trial lasts `SERVERPOLICY_TRIAL_PERIOD` (30 days) unless a period is given; `TRIAL` again changes the end. `PASS` moves it to the allow list, `FAIL` denies it (category `other`, the reason kept). A trial that runs out with no decision is dropped and the opers are told; the server then follows the other rules, so in ALLOWLIST mode it splits off.
* The lists are kept in the services database and survive restarts.

Examples:

```
/msg OS SERVER DENY +30d evil.example.net,*.botnet.example malicious spam source
/msg OS SERVER DENY sg9.galaxynet.cc lowsec still on TLS 1.0, fix and ask again
/msg OS SERVER MODE ALLOWLIST
/msg OS SERVER ALLOW us2.galaxynet.cc new leaf, run by carol
/msg OS SERVER REQUIREOPER us2.galaxynet.cc ON
/msg OS SERVER TRIAL +14d sg4.galaxynet.cc school server, run by dave
/msg OS SERVER TRIAL PASS sg4.galaxynet.cc a good first fortnight
```

## Users and bans

| Task | Command | Who |
| --- | --- | --- |
| Disconnect a user | `/KILL nick reason` | netadmin, hubadmin (anyone); serveradmin (users on their server) |
| Network ban (G-line) | `/GLINE *@host.example 1d reason` &nbsp; remove: `/GLINE -*@host.example` | netadmin, hubadmin |
| Server-local ban (K-line) | `/KLINE *@host.example 1d reason` | netadmin, hubadmin, serveradmin (their server) |
| Who is an oper | `/WHO +o` &nbsp; `/STATS O` | opers |
| Talk to all opers | `/WALLOPS message` | every oper |
| Server event notices | `/MODE yournick +s +cFjkKnoqsSv` | opers |

## Services (Services Root, Administrators and Operators)

Register your nick with NS, `AUTH`, then `/oper`. Services know you by your account, so register the nick that matches your oper name. Network admins and hub admins handle channel applications; nick applications are for network admins only.

| Task | Command |
| --- | --- |
| Pending channel applications | `/msg NOVA LIST` |
| Approve / reject one | `/msg NOVA APPROVE #chan` &nbsp; `/msg NOVA REJECT #chan reason` |
| Register channels to a nick, no supporters (network admins) | `/msg NOVA FORCEREGISTER #chan [#chan ...] <rnick>` |
| Suspend / unsuspend a channel | `/msg Q SET #chan SUSPEND reason` &nbsp; `/msg Q SET #chan UNSUSPEND` |
| Channel transfers waiting for staff | `/msg Q TRANSFER LIST` (the new owner must have accepted) |
| Approve / reject one | `/msg Q TRANSFER #chan APPROVE` &nbsp; `/msg Q TRANSFER #chan REJECT reason` (new owner at 500, old owner kept at 499; both get a memo) |
| Spam-Com: act on a channel that spams | `/msg Q SPAM #chan WARN reason` &nbsp; `/msg Q SPAM #chan NOOP reason` &nbsp; `/msg Q SPAM #chan SUSPEND reason` (the owner gets a memo, and is sent to `SPAM_CHANNEL`) |
| Spam-Com: undo, and the records | `/msg Q SPAM #chan LIFT [reason]` &nbsp; `/msg Q SPAM #chan` (its last 20 actions) &nbsp; `/msg Q SPAM LIST` |
| Services operator commands | `/msg OS HELP` (AKILL, SESSION, EXCEPTION, NEWS, JUPE, SERVER, ...) |
| Announce to everyone | `/msg Global GLOBAL message` |
| Bot flag applications, and flagged bots | `/msg NS BOTFLAG LIST` |
| Approve / reject / remove a bot flag | `/msg NS BOTFLAG APPROVE bot [note]` &nbsp; `/msg NS BOTFLAG REJECT bot reason` &nbsp; `/msg NS BOTFLAG DEL bot [reason]` (the owner gets a memo) |
| Nick applications to never expire | `/msg NS PERM LIST` (pending applications and permanent nicks) |
| Approve / reject one | `/msg NS PERM APPROVE nick [note]` &nbsp; `/msg NS PERM REJECT nick reason` (the user gets a memo) |
| Make any nick permanent, or normal again | `/msg NS PERM ADD nick [reason]` &nbsp; `/msg NS PERM DEL nick [reason]` |
| Raise the per-IP connection limit, e.g. for a school's NAT | `/msg OS EXCEPTION ADD +30d 203.0.113.7 20 school lab` |
| Helper trainees (any oper; trainees can't see it) | `/msg OS TRAINING LIST [ALL]` &nbsp; `/msg OS TRAINING INFO nick` |
| Start one, with a mentor (an oper) | `/msg OS TRAINING ADD nick mentor [+period]` (14 days by default; both get a memo) |
| Notes (the mentor, or staff) | `/msg OS TRAINING NOTE nick text` |
| The result (staff) | `/msg OS TRAINING RESULT nick PASS\|FAIL\|PROBATION [note]` (probation: 14 more days; the mentor is told, the trainee isn't). After PASS, `./scripts/oper.sh add nick helper` |
| Remove a record (staff) | `/msg OS TRAINING DEL nick` |

Registered nicks expire when nobody has logged in to them for `NICK_EXPIRE` (90 days). Only **network admins** (Services Administrator) and Services Root may keep a nick forever with `NS PERM`; hub admins, server admins and helpers may not. New applications are announced in the oper channel. `PERM DEL` gives the nick a fresh expiry period, so it does not vanish at the next check.

Services rights come from the roles above (`scripts/oper.sh`). The services oper types are in `anope/conf/services.conf`: Helper, Spam-Com, Services Operator, Services Administrator, Services Root.

## Checking that it works

| Test | What it checks | How |
| --- | --- | --- |
| `test/smoke_test.py`, `test/edge_test.py` | users, channels, services | `docker compose --profile test run --rm test` |
| `test/link_test.py` | linking rights on the default network, services unlink, OS JUPE | see the README |
| `test/multihub_test.sh` | two hubs and three leaves: hub choice by region and ping, failover, return to the core, services failover, emergency leaf links, hub admin / server admin / helper rights, WALLOPS, turning a leaf into a hub | `./test/multihub_test.sh` |
| `test/perm_test.sh` | nick expiry and `NS PERM`: applications, approve/reject, ADD/DEL, who may decide, nicks really expiring | `./test/perm_test.sh` |
| `test/mail_test.sh` | mail through the bundled Mailpit inbox | `./test/mail_test.sh` |
| `test/policy_test.sh` | `OS SERVER`: deny and allow lists, modes, wildcards, expiry, REQUIREOPER, trials, flood detection, restarts | `./test/policy_test.sh` |

`multihub_test.sh` and `policy_test.sh` replace the running stack with a test layout (`policy_test.sh` also starts services with an **empty database**), so run them on a test machine, not on a live network.
