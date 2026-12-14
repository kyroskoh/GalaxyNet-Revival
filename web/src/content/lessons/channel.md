---
order: 3
title: Your channel
summary: Register a channel through NOVA and run it with Q.
---

## Apply

Join your channel, then name six supporters with registered nicks:

```
/msg NOVA REGISTER #yourchannel nick1 nick2 nick3 nick4 nick5 nick6
```

Cservice staff decide. Check where your application stands:

```
/msg NOVA STATUS
```

## Levels

Once approved, you own the channel at 500. Give others access:

```
/msg Q ADD #yourchannel nick 100
```

100 is an operator, 450 a manager who can add people and change settings.

## Settings

```
/msg Q SET #yourchannel STRICTTOPIC ON
```

See every setting at once:

```
/msg Q STATUS #yourchannel
```

## Try it

Ask Q for ops in a channel where you have access:

```
/msg Q OPME #yourchannel
```

The [channel owners guide](../../channels/) has the rest.
