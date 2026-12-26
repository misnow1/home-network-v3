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
SHELL_KEYS = tuple(
    prefix + name
    for prefix in ("", "ansible.builtin.", "ansible.legacy.")
    for name in ("shell", "raw")
)

HEREDOC = re.compile(r"(?<!<)<<(?!<)(-?)\s*(['\"]?)\\?([A-Za-z_]\w*)\2")
ARITHMETIC = re.compile(r"\(\(.*?\)\)")
COMMAND_BOUNDARY = re.compile(r";|&&|\|\|?|\$\(|\(|\{\s|\b(?:then|do|else)\s")
PLAIN_CAT = re.compile(r"\s*(?:sudo\s+)?cat\b")
PIPE_TO_INTERPRETER = re.compile(
    r"\|.*?(?<![\w.-])(?:/(?:usr/)?(?:s?bin/))?(?:bash|sh|zsh|python[\d.]*|perl|ruby|node)(?![\w.-])"
)
EVAL = re.compile(r"\beval\b|\b(?:source|bash|sh)\s+<\(")
PYTHON = r"""(?:\bpython[\d.]*|["']?\$\{?PY(?:THON)?\}?["']?)"""
INLINE_PROGRAM = re.compile(
    PYTHON + r"(?:\s+-(?:[WX]\s*[^\s-]\S*|[A-BD-Za-bd-z]+))*\s+-[A-Za-z]*c(?![\w-])"
    r"|\b(?:perl|ruby)(?:\s+-\S+)*?\s+-[A-Za-z0-9]*[eE](?![\w.-])"
    r"|\bnode(?:\s+-\S+)*?\s+(?:-[ep]|--eval|--print)(?![\w-])"
)
INLINE_MESSAGE = "inline program: put it in its own script"


def is_comment(line):
    return line.lstrip().startswith("#")


def in_string(text, position):
    """True if position is inside a quoted string or a trailing comment.

    A $( ) inside double quotes is code again, so this tracks the nesting.
    """
    stack = [""]
    index = 0
    while index < position:
        char = text[index]
        if stack[-1] == "'":
            if char == "'":
                stack.pop()
        elif char == "\\":
            index += 1
        elif text.startswith("$(", index):
            stack.append(")")
            index += 1
        elif char == '"':
            if stack[-1] == '"':
                stack.pop()
            else:
                stack.append('"')
        elif stack[-1] != '"':
            if char == "'":
                stack.append("'")
            elif char == "(":
                stack.append(")")
            elif char == ")" and stack[-1] == ")":
                stack.pop()
            elif char == "#" and (index == 0 or text[index - 1].isspace()):
                return True
        index += 1
    return stack[-1] in ('"', "'")


def has_inline_program(command):
    return any(
        not in_string(command, match.start()) for match in INLINE_PROGRAM.finditer(command)
    )


def heredoc_problem(command, match):
    before = command[: match.start()]
    segment = COMMAND_BOUNDARY.split(before)[-1]
    if not PLAIN_CAT.match(segment):
        return "heredoc feeds a command other than cat"
    if EVAL.search(before) or PIPE_TO_INTERPRETER.search(command) or command.endswith("|"):
        return "heredoc feeds a command other than cat"
    return None


def check_shell(lines):
    terminator = None
    script_check = None
    command = ""
    for number, line in enumerate(lines, 1):
        if terminator:
            if line.strip() == terminator:
                terminator = None
            elif script_check and line.startswith("#!"):
                yield script_check, "heredoc writes a script: keep it in its own file"
            script_check = None
            continue
        if is_comment(line):
            continue
        command += line.rstrip()
        if command.endswith("\\"):
            command = command[:-1] + " "
            continue
        if has_inline_program(command):
            yield number, INLINE_MESSAGE
        searchable = ARITHMETIC.sub("", command)
        match = HEREDOC.search(searchable)
        if match and not in_string(searchable, match.start()):
            terminator = match.group(3)
            problem = heredoc_problem(searchable, match)
            if problem:
                yield number, problem
            else:
                script_check = number
        command = ""


def walk(node, seen):
    if id(node) in seen:
        return
    seen.add(id(node))
    yield node
    if isinstance(node, yaml.MappingNode):
        for _, value in node.value:
            yield from walk(value, seen)
    elif isinstance(node, yaml.SequenceNode):
        for item in node.value:
            yield from walk(item, seen)


def shell_length(node, lines):
    if node.style in ("|", ">"):
        body = lines[node.start_mark.line + 1 : node.end_mark.line]
    else:
        body = lines[node.start_mark.line : node.end_mark.line + 1]
    return sum(1 for line in body if line.strip())


def yaml_findings(node, lines):
    """Findings that need the parsed document: folded scalars, argv and shell length."""
    if isinstance(node, yaml.ScalarNode):
        if any(INLINE_PROGRAM.search(part) for part in node.value.splitlines()):
            yield node.start_mark.line, node.end_mark.line, INLINE_MESSAGE
    if not isinstance(node, yaml.MappingNode):
        return
    for key, value in node.value:
        if key.value == "argv" and isinstance(value, yaml.SequenceNode):
            joined = " ".join(str(item.value).split("\n")[0] for item in value.value)
            if INLINE_PROGRAM.search(joined):
                yield value.start_mark.line, value.end_mark.line, INLINE_MESSAGE
        if key.value not in SHELL_KEYS:
            continue
        if isinstance(value, yaml.MappingNode):
            value = next((v for k, v in value.value if k.value == "cmd"), None)
        if isinstance(value, yaml.ScalarNode):
            length = shell_length(value, lines)
            if length > MAX_SHELL_LINES:
                message = f"shell block has {length} lines (limit {MAX_SHELL_LINES})"
                yield key.start_mark.line, key.start_mark.line, message


def check_yaml(lines):
    inline = set()
    for number, line in enumerate(lines, 1):
        if is_comment(line):
            continue
        if HEREDOC.search(ARITHMETIC.sub("", line)):
            yield number, "heredoc in YAML: put the code in its own script"
        if INLINE_PROGRAM.search(line):
            inline.add(number)
            yield number, INLINE_MESSAGE

    text = "\n".join(lines) + "\n"
    seen = set()
    for document in yaml.compose_all(text, Loader=yaml.SafeLoader):
        for node in walk(document, seen):
            for start, end, message in yaml_findings(node, lines):
                if message == INLINE_MESSAGE:
                    covered = range(start + 1, end + 2)
                    if inline.intersection(covered):
                        continue
                    inline.add(start + 1)
                yield start + 1, message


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
    """Read "path count" lines: the number of findings that each file may keep."""
    lines = (ROOT / EXEMPT_FILE).read_text(encoding="utf-8").splitlines()
    entries = (line.split("#")[0].split() for line in lines)
    return {entry[0]: int(entry[1]) for entry in entries if entry}


def main(arguments):
    exempt = {} if arguments else read_exemptions()
    names = arguments or repository_files()
    failures = []
    counts = {}
    for name in names:
        path = Path(name) if arguments else ROOT / name
        findings = check_file(path)
        counts[name] = len(findings)
        if len(findings) > exempt.get(name, 0):
            failures += [f"{name}:{number}: {message}" for number, message in findings]
    for name, allowed in sorted(exempt.items()):
        found = counts.get(name, 0)
        if found < allowed:
            failures.append(
                f"{EXEMPT_FILE}: {name} now has {found} findings, not {allowed}: "
                "lower the number, or remove the line"
            )
    for failure in failures:
        print(failure)
    return 1 if failures else 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
