# Roadmap

[CHANGELOG.md](CHANGELOG.md) records what each release delivered. The commands come from the old *GalaxyNet HelpDesk* reference, and the website's sections from archived copies of the original sites (2003 to 2004).

| Phase | Scope | Status |
| --- | --- | --- |
| 1. Network | Hub and leaves in Docker, TLS with your own or a trusted CA, hubs without clients, the whole network in `.env` | ✅ Done |
| 2. Services | Q, NS, MS and NOVA with the GalaxyNet commands, registration mail | ✅ Done |
| 3. Linking and roles | Several hubs, linkd (region, ping, failover), oper roles, server allow and block lists, services failover | ✅ Done |
| 4. Nicks and mail | Nick expiry after 90 days, permanent nicks on request, Mailpit test inbox | ✅ Done |
| 5. Website | Connect, register, channels, the command reference, guidelines, bot flags; GitHub Pages or your own server | ✅ Done |
| 6. Website sections | History, servers, policy, committees, operators, support, Cservice, Spam-Com, helpers, School, Gazette; every command checked and shown with services' real replies | ✅ Done |
| 7. services2 and failover | MS and NOVA on services2 as on the old network; a standby services process on a shared MySQL, MariaDB or PostgreSQL database that takes over and hands back; the database as a three-node cluster (Patroni or Galera) behind dbproxy; the twins NS2, Q2, MS2 and NOVA2; deployment and maintenance guides, and running without Docker; `AUTH` in NS's login reminder | ✅ Done |
| 8. Cservice by services | **8a** lost passwords by mail (`NS LOSTPASS`), confirmed email changes (`NS EMAIL`, no free mail), nick changes keeping access (`NS CHANGENICK`), bot flags with a `[BOT]` marker (`NS BOTFLAG`), rejected channels wait 14 days ✅ · **8b** channel transfers (`Q TRANSFER`: 60 days, new owner at 499, staff approval), Spam-Com warnings, NOOP and suspensions (`Q SPAM`, the `spamcom` oper role) ✅ · **8c** helper training (`OS TRAINING`), trial links for new servers (`OS SERVER TRIAL`) ✅ | ✅ Done |
| Operations | Two machines with a database primary and live copy, a witness for automatic failover, Let's Encrypt certificates, mail through Resend, secrets copied between machines, a firewall for the database ports, a web chat with SSL to the servers | ✅ Done |
| 9. Later | The Connect button opening the IRC client on macOS (Textual, LimeChat) and Linux (HexChat, WeeChat), as it opens mIRC on Windows; GeoDNS for `irc.<domain>`, a web form for Cservice requests, the Gazette's archive of old issues, an IRCd compatibility chart ([below](#ircd-compatibility)) | 💡 Future |

## IRCd compatibility

GalaxyNet originally ran a modified Undernet **ircu**. The revival runs **UnrealIRCd 6**, because Anope 2.0 has no module for ircu's server protocol (P10). Phase 9 turns this into a tested chart: which IRCds can join the network, link to services, and run the GalaxyNet commands.

| IRCd | Server protocol | Anope 2.0 module | Status |
| --- | --- | --- | --- |
| UnrealIRCd 6 | UnrealIRCd | `unreal4` | ✅ Used today |
| ircu 2.10 (Undernet), the original's base | P10 | none | 💡 Needs a P10 module, or other services |
| InspIRCd 3 | InspIRCd | `inspircd3` | 💡 To check |
| Charybdis | TS6 | `charybdis` | 💡 To check |
| ircd-ratbox | TS6 | `ratbox` | 💡 To check |
| ircd-hybrid | TS6 | `hybrid` | 💡 To check |
| ngIRCd | RFC 2813 | `ngircd` | 💡 To check |

**What to check** for each row:

* **Linking**: a leaf of that IRCd links to an UnrealIRCd hub, or a whole network of it runs services.
* **Commands**: `test/commands_test.sh` passes against it.
* **Our modules**: linkd, the server policy and the `[BOT]` marker work, or the chart says what is missing.

