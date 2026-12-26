# Compose hardening runbook

The **Hardening check** reports every hardening rule that a host breaks.
It covers every compose stack on the host. It changes nothing on the host.

One file states the stacks, their limits and their exceptions: [compose_hardening.yml](../tests/integration/vars/compose_hardening.yml).
[Issue #76](https://github.com/misnow1/home-network-v3/issues/76) gives the reasons for them.

## Run the check on kif

```bash
./scripts/prod-run.sh --confirm-production -- tests/integration/test_compose_hardening.yml --limit kif.home.2123studios.com
```

The check does not need the break-glass override. The command writes the report to a file in `logs/`.
The report names host paths. Read it before you post it in a public place.

The command fails if there is a violation. `kif` fails until the tickets under #76 are complete.

## Run the check in the lab

Run it against a lab hypervisor that has Docker:

```bash
ansible-playbook -i inventories/lab tests/integration/test_compose_hardening.yml --limit hv01.lab.test
```

The `hypervisor` integration slice runs the check two times. First, the check passes on a host without stacks.
Then the slice starts a bad probe stack, and the check must report every rule.

The `paperless` integration slice runs the check against the Paperless stack.
It lists the violations that other issues still have to fix, in
[compose_hardening_paperless_lab.yml](../tests/integration/vars/compose_hardening_paperless_lab.yml).
The check fails for any other violation. It also fails when a listed violation is gone, so remove it then.

## Read the report

| Line | Meaning |
|---|---|
| `FAIL <rule> <stack>: …` | The host breaks a rule. |
| `WARN <stack>: …` | The check did not inspect something. A warning does not make the check fail. |
| `ROOT <stack>: …` | A permitted root process is running. |

The check cannot inspect the processes of a stopped stack, so it gives a warning.
It still checks the files of that stack, and the settings of containers that exist.
Those rules can fail. Start the stack and run the check again before you record it as clean.

A healthcheck, a `docker exec` command or a cron job can run as root for a moment.
If a `root-process` line does not return in a second run, such a command probably caused it.

## The rules

| Rule | The check fails when | Usual fix |
|---|---|---|
| `process-id` | A process does not run as the stack account, or it has an extra group. | Set the user of the container, then re-own its data. |
| `root-process` | A root process is not a permitted supervisor. | Start the container as the stack account. |
| `account` | The stack account does not resolve on the host, or has another id. | Correct the account in Active Directory. |
| `capabilities` | A container has `privileged` or adds a capability. | Remove `privileged` and `cap_add`. |
| `cache-healthcheck` | A cache has no healthcheck that runs `valkey-cli ping`. | Add that healthcheck. |
| `image-pin` | An image has no digest and no `x.y.z` version. | Pin the image. |
| `shared-image` | A cache or database uses the wrong image, or stacks use different images. | Use the image that the rules file names. |
| `file-mode` | A private path is too open or has the wrong owner, or a `.env` file is not private. | Set the mode or owner that the report gives. |
| `broad-mount` | A container mounts a path outside its stack directory that the rules do not list. | Mount only the folders that the service uses. |
| `public-port` | A container publishes a port on all interfaces, or uses host networking without permission. | Publish on one address, as [ADR 002](adr/002-docker-edge-vlan.md) describes. |
| `unknown-stack` | The host has a project, network, directory or container that the rules do not name. | Remove it, or add the stack to the rules file. |

The check reads the mode bits of each path. It does not read POSIX ACL entries.
It finds world-writable files only below the private directories.
It does not read the crontabs of a permitted cron service.

## Add a stack or an exception

1. Add the stack to [compose_hardening.yml](../tests/integration/vars/compose_hardening.yml).
   Give its account, its mounts and its private paths.
2. Permit a root process only if the image cannot start without it. Write the reason in a comment.
3. Run `./scripts/test-compose-hardening.sh` and `./scripts/test-quick.sh`.

Plex is the only stack that can use host networking. This is an exception to
[ADR 002](adr/002-docker-edge-vlan.md). UFW limits who can reach Plex.

## Change the check

The [collector](../tests/integration/files/compose_hardening_collect.py) reads the host. It must never send free text from a container, because `prod-run.sh` logs the output.
The [checker](../tests/integration/files/compose_hardening_check.py) judges the facts.
Add a fixture in `tests/fixtures/compose-hardening/` for each new way that a rule can fail.
