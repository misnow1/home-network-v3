# Contributing

These rules apply to people and agents. Use the terms in [GLOSSARY.md](GLOSSARY.md).

## Set up

1. Run `./scripts/bootstrap-dev.sh`.
2. Create `.vault_pass_lab`. See [README.md](README.md#quick-start).

## Branches and commits

- Branch from `main` with the name `<type>/<short-name>`.
- Use Conventional Commits. When a change has one role or area, use it as the scope, as in `fix(paperless): …`.

## Tests

- Add a structural test in `tests/structural/` for each change in behaviour.
- Run `./scripts/test-quick.sh` before you push.
- If you change the behaviour of a role, run the matching integration slice.
- If you did not run it, say so in the pull request.

## No inline code

Do not embed one language in another. Indentation and quoting break easily.

- In playbooks and tests, use an Ansible module first.
- If no module fits, write a standalone script. Copy it to the host if necessary, then call it.
- Keep a `shell` task to one command or a short pipeline, and never more than five lines.
- In shell scripts, do not add Python as a heredoc or with `python3 -c`. Write a Python script.
- Pass values as arguments or environment variables. Do not template them into code.
- Standalone scripts get linted, and you can test them alone.
- You can use `cat <<EOF` for plain text, such as usage messages.
- You can use short `awk`, `sed` and `jq` filters. Use a template for configuration files.

`scripts/check-inline-code.py` checks this rule. Old files that fail are in `.inline-code-exempt`.
When you fix one, remove its line. Do not add new files to that list.

## Pull requests

- All changes to `main` go through a pull request.
- The `quick` check must pass on an up-to-date branch. No approval is necessary.
- Give the body three parts: Summary, Evidence and Merge Danger.
- State each manual step and each thing that you did not test.

## Production safety

- Run production playbooks only with `./scripts/prod-run.sh --confirm-production --`.
- Guarded playbooks also need the break-glass override, `-e allow_production=true`.
- A destructive playbook needs that guard and a runbook. See [docs/run-order.md](docs/run-order.md).

## Secrets

- Never commit vault passwords, `vault.yml` or the real production inventory.
- When you add a variable, update the `*.example` file.
- When you add a secret, also update [docs/vault-schema.md](docs/vault-schema.md).

## Documents

| Change | Update |
|---|---|
| Behaviour or operation of a role | Its runbook in `docs/` |
| Status of a slice | [docs/ROADMAP.md](docs/ROADMAP.md) |
| A decision that is hard to reverse, surprising, and a real trade-off | A new ADR in `docs/adr/` |
| A new term, or a new meaning for a term | [GLOSSARY.md](GLOSSARY.md) |

## Prose

Write in Simplified Technical English. CI checks Markdown files with rules that follow ideas from ASD-STE100.
It skips `learn/` (personal notes) and `docs/adr/` (history).
These rules do not prove compliance with that standard.

Run `./scripts/lint-prose.sh` to check your files. Old files that fail are in `.prose-lint-exempt`.
When you fix one, remove its line. Do not add new files to that list.

- Put one idea in each sentence.
- Use 25 words at most. Aim for 20 words in procedures.
- Use the active voice.
- Do not use contractions or semicolons.

Use the same style in issues, pull requests and code comments.
Use glossary terms in new names. Change an old name only when you already change that code.

## Local review

Some changes need a [plan review](docs/agents/code-review.md#plan-review) before you write code.
Before you mark a pull request ready, follow [docs/agents/code-review.md](docs/agents/code-review.md).
Fix or answer each finding. Record the result under Evidence. Dependabot pull requests do not need this review.
