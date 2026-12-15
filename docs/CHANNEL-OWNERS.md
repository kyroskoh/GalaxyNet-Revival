# Channel owners guide

How to register a channel through NOVA and run it with Q. Names below are the defaults; your network may use its own. The full command list is in the README's command reference; this guide is the walk-through.

## 1. Register your channel (NOVA)

As on the original GalaxyNet, channels are not registered on the spot: you apply, with **6 supporters**, and the channel staff approve it.

1. Register and log in to your nick ([user guide](USERS.md)).
2. Create the channel and stay in it: `/join #MyChannel`
3. Ask six people with **registered nicks** to support you, then apply:
   ```
   /msg NOVA REGISTER #MyChannel nick1 nick2 nick3 nick4 nick5 nick6
   ```
   Each supporter gets a memo saying they were named. Anyone who does not want to be asked can set `/msg Q CHANSUP OFF`.
4. Check where your application is: `/msg NOVA STATUS`. Change your mind: `/msg NOVA CANCEL`.
5. When staff approve it, NOVA tells you and you get the **registration letter** by e-mail, with the Cservice Quick Start Guide. Q joins your channel and you have **level 500** (owner).

If it is rejected, NOVA gives the reason. Fix it and apply again **after 14 days**: until then nobody may apply for that channel. `/msg NOVA STATUS` shows the reason and the date.

## 2. Access levels

Everyone on the channel's list has a level from 1 to 500. A level gives every command at that level and below.

| Level | Typical use | What they can do |
| --- | --- | --- |
| 50 | regulars | `VOICEME`, `INVITE`, `KEY` |
| 100 | trusted | `OPME`, `VOICE`, change the topic, send channel notes |
| 150 | ops | `OP` / `DEOP` others |
| 200 | ops who ban | `BAN`, `KICK`, `KICKBAN`, `UNBAN` |
| 300 | senior ops | permanent bans `PBAN` / `UNPBAN` |
| 350 | | `CLEAR` modes, bans, ops, voices |
| 400 | managers | `AOP` / `AVOICE`, `DEOPNU`, `STATUS` |
| 450 | co-owners | `ADD`, `CHLV`, `REMOVE`, `SET` |
| 499 | | `CYCLE`, `CHANNOTELVL` |
| 500 | owner | `CLEARLIST`, `CLEARPBANS`, `FORGET`, `RESET` |

Nobody can change or remove someone at their own level or above.

| Task | Command |
| --- | --- |
| Add someone | `/msg Q ADD #MyChannel nick 150` |
| Change their level | `/msg Q CHLV #MyChannel nick 200` |
| Remove them | `/msg Q REMOVE #MyChannel nick` |
| The list / one person | `/msg Q LIST #MyChannel` &nbsp; `/msg Q CHECK #MyChannel nick` |
| Auto-op / auto-voice on join | `/msg Q AOP #MyChannel nick ON` &nbsp; `/msg Q AVOICE #MyChannel nick ON` |

## 3. Settings

`/msg Q SET #MyChannel <setting> <value>` (level 450). `/msg Q STATUS #MyChannel` shows them all.

| Setting | Use it to |
| --- | --- |
| `CHANINFO <text>` | describe the channel (shown by `/msg Q CHANINFO`) |
| `DEFMODE +ntk key` | set the modes Q keeps (`STRICTMODE ON`, the default) |
| `DEFTOPIC <text>` + `STRICTTOPIC ON` | keep a fixed topic |
| `STRICTOPS ON` | only people on Q's list may be opped |
| `NOOP ON` | nobody may be opped (Q does everything). If Spam-Com turned it on, only Spam-Com can turn it off |
| `CHANNOTELVL 200` / `NOCHANNOTES ON` | who may send channel notes, or none |

## 4. Keeping order

| Task | Command (level) |
| --- | --- |
| Kick / ban / both | `/msg Q KICK #MyChannel nick reason` · `BAN` · `KICKBAN` (200) |
| Bans | `/msg Q BANS #MyChannel` · `UNBAN #MyChannel nick` (200) |
| Permanent bans (Q puts them back) | `/msg Q PBAN #MyChannel *!*@host.example reason` · `PBANS` · `UNPBAN` (300) |
| Remove all ops from users not on the list | `/msg Q DEOPNU #MyChannel` (400) |
| After a takeover | `/msg Q CLEAROPS #MyChannel`, `CLEARBANS`, `CLEARMODES`, then `OPME` (350) |
| Rejoin Q / reset the channel | `/msg Q CYCLE #MyChannel` (499) |

Floods, spam bots or takeover attempts you cannot handle: ask in **#Cservice**, or report in **#Outerlimits**.

Your channel answers for spam sent to promote it. Spam-Com first warns you by memo, then can stop Q giving ops (NOOP) or suspend the channel. Ask in **#Spam** to have it lifted.

## 5. Handing over or giving up

* To hand the channel to someone else, once it has been registered for at least 60 days:
  1. Add them at **499**: `/msg Q ADD #MyChannel nick 499`.
  2. Ask Q: `/msg Q TRANSFER #MyChannel nick`. They get a memo.
  3. They accept: `/msg Q TRANSFER #MyChannel ACCEPT`.
  4. Cservice staff approve it. The new owner gets 500, and you keep 499.

  Either of you can check with `TRANSFER #MyChannel STATUS`, or stop it with `TRANSFER #MyChannel CANCEL`, until staff decide.
* `/msg Q FORGET #MyChannel` drops the registration (owner only). Everyone's access is gone.
