# Local code review

Review each change before you mark its pull request ready. Dependabot pull requests are the exception.
The review has three parts. Run them in parallel, each in a new context, against `main`.

## Model

Run each reviewer on an Opus-class model or a better one.
The `code-review` skill starts reviewers on the model of your session, so set the model to `opus`.
The correctness reviewer already sets `opus`. If your session runs a better model, use it for all three.

## Plan review

Some changes need a review of the plan before you write code:

- a new or changed destructive playbook
- a data migration
- a decision that needs an ADR

Give the plan and the related paths to one reviewer in a new context.
The reviewer looks for wrong assumptions, missing decisions, unsafe operations and simpler approaches.
Fix or answer each finding.

## The reviewers

| Review | Question | Source of the instructions |
|---|---|---|
| Standards | Does the change follow the written rules of this repository? | `code-review` skill |
| Spec | Does the change do what its issue or spec asks? | `code-review` skill |
| Correctness | Does the change work, and what can it break? | `.claude/agents/correctness-reviewer.md` |

The `code-review` skill comes from [Matt Pocock's skills](https://github.com/mattpocock/skills).

If that skill is not installed, give each of its two reviewers this brief:

- **Standards**: read `CONTRIBUTING.md`, `GLOSSARY.md`, the ADRs, the diff and the untracked files. Report each broken rule with its file and line. Also report code smells, and mark them as judgement calls.
- **Spec**: read the issue or spec, the diff and the untracked files. Report missing requirements, work that nobody asked for, and wrong implementations. Quote the spec line for each.

## Fixed point

Compare with `main`:

```bash
git diff --merge-base main
git ls-files --others --exclude-standard
git log main..HEAD --oneline
```

The diff does not show untracked files, so each reviewer must also read them.

## Results

- Keep the three reports separate. Do not merge or rank findings across them.
- If there is no issue or spec, skip the Spec review and say so.
- Fix or answer each finding.
- If you fix code, commit the fixes. Then run the Correctness review again and give it only the commit range of the fixes.
- Run that second review one time only. If you change code after it, say under Evidence that nobody reviewed the last change.
- Under Evidence in the pull request, record what each review found, including the plan review.
- Also record the reason for each finding that you did not fix.
