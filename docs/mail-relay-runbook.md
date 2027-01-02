# Internal mail relay runbook (Slice 16+)

Replace the legacy **pdc** internal→external SMTP relay. Outbound server mail (cron, alerts)
relays through **native Postfix on dedicated Ubuntu VMs** at **`mail.home.2123studios.com`**
(primary, kvm01) and **`mail2.home.2123studios.com`** (fallback, kif), forwarding to **Fastmail**.
The relay puts the name of the sending host in the `From` address.

See also:

- [certbot-runbook.md](certbot-runbook.md) — Dreamhost DNS-01 (same role as DCs)
- [vault-schema.md](vault-schema.md) — relay secrets
- [production-runbook.md](production-runbook.md) — VM provisioning via `scripts/vm/vm-create.sh`

## Architecture

| Component | Location |
|---|---|
| Postfix relay (primary) | `mail.home.2123studios.com` — kvm01 (192.168.1.15) |
| Postfix relay (fallback) | `mail2.home.2123studios.com` — kif (192.168.1.16) |
| TLS | Certbot snap on each mail VM (`certbot` inventory group) |
| DNS A | AD DNS on DCs (Ansible `dns_mail_relay.yml`) — `mail` + `mail2` A records |
| DNS MX (legacy) | Manual: `mail` and `pdc` host MX → mail (10) + mail2 (20); zone apex has no MX |
| Member `relayhost` | Ansible `domain_join` role when `mail_relay_client_enabled: true` |
| Member fallback | `smtp_fallback_relay` → `mail2` when primary unreachable |
| Upstream | Fastmail SMTP (`smtp.fastmail.com:587`, STARTTLS) with an app password |

## Sender addresses

The `From` address of an automated message names the host that sent it.
The relay rewrites the envelope sender and the `From` header.

| Sender | Address after the relay |
|---|---|
| `root@kif.home.2123studios.com` | `root-kif@2123studios.com` |
| `root@mail.home.2123studios.com` | `root-mail@2123studios.com` |
| `admin@auth.2123studios.com` | `admin-auth@2123studios.com` |
| `root@home.2123studios.com` | `root-home@2123studios.com` |

`root-home` shows that a member still has an old Postfix configuration.
Run `domain-join.yml --tags domain_mail_relay` on that member.
That playbook does not include the domain controllers. If a domain controller shows `root-home`,
edit its Postfix configuration by hand. Set **both** lines:

```ini
myorigin = $myhostname
mydestination = localhost.$mydomain, localhost
```

If you set only `myorigin`, `root` mail can stay on the domain controller without an error.
Reload Postfix, then send a test message to `root` and make sure that it arrives.

The rewrite needs these settings:

- Members and relays set `myorigin = $myhostname`.
- Members do not list `$myhostname` in `mydestination`. If they do, `root` mail stays on the member.
- The relay sets `local_header_rewrite_clients`, so that it also rewrites the headers of member mail.

The upstream must accept all these addresses. Fastmail accepts them because the account has a
catch-all alias, `*@2123studios.com`. If you remove that alias, the relay cannot send mail.
A reply to one of these addresses arrives in Fastmail.

Root mail delivery is centralized on the relay (`virtual_alias_maps`). Remove per-host
`/root/.forward` files after you verify the aliases. The alias rule matches `root@` at any host
under `home.2123studios.com`, and at the apex domain. A member with an old Postfix configuration
sends the apex form. The relay sends both forms to `vault_mail_default_recipient`.
Without the apex case, the relay sends the mail to the upstream as it is. The mail then bounces,
because `home.2123studios.com` has no public MX record.

## Prerequisites

1. **Audit pdc** before shutdown — copy `/etc/postfix/` and note dependent hosts:

```bash
ssh pdc.home.2123studios.com 'sudo tar czf - /etc/postfix' > pdc-postfix-backup.tgz
```

2. Production vault (`inventories/production/group_vars/all/vault.yml`):

```yaml
vault_mail_relay_upstream_user: you@example.com      # the Fastmail login
vault_mail_relay_upstream_password: "<app-password>"   # SMTP access only
vault_mail_default_recipient: you@gmail.com
vault_dreamhost_api_key: "<dreamhost-api-key>"   # shared with DC certbot
```

