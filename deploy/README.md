# KYISA CMS: AWS deployment runbook

Everything runs on one small EC2 instance, the cheapest setup that is still production-sound:

```
Namecheap DNS ──► Elastic IP ──► EC2 t4g.micro (Ubuntu 24.04, ARM)
                                   ├─ caddy   :80/:443  automatic Let's Encrypt SSL
                                   ├─ web     Django + Gunicorn
                                   ├─ db      PostgreSQL 16 (on the EBS disk)
                                   └─ redis   cache / rate limits
Uploaded media ──► Cloudinary        Email ──► Brevo API
```

**CI/CD.** Every push and pull request to `main` runs `.github/workflows/deploy.yml`:
Django checks, tests against Postgres, and a Docker build. On `main` it then ships the code to
EC2, builds the image there, starts it, and waits for `/healthz/`. If the health check
fails, it rolls back to the previous release automatically.

## Monthly cost (on-demand, approximate)

| Item | Cape Town `af-south-1` | Frankfurt `eu-central-1` |
|---|---|---|
| EC2 t4g.micro (2 vCPU, 1 GB + 2 GB swap) | ~$8 | ~$7 |
| EBS gp3 20 GB | ~$2 | ~$2 |
| Public IPv4 (Elastic IP) | ~$3.60 | ~$3.60 |
| EBS snapshots (7 daily, incremental) | ~$1 | ~$1 |
| **Total** | **~$15** | **~$14** |

The $200 free-plan credit covers this for the full 6 months. Cloudinary (free plan),
Let's Encrypt, Brevo (free tier) and GitHub Actions (free minutes) add nothing.
If the instance runs out of memory under real traffic, resize it to t4g.small (~$15/mo more).
That takes one stop/start, with no code changes.

---

## Fast path: one script (replaces steps 1, 2 and the key parts of 5)

```bash
aws login                                   # as an IAM/SSO admin, never the root user
BUDGET_EMAIL=<alerts address> bash deploy/provision-aws.sh
```

It creates the budget alert, key pairs, security group, the t4g.micro instance (bootstrapped
automatically on first boot), the Elastic IP and the daily snapshot policy, then prints the four
GitHub secrets. Keys are written to `.aws-provision/` (git-ignored). Continue at step 3.

**Free plan notes.** t4g.micro is Free Tier eligible, but usage still draws down the credits (~$14/month,
so the $100 sign-up credit covers about 6 months). The script uses *standard* CPU credits so a busy
instance slows down instead of running up surplus charges. A Free plan account closes when the
credits or the 6 months run out: **upgrade to the Paid plan before then** or the site goes down.

## 1. AWS setup (console, one time)

1. **Budget alert first.** Billing → Budgets → Create budget → Monthly cost budget, **$20**, email alert at 80%.
2. **Region.** Choose Africa (Cape Town). It is opt-in: Account → AWS Regions → Enable `af-south-1` (takes a few minutes).
3. **Key pair.** EC2 → Key Pairs → Create, ED25519, `.pem`. This is *your* admin key. Keep it out of the repo (`*.pem` is git-ignored).
4. **Security group** `kyisa-web`, inbound:
   - TCP 22 from `0.0.0.0/0` (GitHub Actions runners have no fixed IPs; the server only accepts SSH keys and runs fail2ban)
   - TCP 80 and TCP 443 from `0.0.0.0/0`, plus UDP 443 (HTTP/3)
5. **Launch instance.** Ubuntu Server 24.04 LTS, **64-bit (Arm)**, type **t4g.micro**, the key pair and security group above, 20 GiB **gp3** disk.
6. **Elastic IP.** EC2 → Elastic IPs → Allocate → Associate with the instance. Note the IP.
7. **Daily snapshots** (off-instance backups). EC2 → Lifecycle Manager → Create EBS snapshot policy → target the instance's volume (tag it `Backup=kyisa`), every 24h, retain 7.

## 2. Bootstrap the server (one time)

On your PC, create the key GitHub Actions will use to deploy:

```bash
ssh-keygen -t ed25519 -f kyisa_deploy -N "" -C "github-actions-kyisa"
```

Copy the bootstrap script up and run it with the **public** key:

```bash
scp -i your-admin-key.pem deploy/bootstrap-ec2.sh ubuntu@<ELASTIC_IP>:~
ssh -i your-admin-key.pem ubuntu@<ELASTIC_IP> "sudo bash bootstrap-ec2.sh '$(cat kyisa_deploy.pub)'"
```

This installs Docker, adds 2 GB of swap, hardens SSH, enables automatic security updates and
fail2ban, creates the `deploy` user, and schedules the nightly database dump.

## 3. Production secrets on the server

```bash
ssh -i your-admin-key.pem ubuntu@<ELASTIC_IP>
sudo -u deploy nano /opt/kyisa/.env
```

