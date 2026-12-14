# Security

## Reporting a vulnerability

Please open a private security advisory on GitHub (**Security → Advisories → Report a vulnerability**) rather than a
public issue. Do not publish exploit details, passwords or users' addresses in issues.

## Hardening checklist

- **Keep `secrets/` private.** It holds the oper and link passwords, the services secrets and the TLS keys.
  `setup.sh` creates it, `.gitignore` lists it, and the Docker build context leaves it out. Never commit it.
- **Use TLS for links and opers.** Servers recognise each other by certificate fingerprint, and `/oper` works only
  over TLS. Use your own CA or a trusted one (`scripts/issue-cert.sh`) for anything public.
- **Keep hubs closed to clients.** Hubs listen only on server ports. Firewall them so only your leaves and services
  reach ports 7000 and 7001.
- **Choose opers deliberately.** `scripts/oper.sh` grants roles; give `netadmin` to few people, and `serveradmin`
  only on that person's own server. Passwords are stored as argon2 hashes.
- **Decide which servers may join.** Use the server policy (`/msg OS SERVER`) in `ALLOWLIST` mode on a public
  network, so an unknown server cannot link.
- **Keep the test inbox local.** Mailpit accepts any login and binds to loopback; never expose it. Send real mail
  through a provider with SPF and DKIM for your domain.
- **Run the test suites on test networks.** `perm_test.sh` and `policy_test.sh` empty the services database.