3. Copy inventory templates:

```bash
cp inventories/production/group_vars/mail_relay/vars.yml.example \
   inventories/production/group_vars/mail_relay/vars.yml
```

Add the mail relay host to `inventories/production/hosts.yml` (see
[`hosts.yml.example`](../inventories/production/hosts.yml.example)). The host must be
in both **`mail_relay`** and **`linux`** (via `linux.children.mail_relay`) so
`baseline.yml` matches it.

4. DC group vars — point DNS at the mail VM IPs:

```yaml
mail_relay_dns_enabled: true
mail_relay_hostname: mail.home.2123studios.com
mail_relay_target_ip: 192.168.1.15   # mail VM on kvm01
mail_relay_secondary_enabled: true
mail_relay_secondary_hostname: mail2.home.2123studios.com
mail_relay_secondary_target_ip: 192.168.1.16   # mail2 VM on kif
```

Ansible ensures the `mail` / `mail2` **A** records (and optionally zone-apex MX →
primary). Dual MX on **`mail`** and legacy **`pdc`** (priority 10/20) is maintained
manually for clients that still do MX lookup; domain-joined members do **not** use MX.

5. Linux member group vars (when ready to cut over):

```yaml
mail_relay_client_enabled: true
mail_relay_hostname: mail.home.2123studios.com
mail_relay_fallback_hostname: mail2.home.2123studios.com
mail_relay_manage_root_forward: true   # optional: remove /root/.forward
```

The mail VM uses `mail_relay_client_enabled: false` in `group_vars/mail_relay/` so
`domain-join.yml` joins AD without configuring relay-client Postfix (server role handles
that via `mail-relay.yml`).

## Step 1 — Provision the mail relay VMs

From the control node (kvm01 or kif):

**Primary (kvm01):**

```bash
./scripts/vm/vm-create.sh -i production mail.home.2123studios.com
./scripts/vm/wait-ssh.sh -i production mail.home.2123studios.com
```

**Fallback (kif):**

```bash
./scripts/vm/vm-create.sh -i production mail2.home.2123studios.com
./scripts/vm/wait-ssh.sh -i production mail2.home.2123studios.com
```

Copy `host_vars/mail2.home.2123studios.com/vars.yml.example` → `vars.yml` for per-host
certbot domain before converging mail2.

Suggested sizing: 512MB–1GB RAM, 8–12GB disk (see `hosts.yml.example`).

## Step 2 — Converge baseline, domain join, certbot, and Postfix

Run for **each** mail VM (or `--limit` both):

```bash
PROD='./scripts/prod-run.sh --confirm-production --'

${PROD} playbooks/baseline.yml --limit 'mail.home.2123studios.com,mail2.home.2123studios.com'
${PROD} playbooks/domain-join.yml --limit 'mail.home.2123studios.com,mail2.home.2123studios.com'
${PROD} playbooks/certbot.yml -e allow_production=true \
  --limit 'mail.home.2123studios.com,mail2.home.2123studios.com'
${PROD} playbooks/mail-relay.yml -e allow_production=true \
  --limit 'mail.home.2123studios.com,mail2.home.2123studios.com'
```

Run `domain-join.yml` before certbot so the mail VM is domain-joined and uses AD DNS.
With `mail_relay_client_enabled: false` in mail relay group vars, domain join does **not**
install relay-client Postfix — `mail-relay.yml` owns server config.

Certbot uses the same Dreamhost DNS-01 hooks as dc1. Renewal reloads Postfix via
`certbot_deploy_hook_reload_postfix: true` in mail relay group vars.

Verify TLS:

```bash
openssl s_client -connect mail.home.2123studios.com:587 -starttls smtp </dev/null
```

## Step 3 — AD DNS records

```bash
${PROD} playbooks/dc-converge.yml --limit dc1.home.2123studios.com
```

Verify:

```bash
dig +short @192.168.1.10 mail.home.2123studios.com A
dig +short @192.168.1.10 mail2.home.2123studios.com A
dig +short @192.168.1.10 home.2123studios.com MX
```

## Step 4 — Smoke tests

On the mail relay VM:

