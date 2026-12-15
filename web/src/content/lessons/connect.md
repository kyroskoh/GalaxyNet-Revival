---
order: 1
title: Connect
summary: Get on the network with mIRC, HexChat or any IRC client.
---

## Pick a client

On Windows, mIRC is what most of us started with, and it still works. HexChat runs on Windows and Linux; WeeChat and irssi run in a terminal.

## Connect with SSL

The server address is on the [home page](../../#connect). Use port **+6697**: in mIRC the `+` turns on SSL, which keeps your messages and your NS password away from anyone between you and the server. In mIRC, type one line:

```
/server <address> +6697
```

In HexChat, `/server -ssl <address> 6697`. In irssi, `/connect -tls <address> 6697`. In WeeChat, `/server add galaxynet <address>/6697 -tls`, then `/connect galaxynet`.

To keep it in mIRC: *Tools → Options → Connect → Servers*, add the address with the port `+6697`.

No client at all? The web chat on the [home page](../../) works in the browser and connects with SSL too.

## Check that SSL is on

```
/whois YourNick
```

The reply says you are "using a Secure Connection". If your client warns about the server's certificate, the [home page](../../#ssl) says what to do. Only a client too old for SSL should use port 6667, without the `+`.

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
