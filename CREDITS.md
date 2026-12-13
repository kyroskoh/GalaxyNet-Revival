# Credits and licences

## GalaxyNet
GalaxyNet was a Singapore IRC network. Its "Pulsar" services were never published, so this project rebuilds their
behaviour from the old public *GalaxyNet HelpDesk* command reference. It is a fan recreation and is not affiliated with
the original operators.

## Software this builds on
| Project | Licence | Used for |
|---|---|---|
| [UnrealIRCd](https://www.unrealircd.org/) | GPL-2.0-or-later | IRC servers (hub and leaves) |
| [Anope](https://www.anope.org/) | GPL-2.0 | IRC services |

UnrealIRCd and Anope are downloaded at build time. They are not part of this repository.

## Files derived from Anope
- `anope/conf/{nickserv,chanserv,memoserv,botserv,operserv,global}.conf` are generated from Anope 2.0.21's
  `*.example.conf`, with the services renamed and Q's access levels changed.
- `anope/modules/galaxynet.cpp` is an Anope module and links against Anope.

Because of this, these files fall under Anope's licence (GPL-2.0). Pick a GPL-compatible licence for this repository
(GPL-2.0 is the simplest) before you publish it.
