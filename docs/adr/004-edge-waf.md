# ADR 004: Web application firewall on the public edge

## Status

Accepted

## Context

Paperless, Plex and the Authelia portal are reachable from the Internet through nginx on
proxy01. The controls were Authelia (on other apps), nginx rate limits and host firewalls;
there was no WAF, IP reputation or automatic banning for HTTP.

## Decision

Run **CrowdSec** (engine, AppSec WAF and nginx bouncer) on proxy01, managed by
`roles/crowdsec`.

- **Observe first.** `crowdsec_enforce: false` puts log scenarios in simulation and AppSec in
  allow mode. Community blocklist and manual bans are enforced regardless.
- **Fail open.** If AppSec or the engine is down, sites stay up unfiltered.
- **Virtual-patching and generic rules only.** The OWASP Core Rule Set is not run in-band;
  CrowdSec's benchmarks show about 80 ms for a 16 KB POST.
- **Share signals by default** (attacker IP, scenario, timestamp) for the larger community
  blocklist.

## Options considered

| Option | Why not |
|---|---|
| Cloudflare proxied (Free/Pro) | Cloudflare decrypts traffic, including documents and logins; the whole zone must move from Dreamhost; terms restrict serving video, so Plex would stay direct and expose the origin |
| Cloudflare Tunnel | Same decryption and Plex concerns. Still the candidate for browser-based RDP |
| ModSecurity + CRS | Ubuntu 24.04 packages lag upstream security fixes |
| Coraza nginx connector | Labelled experimental |
| BunkerWeb, SafeLine | Another proxy that would replace or duplicate `roles/reverse_proxy` |
| open-appsec | Bundled model recommended for monitoring and testing only |
| Pangolin on a VPS | Another host to run; not a WAF by itself |

Plan limits and product status were checked in December 2026 and will change.

## Consequences

- No protection against a flood that saturates the uplink, and the home IP stays public.
- SSH, the Transmission peer port and stolen credentials are not covered. Use MFA.
- proxy01 depends on the CrowdSec apt repository.
- DNS consolidation on Cloudflare and replacing Guacamole are separate, later decisions.