```bash
echo "relay smoke test $(date)" | mail -s "mail-relay smoke test" root
```

From a domain-joined member (after relayhost configured):

```bash
echo "member smoke test $(date)" | mail -s "mail-relay member test" root
```

Verify in Gmail:

- Mail arrives at `vault_mail_default_recipient`
- `From` and `Return-Path` name the sending host, such as `root-kif@2123studios.com`
- `Authentication-Results` shows `dkim=pass` for `2123studios.com`

**Failover smoke test** — stop Postfix on primary, then from a member:

```bash
# on mail.home (or block kvm01 host)
sudo systemctl stop postfix

# on a domain-joined member
echo "fallback smoke $(date)" | mail -s "mail2 fallback test" root
sudo postqueue -p   # should show mail2 as active relay after primary fails
```

Restore primary when done: `sudo systemctl start postfix` on mail.home.

## Step 5 — Cut over members

Before you converge a member, run `hostname -f` on it. The result must end in
`.home.2123studios.com`. If it does not, `root` mail does not reach you. Correct the host name first.
After the converge, `postconf -h myhostname` must show the same name.

After the cutover, update any Gmail filter that matches your own address as the sender.
Make sure that the new messages do not go to spam.

**Ansible-managed Ubuntu members** (with `mail_relay_client_enabled: true` in
`group_vars/linux/`):

```bash
${PROD} playbooks/baseline.yml --limit shell-clt01.home.2123studios.com
${PROD} playbooks/domain-join.yml --limit shell-clt01.home.2123studios.com
${PROD} playbooks/bastion.yml --limit shell-clt01.home.2123studios.com
```

**kif (winbind)** — mail relay client via tagged domain-join:

```bash
${PROD} playbooks/domain-join.yml --limit kif.home.2123studios.com --tags domain_mail_relay
```

## Step 6 — Legacy pdc (retired)

Internal mail relay runs on **mail.home.2123studios.com**. Legacy **pdc** is decommissioned.

## Change the upstream

1. Make sure that the new service accepts any address in `2123studios.com`.
2. Set `mail_relay_upstream_host` and `mail_relay_upstream_port` in `group_vars/mail_relay/`.
   Use a STARTTLS port, such as 587. Port 465 does not work with this configuration.
3. Set the two `vault_mail_relay_upstream_*` secrets.
4. Converge `mail2`, send a test message through it, then converge `mail`.

To go back to Gmail, revert the change that added Fastmail, then converge both relays.
Keep the old Gmail secrets in the vault until you no longer need this.

## Apply order summary

```text
vm-create mail.home.2123studios.com          (kvm01)
vm-create mail2.home.2123studios.com         (kif)
baseline.yml → domain-join.yml → certbot.yml → mail-relay.yml   (both mail VMs)
dc-converge.yml                                                 (dc1 — DNS A + MX)
baseline.yml → domain-join.yml                                  (members — relayhost + fallback)
```

Members use bracketed `relayhost` / `smtp_fallback_relay` hostnames — **not MX lookup**.
Dual MX on `mail` / `pdc` is for legacy submitters; Postfix `smtp_fallback_relay` is the
mechanism for Ansible-managed members.

## Troubleshooting

| Symptom | Check |
|---|---|
| Fastmail rejects mail | Read `/var/log/mail.log`. The sender must be in `2123studios.com`, and the catch-all alias must exist |
| No `root` mail from one member | `postconf -h myhostname` must end in `.home.2123studios.com` |
| `From` shows `root-home` | Converge the member with `--tags domain_mail_relay`. For a domain controller, see [Sender addresses](#sender-addresses) |
| Connection refused on :587 | `systemctl status postfix`; UFW if enabled |
| TLS errors | Run `certbot.yml` first; check `/etc/letsencrypt/live/` |
| `mail-relay.yml` fails on cert | certbot must complete before Postfix converge |
| Members can't relay | `mail_relay_mynetworks` includes member subnet |
| Fallback not used | Confirm `mail_relay_fallback_hostname` in group_vars/linux; check `postconf relayhost smtp_fallback_relay` |
| Playbook skipped on DC certbot | DC hosts still require `samba_dc_tls_enabled` |
