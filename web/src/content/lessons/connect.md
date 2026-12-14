---
order: 1
title: Connect
summary: Get on the network with mIRC, HexChat or any IRC client.
---

## Pick a client

On Windows, mIRC is what most of us started with, and it still works. HexChat runs on Windows and Linux; WeeChat and irssi run in a terminal.

## Connect

The server address and ports are on the [home page](../../#connect). In mIRC, type one line:

```
/server -e <address> 6697
```

`-e` means SSL. If your client is too old for SSL, use port 6667 without `-e`.

## Pick a nick

```
/nick YourNick
```

Nicks start with a letter and can't have spaces. If yours is taken, the server tells you.

## Try it

Join the help channel and say hello:

```
/join #Cservice
```
