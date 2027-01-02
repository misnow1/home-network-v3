# Vault schema

This document lists every Ansible Vault variable, its purpose, and how to recreate the
lab vault if the password is lost.

## Files

| File | Encrypted | Used by |
|---|---|---|
| `inventories/lab/group_vars/all/vault.yml` | Yes (committed) | Lab integration tests and development |
| `inventories/production/group_vars/all/vault.yml` | Yes (gitignored) | Production runs via `scripts/prod-run.sh` |

Non-secret production variables use committed `*.example` templates under
`inventories/production/group_vars/` — copy to `vars.yml` locally (see
`docs/production-runbook.md`).

## Password files (never commit)

| File | Purpose |
|---|---|
| `.vault_pass_lab` | Local lab vault password |
| `.vault_pass` | Local production vault password |

GitHub secrets (same value as `.vault_pass_lab`):

| Secret name | Scope | Why |
|---|---|---|
| `VAULT_PASS_LAB` | Actions | Push / normal PR workflows |
| `VAULT_PASS_LAB` | Dependabot | Dependabot PRs cannot read Actions secrets; without a Dependabot secret, `test-quick` writes an empty `.vault_pass_lab` and syntax-check fails |

Default lab development password (change after clone): `change-me-lab-vault`

## ansible.cfg and vault passwords

`ansible.cfg` intentionally does **not** set `vault_password_file`. Lab and production
use different password files (`.vault_pass_lab` vs `.vault_pass`); a global default breaks
`ansible-vault create` / `edit` for the other environment.

Always pass `--vault-password-file` explicitly:

| Task | Password file |
|---|---|
| Lab playbooks / `./scripts/test-quick.sh` | `.vault_pass_lab` (via `scripts/lib/ansible.sh`) |
| Production playbooks | `.vault_pass` (via `scripts/prod-run.sh`) |
| `ansible-vault` CLI (lab) | `--vault-password-file .vault_pass_lab` |
| `ansible-vault` CLI (production) | `--vault-password-file .vault_pass` |

## Lab vault variables

Variables below are added as slices land. Placeholder exists for Slice 0.

| Variable | Slice | Purpose | Example placeholder |
|---|---|---|---|
| `vault_lab_placeholder` | 0 | Proves vault decrypt works in CI | `configured` |
| `vault_ad_join_user` | 3 | Domain join service account | `svc-ansible-join` |
| `vault_ad_join_password` | 3 | Domain join password | `change-me-join` |
| `vault_samba_admin_password` | 2 | Samba DC administrator password | `change-me-dc-admin` |
| `vault_test_user_password` | 3 | Lab AD user for integration tests | `change-me-test-user` |
| `vault_dnsupdater_password` | 6 | DnsAdmins service account for GSS-TSIG nsupdate | `change-me-dnsupdater` |
| `vault_ddns_shared_secret` | 9 | Bearer token for DDNS API (dhcp-script → DC) | `change-me-ddns-api` |
| `vault_backup_repository_key` | 7 | Backup target encryption key | `change-me-backup-key` |
| `vault_dreamhost_api_key` | 10 | Dreamhost API key (`dns-*`) for Certbot DNS-01 | production only |
| `vault_paperless_secret_key` | 19+ | `PAPERLESS_SECRET_KEY` (copy the current value from `docker-compose.env`; changing it logs everyone out) | production kif |
| `vault_paperless_db_password` | 19+ | MariaDB password of the `paperless` database user (required, no default) | production kif |
| `vault_paperless_db_root_password` | 19+ | MariaDB `root` password (required; must differ from the above) | production kif |
| `vault_paperless_openai_api_key` | 19+ | OpenAI key for paperless-gpt (rotate when migrating) | production kif |
| `vault_paperless_gpt_api_token` | 19+ | Paperless API token for the user paperless-gpt authenticates as (rotate when migrating) | production kif |
| `vault_paperless_admin_token` | 19+ | Paperless admin API token Ansible uses to ensure users and owner workflows | production kif |
| `vault_svc_webdav_ldap_password` | 19+ | Password of AD account `svc-webdav-ldap` (read-only LDAP lookups for Paperless WebDAV); created by `samba_dc_ldap_readers` | production dc + kif |
| `vault_paperless_initial_passwords` | 19+ | Map `{username: password}` used only when a Paperless user must be created | production kif |
| `vault_paperless_pdf_passwords` | 19+ | List of passwords for encrypted PDFs, such as utility bills. The pre-consume script tries each one. Quote each value, as in `["00000"]` | production kif |
| `vault_mail_relay_upstream_user` | 16 | Fastmail login for the mail relay smarthost | production only |
| `vault_mail_relay_upstream_password` | 16 | Fastmail app password with SMTP access only | production only |
| `vault_mail_default_recipient` | 16 | Delivery target for root@*.home.2123studios.com | production only |
| `vault_nut_ups_local_mon_password` | 21 | NUT upsmon master password (local shutdown) | production only |
| `vault_nut_ups_remote_mon_password` | 21 | NUT upsmon slave password (remote netclient) | production only |
| `vault_nut_snmp_community_livingroom` | 21 | SNMP community for livingroomups (optional) | production only |
| `vault_pushover_user_key` | 21 | Pushover user key for UPS notifications | production only |
| `vault_pushover_api_token` | 21 | Pushover application API token | production only |
| `vault_pihole_web_password` | 10+ | Pi-hole web UI / API password (both hosts) | production only |
| `vault_root_password` | — | Root password for opt-in console break-glass (`linux_baseline_root_console_enabled`) | `LabRootBreak1!glass` / production secret |

## Recreate the lab vault

```bash
printf '%s' 'your-new-password' > .vault_pass_lab
chmod 600 .vault_pass_lab

ansible-vault create inventories/lab/group_vars/all/vault.yml --vault-password-file .vault_pass_lab
```

Or encrypt individual strings:

```bash
ansible-vault encrypt_string --vault-password-file .vault_pass_lab \
  'change-me-join' --name vault_ad_join_password
```

After recreating, update `VAULT_PASS_LAB` for both Actions and Dependabot, then re-run
`./scripts/test-quick.sh`.

## Production vault

Production secrets are never committed. Copy structure from the lab vault variable table
and populate real values locally. Use the **production** password file, not the lab default:

```bash
printf '%s' 'your-production-vault-password' > .vault_pass
chmod 600 .vault_pass

ansible-vault create inventories/production/group_vars/all/vault.yml \
  --vault-password-file .vault_pass
```

**Important:** The file must live under `group_vars/all/`. A vault file at
`group_vars/vault.yml` is **not** loaded for hosts (Ansible treats that as a group
named `vault`). If you have an older `group_vars/vault.yml`, move it:

```bash
mv inventories/production/group_vars/vault.yml \
   inventories/production/group_vars/all/vault.yml
```

Edit or view later with the same `--vault-password-file .vault_pass` flag.
