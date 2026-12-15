# Let's Encrypt certificates

Users who connect to `irc.<domain>` on port 6697 get no certificate warning when the leaves have certificates from a public CA. `scripts/letsencrypt.sh` gets them from **Let's Encrypt** (or ZeroSSL, or your own ACME CA such as step-ca) and renews them. Settings are in `.env` (`CERT_MODE`, `ACME_*`); the other certificate modes are in the README's [TLS certificates](../README.md#tls-certificates).

## Why one certificate per server

Servers recognise each other by their **key's fingerprint** (`spkifp`), not by who signed the certificate. A single wildcard certificate and key copied to every server would give every server the same fingerprint: the hubs could not tell them apart, and anyone with that key on any one machine could pose as the hub. So:

* **Each server keeps its own key.** The script asks the CA to certify the key the server already has, so its fingerprint never changes on renewal and nothing else needs updating.
* Two servers with the same key are refused.
* A wildcard is still possible (`CERT_WILDCARD=yes`): each server then gets its own `*.<domain>` certificate, for its own key.

What each certificate holds:

| Server | Names |
| --- | --- |
| a leaf | its name (`sg1.<domain>`) and `IRC_HOSTNAME` (`irc.<domain>`) |
| a hub | its name. Users never connect to hubs, so they keep their own certificate unless you list them |
| every one | `*.<domain>` and `<domain>` with `CERT_WILDCARD=yes`; the names in `CERT_EXTRA_SANS` |
| another host (`webchat`, ...) | the names you give it |

IP addresses and private names (`.local`, `.lan`, `.internal`, names without a dot) can't be in a public certificate: they are left out, with a message.

## Before you start

| What | Why |
| --- | --- |
| DNS hosted where an API can change it | The **DNS-01 challenge** is the only one used: `irc.<domain>` points at several leaves, so a web challenge could reach the wrong one, and a wildcard needs DNS-01 anyway |
| That provider's API credentials | acme.sh puts the `_acme-challenge` TXT records there. Over 150 providers are supported: see [acme.sh's DNS API list](https://github.com/acmesh-official/acme.sh/wiki/dnsapi) |
| `git`, `curl`, `openssl` on each machine | The script fetches a pinned copy of acme.sh with git and checks its commit |
| No `CAA` record, or one that allows the CA | For Let's Encrypt: `<domain>. CAA 0 issue "letsencrypt.org"` |

The server's ports and firewall do not matter: the CA never connects to the servers.

A certificate that is not a server's, such as the web chat's (`issue webchat chat.<domain>`), needs the ACME settings below but not `CERT_MODE=acme`, so the servers can keep their own certificates.

## Setting it up

1. In `.env`, choose the mode and your DNS provider:

   ```sh
   CERT_MODE=acme
   ACME_SERVER=letsencrypt_test      # the staging CA first: its limits are generous
   ACME_DNS=dns_cf                   # Cloudflare; dns_aws, dns_dgon, dns_nsupdate, ...
   ACME_EMAIL=admin@galaxynet.cc    # optional
   ```

2. Put the provider's credentials, as acme.sh names them, in `secrets/acme/dns.env`. It stays private (mode 600) and is never committed:

   ```sh
   mkdir -p secrets/acme
   echo 'CF_Token=your-cloudflare-api-token' > secrets/acme/dns.env
   chmod 600 secrets/acme/dns.env
   ```

   **Porkbun** (galaxynet.cc's DNS): `ACME_DNS=dns_porkbun`, with the two keys from [porkbun.com/account/api](https://porkbun.com/account/api):

   ```sh
   PORKBUN_API_KEY=pk1_...
   PORKBUN_SECRET_API_KEY=sk1_...
   ```

   Porkbun only lets a key change a domain once that domain's **API Access** is switched on (Domain Management > Details). Limit the key: the `dns` scope only, the domain `galaxynet.cc` only, and the IP addresses of the machines that run the script. Leave Porkbun's Cloudflare proxy **off** for the IRC records (`irc`, `sg1`, `hub`, ...): the proxy carries web traffic only, so IRC clients and server links could not get through it.

3. A new network: run `./setup.sh` as usual. With `CERT_MODE=acme` it gives every server a self-signed placeholder, so the network can start. An existing network keeps its keys: switching the mode changes nothing yet.

4. Get the certificates, check them, then switch to the real CA:

   ```sh
   ./scripts/letsencrypt.sh renew          # staging certificates for the leaves running here
   ./scripts/letsencrypt.sh status
   # in .env: ACME_SERVER=letsencrypt
   ./scripts/letsencrypt.sh renew          # changing the CA makes every certificate due
   ```

   Each server running on that machine reloads its new certificate, and the script checks that the server presents it. Nothing restarts, and no one is disconnected.

5. Renew automatically. The script renews nothing until a certificate is due, so run it twice a day:

   ```sh
   ./scripts/letsencrypt.sh cron            # prints a line for crontab -e
   ```

## Several machines

Run the script **on each machine, for the servers there**. Keys never leave the machine they belong to. `ACME_SERVERS=local` (the default) means the leaves running here. Give ids to include a hub, a server that is not running yet, or another host:

```sh
ACME_SERVERS=sg1,sg2,webchat     # in .env on that machine
./scripts/letsencrypt.sh renew sg3          # or once, by hand
```

Each machine uses the same DNS credentials (or ones limited to the `_acme-challenge` records; see DNS alias mode below). Each machine has its own CA account in `secrets/acme/`.

## Commands

| Command | What it does |
| --- | --- |
| `renew [--force] [id ...]` | Issues or renews what is due: no certificate yet, a self-signed one, a third of the lifetime left (or `ACME_RENEW_DAYS`), changed names, a key that does not match, or a new `ACME_SERVER`. `--force` renews now |
| `issue [--new-key] <id> [name ...]` | Issues one now. For a host that is not a server, give its names once; later renewals read them from the certificate. `--new-key` replaces the key |
| `status [id ...]` | Issuer, names, expiry and whether it is due. Exit code 0 = fine, 1 = past its renewal time, 2 = expired: use it for monitoring |
| `revoke <id>` | Revokes the certificate when its key was exposed. Then `issue --new-key <id>` |
| `cron` | Prints a crontab line: twice a day, at a random minute |

## Edge cases

* **Renewal timing**: a certificate renews when a third of its lifetime is left, so 90-day, 45-day and 6-day certificates (`ACME_PROFILE=shortlived`) all renew in time. Let's Encrypt no longer emails before expiry: watch `status`'s exit code instead.
* **A failed try** (DNS, credentials, CAA, rate limit) leaves the certificate in use untouched. The log is in `secrets/acme/state/<id>.log`, and the script prints its last lines with a hint. Automatic runs then wait `ACME_RETRY_WAIT` (1 hour) before trying that certificate again, because the CA limits failed validations. `--force` tries at once.
* **Recent validations are reused**: for a while after a name was validated, the CA issues for it again without a new challenge. A broken DNS setup can then go unnoticed until a new name is added or the validation runs out. Try changes with `ACME_SERVER=letsencrypt_test` and a new name.
* **A bad new certificate never goes in**: it must match the key, hold every name, include its chain and be valid now (a wrong clock shows here). The previous one is kept as `secrets/tls/<id>.cert.pem.prev`. If a server does not present the new certificate after reloading, the old one is put back.
* **A new key** (`issue --new-key`) changes the server's fingerprint. The script updates `<ID>_SPKIFP` in `secrets/galaxynet.env` and reloads the servers on this machine. **Servers on other machines** still pin the old fingerprint: copy `secrets/galaxynet.env` there and run `./scripts/reload.sh`, or that server's links fail.
* **Keys the CA takes**: EC P-256 or P-384 (the default, `CERT_KEY_TYPE=ec`) and RSA 2048 to 4096. Others are refused; `issue --new-key` makes a suitable one.
* **DNS that is slow or split**: acme.sh checks public DNS for the TXT record before asking the CA. When your DNS answers differently inside, set `ACME_DNS_SLEEP` (seconds to wait instead).
* **DNS alias mode**, when the domain's DNS has no API or you don't want to give out its credentials: make `_acme-challenge.<name>` a CNAME to `_acme-challenge.<other domain>` and set `ACME_CHALLENGE_ALIAS=<other domain>`. Only the other domain's API credentials are then needed.
* **Your own DNS hook**: put an acme.sh-style `dns_<name>.sh` in `secrets/acme/dnsapi/` and set `ACME_DNS=dns_<name>`.
* **A private ACME CA** (step-ca, ...): `ACME_SERVER=https://ca.example.org/acme/acme/directory` and `ACME_CA_BUNDLE=/path/to/its/root.crt`.
* **ZeroSSL**: `ACME_SERVER=zerossl` needs `ACME_EMAIL`. acme.sh's own default CA is ZeroSSL, so the script always names the CA.
* **One run at a time**: a second run (cron and a manual one) stops with a message. A lock left by a crashed run is removed.
* **`setup.sh` and `issue-cert.sh` never overwrite a certificate from a CA** in `CERT_MODE=acme`. They only make or renew self-signed placeholders.
* **acme.sh** is fetched once into `secrets/acme/client` and checked against a pinned commit. To use an acme.sh you installed yourself, set `ACME_SH`. Backups (`scripts/backup.sh`) keep the CA account but leave the client out.
* The project folder's path, or `ACME_HOME`, can't contain spaces (acme.sh does not support them).

## Without Docker

The same commands work with [install-native.sh](DEPLOYMENT.md#quick-start-without-docker): a server counts as running here when its `galaxynet-ircd@<id>` unit is active, and it is reloaded with `systemctl reload`.

## Testing

`test/letsencrypt_test.sh` runs every case above against **Pebble**, Let's Encrypt's test CA, with real DNS-01 challenges, on the test network, and puts the certificates back afterwards. Like Let's Encrypt today, Pebble's certificates are for TLS servers only. The test checks that leaves still link with them, because server links match the key's fingerprint, not the CA.