Paste in [`env.production.example`](env.production.example) and fill every value. Copy the current
integration keys from Railway → Variables. Generate `SECRET_KEY` and `DB_PASSWORD` with
`python3 -c "import secrets; print(secrets.token_hex(32))"`, and put the same DB password inside `DATABASE_URL`.

Secrets live only in this file (mode 600). They are never in git or in GitHub.

## 4. Cloudinary

1. cloudinary.com → sign in (or sign up, free plan) → **Dashboard → Product Environment Credentials**.
2. Put `Cloud name`, `API Key` and `API Secret` into `/opt/kyisa/.env` with `STORAGE_BACKEND=cloudinary`.
3. Settings → Security: turn on **"Strict transformations"**. ID documents and bank slips are
   personal data, so consider marking those uploads `authenticated` (private) rather than public.

## 5. GitHub secrets

Repo → Settings → Environments → New environment **`production`**. Optionally add yourself
under "Required reviewers" so each deploy waits for your approval (a useful SOC2 change-control record).
Add these **environment secrets**:

| Secret | Value |
|---|---|
| `EC2_HOST` | the Elastic IP |
| `EC2_USER` | `deploy` |
| `EC2_SSH_KEY` | contents of the private key file `kyisa_deploy` |
| `EC2_KNOWN_HOSTS` | output of `ssh-keyscan -t ed25519 <ELASTIC_IP>` |

Then delete `kyisa_deploy` from your PC, or store it in your password manager.

## 6. First deploy

Push to `main`, or Actions → CI/CD → Run workflow. The deploy job builds and starts the stack.
The final "Public HTTPS check" only passes once DNS points at the server (step 8).

## 7. Move the data from Railway

```bash
# On your PC: dump the Railway database (Railway → Postgres → Connect → public URL)
# Plain SQL, not -Fc: a custom-format dump from a newer local pg_dump (e.g. 18)
# cannot be read by the server's pg_restore 16; plain SQL loads with psql 16.
pg_dump "<RAILWAY_DATABASE_PUBLIC_URL>" --clean --if-exists --no-owner --no-acl -f kyisa-railway.sql
scp -i your-admin-key.pem kyisa-railway.sql ubuntu@<ELASTIC_IP>:/tmp/

# On the server ("transaction_timeout" errors from a v17+ dump are harmless)
sudo docker stop kyisa-web
sudo docker exec -i kyisa-db sh -c 'psql -U "$POSTGRES_USER" -d "$POSTGRES_DB"' < /tmp/kyisa-railway.sql
sudo docker start kyisa-web && shred -u /tmp/kyisa-railway.sql
```

Media files are already in Cloudinary, so nothing else needs copying as long as Railway used the same Cloudinary account.

## 8. Namecheap DNS (do this last; it is the cut-over)

Namecheap → Domain List → `kyisa.org` → **Manage → Advanced DNS**.

1. A day before: set the TTL of the existing `@` and `www` records to **5 min**.
2. Under **Host Records**, replace whatever points at Railway (CNAME/ALIAS/URL Redirect) with:

   | Type | Host | Value | TTL |
   |---|---|---|---|
   | A Record | `@` | `<ELASTIC_IP>` | 5 min |
   | CNAME Record | `www` | `kyisa.org.` | 5 min |

3. **Do not touch** the MX records or the TXT records (SPF, DKIM, `brevo-code`, DMARC) under
   *Mail Settings*. Those keep `it@kyisa.org` (Private Email) and Brevo sending working.
4. Optional: add a CAA record `@ → 0 issue "letsencrypt.org"` so only Let's Encrypt can issue certificates for the domain.

Check: `nslookup kyisa.org` should return the Elastic IP. Caddy then gets the SSL certificate
within about a minute. Watch it with `sudo docker logs -f kyisa-caddy`. Renewal is automatic.

Finally, turn the Railway service off. The M-Pesa and Verifisha callback URLs stay the same because the domain hasn't changed.

---

## Day-to-day

| Task | Command (on the server) |
|---|---|
| Status | `sudo docker ps` |
| App logs | `sudo docker logs -f --tail 100 kyisa-web` |
| Django shell | `sudo docker exec -it kyisa-web python manage.py shell` |
| Create admin | `sudo docker exec -it kyisa-web python manage.py createsuperuser` |
| Manual backup | `sudo -u deploy /opt/kyisa/current/deploy/backup.sh` |
| Restore a backup | `sudo docker exec -i kyisa-db sh -c 'pg_restore -U "$POSTGRES_USER" -d "$POSTGRES_DB" --clean --if-exists' < /opt/kyisa/backups/<file>.dump` |
| Roll back | Actions → re-run the deploy job of an earlier successful commit, or `git revert` and push |

**Rollback caveat.** An automatic rollback restores the previous *code*. Database migrations that
already ran stay applied, so keep migrations backward-compatible (add columns before using them; drop them in a later release).
