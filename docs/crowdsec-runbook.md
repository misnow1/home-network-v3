# CrowdSec runbook

WAF and automatic banning on **proxy01**, in front of every HTTPS vhost. Design:
[adr/004-edge-waf.md](adr/004-edge-waf.md).

**Playbook:** [`playbooks/crowdsec.yml`](../playbooks/crowdsec.yml)  
**Role:** [`roles/crowdsec`](../roles/crowdsec/)

## How it fits

```
client ─> nginx ─> CrowdSec bouncer ─> Authelia (if protected) ─> backend
                     │  banned IP?  (local decision list)
                     └─ AppSec on 127.0.0.1:7422 (inspects the request)
```

The engine also reads `/var/log/nginx/*.log` for scanning and abuse patterns.

## Settings

Add to `inventories/production/group_vars/reverse_proxy/vars.yml` (see the
[example](../inventories/production/group_vars/reverse_proxy/vars.yml.example)).

| Variable | Default | Purpose |
|---|---|---|
| `crowdsec_enabled` | `false` | `false` removes the bouncer and stops the engine |
| `crowdsec_enforce` | `false` | `false` only logs AppSec and scenario detections |
| `crowdsec_share_signals` | `true` | `false` disconnects the Central API, community blocklist included |
| `crowdsec_allowlist_cidrs` | LAN + SD-WAN | Never banned |
| `crowdsec_appsec_large_body_paths` | `[]` | Paths where bodies over 10 MB are accepted uninspected |

## Deploy

Needs 1 GB free on `/` for the first install.

```bash
PROD='./scripts/prod-run.sh --confirm-production --'
PROXY=proxy01.home.2123studios.com

${PROD} playbooks/crowdsec.yml --limit "${PROXY}" -e allow_production=true
```

## Observe, then enforce

1. Converge with `crowdsec_enforce: false`.
2. For about a week, review what would have been blocked: `sudo cscli alerts list`.
3. Exercise the apps: iOS Paperless login and a large upload, remote Plex playback, Authelia
   login from cellular.
4. Set `crowdsec_enforce: true` and converge again.

Upgrading packages is manual (`apt-get install --only-upgrade crowdsec crowdsec-nginx-bouncer`).
Hub rules are refreshed by the package's `crowdsec-hubupdate.timer`.

## Checking on it

```bash
sudo cscli metrics                 # log lines parsed, AppSec requests processed and blocked
sudo cscli alerts list             # what was detected
sudo cscli decisions list          # current bans
sudo cscli bouncers list           # the nginx bouncer should have a recent API pull
```

Alerts and bans should show public client addresses. If they show the gateway or a LAN
address, fix the real-IP chain before enforcing.

## Unban or allow an address

```bash
sudo cscli decisions delete --ip 203.0.113.10     # lifts a ban within ~10 s
```

For a permanent exception, add the range to `crowdsec_allowlist_cidrs` and converge. Entries
added by hand to the `home-networks` allowlist are removed on the next run.

## A legitimate request is blocked

Find the rule with `sudo cscli alerts list`, then `sudo cscli alerts inspect <id>`. Set
`crowdsec_enforce: false` and converge while you work out an exception. For an upload over
10 MB, add the host and path to `crowdsec_appsec_large_body_paths`.

## Rollback

Set `crowdsec_enabled: false` and converge. The bouncer is purged, nginx restarts without it,
and the engine is stopped and disabled. The engine's database and packages remain.

## Lab integration

```bash
INTEGRATION_SLICE=crowdsec LAB_HOST=member01.lab.test ./scripts/test-integration.sh
```
