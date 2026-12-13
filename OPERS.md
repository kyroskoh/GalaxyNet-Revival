# Oper guide

Who runs what on the network, what each role can do, and the commands they use.
Server and network names below are the defaults from `.env`. On your network they may be different.

```
            services.galaxynet.org      Q, NS, MS, NOVA, OS, BS, Global
                      |  :7001 TLS
              hub.galaxynet.org         servers only, no client ports
              /                \        :7000 TLS, certificate-pinned
   sg1.galaxynet.org      sg2.galaxynet.org      <- users and opers connect here
```

## Roles

| Role | Logs in with | Where | Can |
|---|---|---|---|
| **Network admin** | `/oper admin <OPER_PASSWORD>` | any leaf, SSL port | everything on the IRC servers: link and unlink **any** server anywhere, network-wide kills and bans, rehash. Also Services Root when opered as the `setup.sh` nick |
| **Leaf server admin** (the owner of one leaf) | `/oper leafadmin <LEAF<n>_ADMIN_PASSWORD>` | **only on their own leaf**, SSL port | link and unlink **their own leaf** to and from the hub. Local kills and K-lines on their leaf, local rehash |
| **Services Root** | NS AUTH as the nick given to `setup.sh`, then `/oper` | any leaf | all services commands: NOVA approvals, OS, BS, Global, suspending channels and nicks |
| **Channel owner** (Q level 500) | NS AUTH | any leaf | their channel through Q. See the README command reference |

Passwords are in `secrets/galaxynet.env`. `setup.sh` prints them once. UnrealIRCd accepts `/oper` **only over SSL**
(port 6697 or 6698). In mIRC, tick *SSL* when you connect, or use `/server -e host 6697`.

The hub takes **no clients**, so nobody (opers included) connects to it directly. Everyone uses `irc.<domain>`,
which goes to any leaf, or a leaf by name.

## Network admin

### Opering up

```
/server -e sg1.galaxynet.org 6697
/oper admin <OPER_PASSWORD>
```

You join `OPER_CHANNEL` (`#opers`) automatically and get the `netadmin.<domain>` host.

### Linking servers

Servers are linked leaf ↔ hub only. A leaf can never link to another leaf (`leaf *` in `hub.conf`).
With `LINK_AUTOCONNECT=yes` (the default), each leaf links to the hub by itself and links back after a split.
With `no`, leaves link only when an oper says so.

| Task | Command (from any leaf) |
|---|---|
| See the network | `/LINKS` &nbsp; `/MAP` |
| Unlink a leaf | `/SQUIT sg1.galaxynet.org :reason` |
| Link a leaf, **hub side**: the hub dials the leaf | `/CONNECT sg1.galaxynet.org 7000 hub.galaxynet.org` |
| Link a leaf, **leaf side**: the leaf dials the hub | `/CONNECT hub.galaxynet.org 7000 sg1.galaxynet.org` (or plain `/CONNECT hub.galaxynet.org` on that leaf) |
| Reload a server's config | `/REHASH` (yours) &nbsp; `/REHASH sg2.galaxynet.org` (remote) |

The hub-side link reaches the leaf on `LEAF<n>_ADDRESS:7000`. Keep port 7000 private (docker network, VPN or
firewall). Both directions check the certificate fingerprints (`*_SPKIFP`), so a server with the right name but the
wrong key is refused.

### Users and bans

| Task | Command |
|---|---|
| Disconnect a user | `/KILL nick reason` |
| Network ban (G-line) | `/GLINE *@host.example 1d reason` &nbsp; remove: `/GLINE -*@host.example` |
| Server-local ban (K-line) | `/KLINE *@host.example 1d reason` |
| Who is an oper | `/WHO +o` &nbsp; `/STATS O` |
| Notices of server events | `/MODE yournick +s +cFjkKnoqsSv` |

### Services (as Services Root)

Register the `setup.sh` nick with NS, `AUTH`, then `/oper admin`. Services treat you as **Services Root**:

