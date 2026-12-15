# Credits and licences

## GalaxyNet
GalaxyNet was a Singapore IRC network. Its "Pulsar" services were never published, so this project rebuilds their behaviour from the old public *GalaxyNet HelpDesk* command reference. It is a fan recreation and is not affiliated with the original operators.

## Software this builds on
| Project | Licence | Used for |
| --- | --- | --- |
| [UnrealIRCd](https://www.unrealircd.org/) | GPL-2.0-or-later | IRC servers (hub and leaves) |
| [Anope](https://www.anope.org/) | GPL-2.0 | IRC services |
| [The Lounge](https://thelounge.chat/) | MIT | The web chat |
| [PostgreSQL](https://www.postgresql.org/) | PostgreSQL Licence | The services' database |
| [Patroni](https://github.com/patroni/patroni) | MIT | Choosing and promoting the database primary |
| [etcd](https://etcd.io/) | Apache-2.0 | The database cluster's state (and the witness's vote) |
| [MariaDB](https://mariadb.org/) and [Galera](https://galeracluster.com/) | GPL-2.0 | The other database choice |
| [HAProxy](https://www.haproxy.org/) | GPL-2.0 | dbproxy, in front of the database cluster |
| [Astro](https://astro.build/) | MIT | The website |
| [acme.sh](https://github.com/acmesh-official/acme.sh) | GPL-3.0 | Let's Encrypt certificates |

These are downloaded or installed at build time, not part of this repository.

## Files derived from Anope
- `anope/conf/{nickserv,chanserv,memoserv,botserv,operserv,global}.conf` are generated from Anope 2.0.21's `*.example.conf`, with the services renamed and Q's access levels changed.
- `anope/modules/galaxynet.cpp` is an Anope module and links against Anope.

Because of this, the whole repository is released under the **GNU General Public License v2.0** (see `LICENSE`), the same licence as Anope.
