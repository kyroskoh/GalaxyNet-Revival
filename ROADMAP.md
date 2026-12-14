# Roadmap

[CHANGELOG.md](CHANGELOG.md) records what each release delivered. The commands come from the old *GalaxyNet
HelpDesk* reference, and the website's sections from archived copies of the original sites (2003 to 2004).

| Phase | Scope | Status |
|---|---|---|
| 1. Network | Hub and leaves in Docker, TLS with your own or a trusted CA, hubs without clients, the whole network in `.env` | ✅ Done |
| 2. Services | Q, NS, MS and NOVA with the GalaxyNet commands, registration mail | ✅ Done |
| 3. Linking and roles | Several hubs, linkd (region, ping, failover), oper roles, server allow and block lists, services failover | ✅ Done |
| 4. Nicks and mail | Nick expiry after 90 days, permanent nicks on request, Mailpit test inbox | ✅ Done |
| 5. Website | Connect, register, channels, the command reference, guidelines, bot flags; GitHub Pages or your own server | ✅ Done |
| 6. Website sections | History, servers, policy, committees, operators, support, Cservice, Spam-Com, helpers, School, Gazette; every command checked and shown with services' real replies | ✅ Done |
| 7. services2 and failover | MS and NOVA on services2 as on the old network; a standby services process on a shared MySQL, MariaDB or PostgreSQL database that takes over and hands back; the database as a three-node cluster (Patroni or Galera) behind dbproxy; the twins NS2, Q2, MS2 and NOVA2; deployment and maintenance guides, and running without Docker; `AUTH` in NS's login reminder | ✅ Done |
| 8. Cservice by services | **8a** lost passwords by mail (`NS LOSTPASS`), confirmed email changes (`NS EMAIL`, no free mail), nick changes keeping access (`NS CHANGENICK`), bot flags with a `[BOT]` marker (`NS BOTFLAG`), rejected channels wait 14 days ✅ · **8b** channel transfers (`Q TRANSFER`: 60 days, new owner at 499, staff approval), Spam-Com warnings, NOOP and suspensions (`Q SPAM`, the `spamcom` oper role) ✅ · **8c** helper training (`OS TRAINING`), trial links for new servers (`OS SERVER TRIAL`) ✅ | ✅ Done |
| 9. Later | GeoDNS for `irc.<domain>`, a web form for Cservice requests, the Gazette's archive of old issues | 💡 Future |
