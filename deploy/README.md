# Hosting: one free Oracle Cloud VM in Jerusalem

Production (`main`) and playtesting (`dev`) run side by side on a single
Always Free VM in Oracle Cloud's **Israel Central (Jerusalem)** region. It costs
nothing, never sleeps, and is ~10–20 ms from the players instead of the
~114 ms Railway's EU West measured. That distance is worth more than any
netcode change: prediction and jitter buffering can only hide it.

Everything is in [`oracle/`](oracle/):

| File | What it is |
|---|---|
| `main.tf` | A Resource Manager stack: network, firewall rules, the VM. |
| `cloud-init.yaml` | First-boot payload; carries the three files below onto the VM. |
| `bootstrap.sh` | Runs once at first boot: swap, firewall, Docker, Caddy, the deploy timer. |
| `hasalon-deploy.sh` | Runs every minute: rebuilds an environment when its branch moves on GitHub. |
| `Caddyfile` | HTTPS and the reverse proxy for both environments. |
| `build-stack.ps1` | Packs the above, plus your SSH public key, into the zip Oracle takes. |

## Standing it up (about 15 minutes, once)

**1. Sign up** at <https://signup.cloud.oracle.com>. Choose **Israel Central
(Jerusalem)** as the home region. The home region is permanent, and Always
Free resources exist only in it. Oracle asks for a card to verify identity; the
free tier does not charge it.

**2. Build the stack zip** (needs `~/.ssh/hasalon_oracle.pub`; the script tells
you how to make one if it is missing):

```bash
powershell -File deploy/oracle/build-stack.ps1
```

**3. Create the stack.** In the Oracle console: ☰ → Developer Services →
Resource Manager → Stacks → **Create stack** → *My configuration* → *.Zip file*
→ upload `deploy/oracle/dist/hasalon-oracle-stack.zip` → Next (the defaults are
right) → Next → tick **Run apply** → Create.

**4. Wait.** The apply job takes ~2 minutes and prints the addresses under
*Outputs*. The VM then needs about 10 more minutes to install Docker and
build both branches before the site answers.

If the apply fails with **Out of host capacity**, the free ARM machines in
Jerusalem are taken for now. Edit the stack's variables, set `shape` to
`VM.Standard.E2.1.Micro` (the free 1 GB AMD machine; bootstrap adds swap for
the build), and apply again. Or retry A1 later.

**5. Keep it from being reclaimed.** Oracle may *stop* an Always Free VM that
sits idle for a week (CPU, network and memory all under 20%), which describes a
family game server between game nights. Upgrading the account to **Pay As You
Go** (☰ → Billing → Upgrade and manage payment) removes that, and the Always
Free resources stay free. Otherwise, if the site is down, start the instance
again from the console. Its IP does not change.

## How it deploys

The box pulls; nothing pushes. Every minute `hasalon-deploy` asks GitHub what
`main` and `dev` point at, and rebuilds whichever moved. **Merging is the
deploy**, with no secrets in GitHub and nothing to repoint:

| Branch | Container | Address |
|---|---|---|
| `main` | `hasalon-main` → 127.0.0.1:3001 | `https://<ip-with-dashes>.sslip.io`, or `https://<ip>` |
| `dev` | `hasalon-dev` → 127.0.0.1:3002 | `https://dev.<ip-with-dashes>.sslip.io`, or `https://<ip>:8443` |

Each environment has two addresses because each certificate can fail on its
own. sslip.io is free wildcard DNS (`1-2-3-4.sslip.io` resolves to `1.2.3.4`),
but Let's Encrypt's per-domain rate limit is shared by everyone using it, so an
issuance can be refused for a few hours. The bare-IP address uses Let's
Encrypt's 6-day IP certificates, which have no such neighbours. To use a real
domain instead, point an A record at the box and add a block to the Caddyfile.

A failed build leaves the previous container serving and is not retried until
the branch moves again. Which commit is live:

```bash
ssh -i ~/.ssh/hasalon_oracle ubuntu@<ip> "sudo docker ps --format '{{.Names}} {{.Label \"hasalon.commit\"}}'"
```

Deploy logs, and deploying right now instead of within the minute:

```bash
ssh -i ~/.ssh/hasalon_oracle ubuntu@<ip> "sudo journalctl -u hasalon-deploy -n 50 --no-pager"
```

```bash
ssh -i ~/.ssh/hasalon_oracle ubuntu@<ip> sudo hasalon-deploy
```

First-boot progress is in `/var/log/hasalon-bootstrap.log`.

## Secrets and settings

Each environment reads `/etc/hasalon/<branch>.env` on the box. Bootstrap writes
`NODE_ENV` and a random `ADMIN_TOKEN` (which unlocks `/admin`). Voice relay
needs `CF_TURN_KEY_ID` and `CF_TURN_KEY_TOKEN` added there; see the main
README's environment table. Edit over SSH, then recreate the container:

```bash
ssh -i ~/.ssh/hasalon_oracle ubuntu@<ip> "sudo docker rm -f hasalon-main && sudo hasalon-deploy"
```

The usage log lives in the `hasalon-<branch>-data` Docker volume at
`/app/data`, so it survives redeploys.

## Things that will bite

**One container per environment, always.** Rooms are in memory, so two copies
of an environment means two friends with the same code never see each other.
`hasalon-deploy` replaces the container; it never adds one.

**`/healthz` cannot tell you which build is running.** It returns the same JSON
in every version. Read the `hasalon.commit` label (above), or probe the protocol
with `npm run smoke -- <site>`, which fails with `BAD_VERSION` against a stale
build.

**Two firewalls.** The VCN security list (managed by `main.tf`) and the
instance's own iptables (opened by `bootstrap.sh`) both have to allow a port.
Oracle images ship iptables rules that drop everything but SSH, which is the
most common reason a new OCI box looks dead.

**Caddy's certificates live in the `caddy_data` volume.** Delete it and Caddy
re-requests from Let's Encrypt, which is rate-limited.

**A changed public IP** (only if the instance is terminated and recreated, not
on stop/start) needs `sudo hasalon-bootstrap` re-run, which rewrites the Caddy
addresses. The links people have saved change with it.

**Editing these files does not change a running box.** `main.tf` ignores
changes to cloud-init after creation, because cloud-init only runs at first
boot. To update the scripts on the box:

```bash
scp -i ~/.ssh/hasalon_oracle deploy/oracle/hasalon-deploy.sh ubuntu@<ip>:/tmp/ && ssh -i ~/.ssh/hasalon_oracle ubuntu@<ip> "sudo install -m 755 /tmp/hasalon-deploy.sh /usr/local/bin/hasalon-deploy"
```

The `Box` GitHub workflow tests all of this without an Oracle account. It
validates the stack, checks the rendered cloud-init carries each script byte
for byte, parses the Caddyfile, and runs `hasalon-deploy.sh` for real, with
`npm run smoke` against both containers. `bootstrap.sh` is the one piece it
cannot run, because it would install Docker over the runner's own.
