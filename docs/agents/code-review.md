# Local code review

Review each change before you mark its pull request ready. Dependabot pull requests are the exception.
The review has three parts. Run them in parallel, each in a new context, against `main`.

## Model

Run each reviewer on an Opus-class model or a better one.
The `code-review` skill starts reviewers on the model of your session, so set the model to `opus`.
The correctness reviewer already sets `opus`. If your session runs a better model, use it for all three.

## The reviewers

| Review | Question | Source of the instructions |
|---|---|---|
| Standards | Does the change follow the written rules of this repository? | `code-review` skill |
| Spec | Does the change do what its issue or spec asks? | `code-review` skill |
| Correctness | Does the change work, and what can it break? | `.claude/agents/correctness-reviewer.md` |

The `code-review` skill comes from [Matt Pocock's skills](https://github.com/mattpocock/skills).

If that skill is not installed, give each of its two reviewers this brief:

- **Standards**: read `CONTRIBUTING.md`, `GLOSSARY.md`, the ADRs and the diff. Report each broken rule with its file and line. Also report code smells, and mark them as judgement calls.
- **Spec**: read the issue or spec and the diff. Report missing requirements, work that nobody asked for, and wrong implementations. Quote the spec line for each.

## Fixed point

Compare with `main`:

```bash
git diff --merge-base main
git log main..HEAD --oneline
```

## Results

- Keep the three reports separate. Do not merge or rank findings across them.
- If there is no issue or spec, skip the Spec review and say so.
- Fix each finding, or answer it with the reason that you did not fix it.
- Record the result under Evidence in the pull request.
