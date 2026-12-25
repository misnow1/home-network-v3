#!/usr/bin/env python3
"""Find code that is embedded inside other code (see CONTRIBUTING.md).

Without arguments, check the repository and apply .inline-code-exempt.
With file arguments, check only those files and apply no exemptions.
"""

import re
import subprocess
import sys
from pathlib import Path

import yaml

ROOT = Path(__file__).resolve().parent.parent
EXEMPT_FILE = ".inline-code-exempt"
MAX_SHELL_LINES = 5

SHELL_SUFFIXES = (".sh", ".zsh", ".sh.j2", ".sh.tmpl")
YAML_SUFFIXES = (".yml", ".yaml")
SHELL_KEYS = ("shell", "ansible.builtin.shell")

HEREDOC = re.compile(r"(?<!<)<<(?!<)(-?)\s*(['\"]?)\\?([A-Za-z_]\w*)\2")
CAT = re.compile(r"(?:^|[;&|({]|\$\()\s*cat\b")
PIPE_TO_INTERPRETER = re.compile(r"\|\s*(?:sudo\s+)?(?:bash|sh|zsh|python[\d.]*|perl|ruby|node)\b")
INLINE_PROGRAM = re.compile(
    r"\b(?:python[\d.]*(?:\s+-[A-BD-Za-bd-z]+)*\s+-[A-Za-z]*c"
    r"|(?:perl|ruby)(?:\s+-[A-DF-Za-df-z]+)*\s+-[A-Za-z]*[eE]"
    r"|node\s+-[ep])(?![\w-])"
)


def is_comment(line):
    return line.lstrip().startswith("#")


def check_inline_programs(lines):
    for number, line in enumerate(lines, 1):
        if not is_comment(line) and INLINE_PROGRAM.search(line):
            yield number, "inline program: put it in its own script"


def check_shell(lines):
    terminator = None
    command = ""
    for number, line in enumerate(lines, 1):
        if terminator:
            if line.strip() == terminator:
                terminator = None
            continue
        if is_comment(line):
            continue
        command += line.rstrip()
        if command.endswith("\\"):
            command = command[:-1] + " "
            continue
        match = HEREDOC.search(command)
        if match:
            terminator = match.group(3)
            if not CAT.search(command[: match.start()]) or PIPE_TO_INTERPRETER.search(command):
                yield number, "heredoc feeds a command other than cat"
        if not is_comment(line) and INLINE_PROGRAM.search(command):
            yield number, "inline program: put it in its own script"
        command = ""


def mappings(node, seen):
    if id(node) in seen:
        return
    seen.add(id(node))
    if isinstance(node, yaml.MappingNode):
        yield node
        for _, value in node.value:
            yield from mappings(value, seen)
    elif isinstance(node, yaml.SequenceNode):
        for item in node.value:
            yield from mappings(item, seen)


def shell_length(node, lines):
    if node.style not in ("|", ">"):
        return 1
    body = lines[node.start_mark.line + 1 : node.end_mark.line]
    return sum(1 for line in body if line.strip())


def check_yaml(lines):
    for number, line in enumerate(lines, 1):
        if not is_comment(line) and HEREDOC.search(line):
            yield number, "heredoc in YAML: put the code in its own script"
    yield from check_inline_programs(lines)

    text = "\n".join(lines) + "\n"
    seen = set()
    for document in yaml.compose_all(text, Loader=yaml.SafeLoader):
        for mapping in mappings(document, seen):
            for key, value in mapping.value:
                if key.value not in SHELL_KEYS:
                    continue
                if isinstance(value, yaml.MappingNode):
                    value = next((v for k, v in value.value if k.value == "cmd"), None)
                if isinstance(value, yaml.ScalarNode):
                    length = shell_length(value, lines)
                    if length > MAX_SHELL_LINES:
                        yield key.start_mark.line + 1, (
                            f"shell block has {length} lines (limit {MAX_SHELL_LINES})"
                        )


def check_file(path):
    try:
        lines = path.read_text(encoding="utf-8").splitlines()
    except UnicodeDecodeError:
        return []
    name = path.name
    shebang = lines[0] if lines and lines[0].startswith("#!") else ""
    if name.endswith(YAML_SUFFIXES):
        return sorted(check_yaml(lines))
    if name.endswith(SHELL_SUFFIXES) or re.search(r"\b(?:ba|z)?sh\b", shebang):
        return sorted(check_shell(lines))
    return []


def repository_files():
    listing = subprocess.run(
        ["git", "ls-files", "-z", "--cached", "--others", "--exclude-standard"],
        cwd=ROOT,
        check=True,
        capture_output=True,
        text=True,
    ).stdout
    return [
        name
        for name in listing.split("\0")
        if name
        and not name.startswith("tests/fixtures/")
        and (ROOT / name).is_file()
        and not (ROOT / name).is_symlink()
    ]


def read_exemptions():
    lines = (ROOT / EXEMPT_FILE).read_text(encoding="utf-8").splitlines()
    return {entry for line in lines if (entry := line.split("#")[0].strip())}


def main(arguments):
    exempt = set() if arguments else read_exemptions()
    names = arguments or repository_files()
    failures = []
    offenders = set()
    for name in names:
        path = Path(name) if arguments else ROOT / name
        findings = check_file(path)
        if not findings:
            continue
        offenders.add(name)
        if name not in exempt:
            failures += [f"{name}:{number}: {message}" for number, message in findings]
    failures += [
        f"{EXEMPT_FILE}: stale entry, remove it: {name}" for name in sorted(exempt - offenders)
    ]
    for failure in failures:
        print(failure)
    return 1 if failures else 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