| Task | Command |
|---|---|
| Pending channel applications | `/msg NOVA LIST` |
| Approve / reject one | `/msg NOVA APPROVE #chan` &nbsp; `/msg NOVA REJECT #chan reason` |
| Suspend / unsuspend a channel | `/msg Q SET #chan SUSPEND reason` &nbsp; `/msg Q SET #chan UNSUSPEND` |
| Services operator commands | `/msg OS HELP` (AKILL, SESSION, EXCEPTION, NEWS, JUPE, …) |
| Announce to everyone | `/msg Global GLOBAL message` |
| Raise the per-IP connection limit, e.g. for a school's NAT | `/msg OS EXCEPTION ADD +30d 203.0.113.7 20 school lab` |

To give other people services rights, add `oper { name = "<their nick>"; type = "Services Operator"; }` blocks to
`secrets/anope-secrets.conf`, then restart services. The types are in `anope/conf/services.conf`: Helper, Services
Operator, Services Administrator, Services Root.

## Leaf server admin (server owner)

The person who runs a leaf. Their login works **only on their own leaf**, and lets them route **only their own
leaf**:

```
/server -e sg1.galaxynet.org 6697
/oper leafadmin <LEAF1_ADMIN_PASSWORD>
```

| Task | Command (on their own leaf) | Allowed |
|---|---|---|
| Ask to link the leaf to the hub | `/CONNECT hub.galaxynet.org` | ✅ |
| Unlink the leaf, for example before maintenance | `/SQUIT hub.galaxynet.org :maintenance` | ✅ |
| Link or unlink **another** server | `/CONNECT sg2… 7000 hub…`, `/SQUIT sg2…` | ❌ Permission Denied |
| Local kill / K-line / Z-line | `/KILL`, `/KLINE`, `/ZLINE` | ✅ (their leaf only) |
| Reload their own config | `/REHASH` | ✅ |
| Network-wide bans, other servers' config | `/GLINE`, `/REHASH sg2…` | ❌ |

These rights come from UnrealIRCd's `locop` operclass (`route { local; }`), set in the `oper leafadmin` block of
`unrealircd/conf/leaf.conf`. To change a leaf admin's password, edit `LEAF<n>_ADMIN_PASSWORD` in
`secrets/galaxynet.env` and run `docker compose up -d`.

### Running a leaf on your own machine

A network admin gives the leaf owner:

* `.env` and the `unrealircd/` and `scripts/` folders
* from `secrets/galaxynet.env`: the cloak keys, `HUB_SPKIFP`, their own `LEAF<n>_ADMIN_PASSWORD`, and
  `SERVICES_LINK_PASSWORD` (all servers load the same config)
* their own certificate and key `secrets/tls/sg<n>.*`. These can be issued with the network CA:
  `./scripts/issue-cert.sh sg<n>`

Then the network admin adds the leaf on the hub (README, *Adding a leaf*) and sets `HUB_ADDRESS` in the leaf's `.env`.
The leaf owner starts their leaf, then runs `/CONNECT hub.<domain>`, or waits for autoconnect.

Note: `common.conf` also defines the network admin login, so whoever runs a server can read `OPER_PASSWORD` from the
environment and become network admin on that server. Only let people you trust run leaves, or remove the
`oper admin` block from the leaf owner's copy of `common.conf`.

## Checking that it works

`test/link_test.py` checks all of the above. Run it with `LINK_AUTOCONNECT=no` in `.env`, then `docker compose up -d`:

```sh
set -a; . ./.env; . secrets/galaxynet.env; set +a
docker compose run --rm --entrypoint python3 test /test/link_test.py \
  --leaf1 sg1:6697 --leaf2 sg2:6697 --oper-pass "$OPER_PASSWORD" --leaf1-pass "$LEAF1_ADMIN_PASSWORD"
```

It checks that:
* the network admin can link from both sides and do a remote SQUIT
* the leaf admin can link and unlink their own leaf, but not another server
* a leaf admin password is refused on another leaf
