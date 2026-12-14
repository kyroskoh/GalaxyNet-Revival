---
order: 2
title: Your nick
summary: Register your nick with NS, log in, and keep it.
---

## Register

```
/msg NS REGISTER you@yourisp.com.sg
```

Use your ISP, school or work address. Free mail is refused. NS mails you a password.

## Log in

Each time you connect:

```
/msg NS AUTH YourNick <password>
```

Send your password only to NS. Staff never ask for it.

## Change your password

```
/msg NS PASS <old> <new>
```

## Keep it

A nick nobody logs in to for 90 days is released. Log in now and then, or apply to keep it for good:

```
/msg NS PERM APPLY <reason>
```

## Try it

Check what NS knows about you:

```
/msg NS WHOAMI
```
