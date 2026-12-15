# User guide

How to get on the network, keep your nick and use the services. Names below are the defaults (`galaxynet.cc`); your network may use its own. Channel owners: see the [channel owners guide](CHANNEL-OWNERS.md).

## Connecting

| | |
| --- | --- |
| Server | `irc.galaxynet.cc` (a random leaf near you), or a leaf by name, e.g. `sg1.galaxynet.cc` |
| Ports | `+6697` with SSL (recommended; in mIRC the `+` turns SSL on), or `6667` without |
| mIRC | `/server irc.galaxynet.cc +6697` |
| HexChat | `/server -ssl irc.galaxynet.cc 6697` |
| irssi | `/connect -tls irc.galaxynet.cc 6697` |
| WeeChat | `/server add galaxynet irc.galaxynet.cc/6697 -tls`, then `/connect galaxynet` |
| Other clients | The Lounge and others: server `irc.galaxynet.cc`, port 6697, SSL/TLS on |
| No client? | The web chat: [chat.galaxynet.cc](https://chat.galaxynet.cc) in your browser, with SSL to the servers |
| Is SSL on? | `/whois YourNick` says you are "using a Secure Connection" |

The hubs (`hub.*`) are for servers only and refuse clients. If one leaf is down, connect to `irc.galaxynet.cc` again or pick another leaf: everyone is on the same network.

Your address is shown cloaked (`GalaxyNet-1A2B3C4D.isp.net`), so others do not see your real IP.

## Your nick (NS)

Register your nick so nobody else can use it. Use your ISP, school or work e-mail address: free mail (Gmail, Yahoo, Hotmail, ...) is refused, as on the original GalaxyNet.

```
/nick YourNick
/msg NS REGISTER you@singnet.com.sg
```

Services **generate your password** and mail it to you (it is shown on IRC if the network has mail turned off). Each time you connect, log in with:

```
/msg NS@services.galaxynet.cc AUTH YourNick <password>
```

Sending it to `NS@services.galaxynet.cc` makes sure your password only goes to the real services. In mIRC you can put that line in *Perform* so it runs on every connect.

| Task | Command |
| --- | --- |
| Change your password | `/msg NS PASS <old> <new>` (the old one is checked first) |
| Someone is using your nick | `/msg NS REMOVE YourNick <password>` |
| Your own record / someone else's | `/msg NS WHOAMI` &nbsp; `/msg NS WHOIS <nick>` |
| Lost your password | `/msg NS LOSTPASS YourNick`: a code goes to your registered address; then `/msg NS LOSTPASS YourNick <code>` gives a new password |
| Move to a new e-mail address | `/msg NS EMAIL new@yourisp.com.sg`, then `/msg NS EMAIL CONFIRM <code>` from the mail (no free mail) |
| Change your nick, keeping your channel access | logged in: `/nick NewNick`, then `/msg NS CHANGENICK` (the old nick is released) |
| Run a bot | register the bot's nick with your own address, then `/msg NS BOTFLAG APPLY <bot> <what it does>`; one bot per person (the website's Bot flags page) |
| Drop your registration | `/msg NS UNREGISTER` |
| Help | `/msg NS HELP` |

If you are not logged in within a minute, services change the nick of anyone using your registered nick.

### Keeping your nick

A registered nick is **removed when nobody has logged in to it (AUTH) for 90 days**. Logging in once restarts the 90 days, and so does staying connected while logged in. `/msg NS PERM STATUS` shows when each of your nicks expires.

In special cases a nick can be kept forever: for example, you run a well-known channel or service, or you will be away for a long time. Apply, and say why; the network admins decide case by case, and you get a memo with the answer:

```
/msg NS PERM APPLY I founded #Singapore in 2003 and will be overseas for a year
/msg NS PERM STATUS          (pending, or when your nicks expire)
/msg NS PERM CANCEL          (withdraw it)
```

## Memos (MS)

Leave a note for someone who is offline. They see it when they next log in.

| Task | Command |
| --- | --- |
| Send | `/msg MS NOTE <nick> <text>` |
| List / read / delete | `/msg MS LIST` &nbsp; `/msg MS READ 1` &nbsp; `/msg MS ERASE 1` |
| Forward memos to your e-mail | `/msg MS EMAIL you@isp.com` then `/msg MS SET EMAILFWD ON` |

## Channels

| Task | Command |
| --- | --- |
| Join | `/join #Channel` |
| Who runs it, what it is about | `/msg Q CHANINFO #Channel` |
| Your access on it / everywhere | `/msg Q ACCESS #Channel` &nbsp; `/msg Q GACCESS` |
| Get your op or voice (if you have access) | `/msg Q OPME #Channel` &nbsp; `/msg Q VOICEME #Channel` |
| Leave a channel's access list | `/msg Q REMOVEME #Channel` |
| Do not be asked to support channel applications | `/msg Q CHANSUP OFF` |

Want your own registered channel? See the [channel owners guide](CHANNEL-OWNERS.md).

## Help and abuse

* Ask in **#Cservice** (`HELP_CHANNEL`) for help with nicks and channels.
* Report abuse (flooding, impersonators, bots) in **#Outerlimits** (`ABUSE_CHANNEL`). Give the nick, the channel and the time.
* Report spam and adverts to Spam-Com in **#Spam** (`SPAM_CHANNEL`).
* Learn the basics in GalaxySchool's classes in **#GalaxySchool** (`SCHOOL_CHANNEL`), or its lessons on the website.
* `/msg NS HELP`, `/msg Q HELP COMMANDS`, `/msg MS HELP`, `/msg NOVA HELP` list every command. [SCREENSHOTS.md](SCREENSHOTS.md) shows what each one answers.
* `/LUSERS` shows how many people are on, `/MAP` or `/LINKS` the servers, `/MOTD` the server message.

## Being a good user

* Do not flood (many lines quickly), mass-invite or advertise. Servers disconnect floods (`Excess Flood`), and a server that lets many bots or floods through can be removed from the network.
* Do not run bots without the channel owner's permission.
* Never give anyone your password. Staff never ask for it.
