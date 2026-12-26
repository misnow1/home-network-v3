#!/usr/bin/env python3
"""Report every hardening rule that the collected facts break.

Reads facts from standard input (see compose_hardening_collect.py).
Exit status: 0 if the broken rules are the expected ones (by default, none),
1 if they are not, and 2 if the input cannot be judged.
With --expect-violations, the violations themselves must be the expected ones.
"""

import argparse
import json
import re
import sys

import yaml

RULES = (
    "process-id",
    "root-process",
    "account",
    "capabilities",
    "cache-healthcheck",
    "image-pin",
    "shared-image",
    "file-mode",
    "broad-mount",
    "public-port",
    "unknown-stack",
)
PINNED_TAG = re.compile(r"^v?\d+\.\d+\.\d+([.+_-].*)?$")
ALL_INTERFACES = ("", "0.0.0.0", "::")


class Report:
    def __init__(self):
        # Dictionaries keep the first-seen order and drop repeats.
        self.violations = {}
        self.warnings = {}
        self.permitted = {}

    def fail(self, rule, subject, message):
        self.violations[(rule, f"FAIL {rule} {subject}: {message}")] = None

    def permit(self, subject, command):
        self.permitted[f"ROOT {subject}: '{command}' is a permitted root process"] = None

    def warn(self, subject, message):
        self.warnings[f"WARN {subject}: {message}"] = None


def short_image(image):
    return re.sub(r"^(docker\.io/)?(library/)?", "", image)


def is_pinned(image):
    if "@sha256:" in image:
        return True
    _, separator, tag = image.rsplit("/", 1)[-1].partition(":")
    return bool(separator and PINNED_TAG.match(tag))


def is_local(image, local_images):
    return image.removesuffix(":latest") in {name.removesuffix(":latest") for name in local_images}


def is_below(path, parent):
    return path == parent or path.startswith(parent.rstrip("/") + "/")


def job_of(container, jobs):
    names = {process["name"] for process in container["processes"]}
    for job, settings in jobs.items():
        if names & set(settings["processes"]):
            return job
    return None


def is_permitted_root(process, container, entries):
    parents = {other["pid"]: other for other in container["processes"]}
    parent = parents.get(process["ppid"], {})
    for entry in entries:
        if "name" in entry and entry["name"] != process["name"]:
            continue
        if "args" in entry and entry["args"] != process.get("args"):
            continue
        if "parent_args" in entry and entry["parent_args"] != parent.get("args"):
            continue
        if entry.get("main") and process["pid"] != container["main_pid"]:
            continue
        return True
    return False


def check_processes(report, name, stack, container):
    account = stack["account"]
    service = container["service"]
    entries = stack.get("services", {}).get(service, {}).get("root_processes", [])
    allowed_groups = {account["gid"], *stack.get("extra_groups", [])}
    for process in container["processes"]:
        subject = f"{name}/{service}"
        if 0 in process["uid"]:
            command = process.get("args") or process["name"]
            if is_permitted_root(process, container, entries):
                report.permit(subject, command)
            else:
                report.fail("root-process", subject, f"'{command}' runs as root")
            continue
        uids = set(process["uid"])
        gids = set(process["gid"])
        extra = sorted(set(process["groups"]) - allowed_groups)
        if uids != {account["uid"]} or gids != {account["gid"]}:
            report.fail(
                "process-id",
                subject,
                f"{process['name']} runs as {process['uid'][1]}:{process['gid'][1]}, "
                f"not {account['uid']}:{account['gid']}",
            )
        if extra:
            groups = ", ".join(map(str, extra))
            report.fail("process-id", subject, f"{process['name']} has the extra groups {groups}")


def check_container(report, name, stack, container, policy):
    subject = f"{name}/{container['service']}"
    check_processes(report, name, stack, container)

    if container["privileged"]:
        report.fail("capabilities", subject, "the container is privileged")
    if container["cap_add"]:
        report.fail("capabilities", subject, f"adds {', '.join(sorted(container['cap_add']))}")

    image = container["image"]
    if not is_local(image, policy.get("local_images", [])) and not is_pinned(image):
        report.fail("image-pin", subject, f"{image} has no digest and no full version")

    directory = f"{policy['stack_root']}/{name}"
    allowed = [directory, *stack.get("mounts", [])]
    for mount in container["mounts"]:
        source = mount["real_source"]
        if mount["type"] == "bind" and not any(is_below(source, parent) for parent in allowed):
            report.fail("broad-mount", subject, f"mounts {source}")

    if container["publish_all"]:
        report.fail("public-port", subject, "publishes all ports")
    for port in container["ports"]:
        if port["host_ip"] in ALL_INTERFACES:
            message = f"port {port['container_port']} is published on all interfaces"
            report.fail("public-port", subject, message)
    if container["network_mode"] == "host" and not stack.get("host_network"):
        report.fail("public-port", subject, "uses host networking")


def check_jobs(report, containers, jobs):
    """containers is a list of (subject, container) pairs."""
    images = {}
    for subject, container in containers:
        job = job_of(container, jobs)
        if not job:
            continue
        settings = jobs[job]
        image = short_image(container["image"])
        images.setdefault(job, {})[image] = None
        if not re.match(settings["image"], image):
            report.fail("shared-image", subject, f"the {job} is {image}, not {settings['image_name']}")
        if "healthcheck" in settings:
            if not container["healthcheck"]["present"]:
                report.fail("cache-healthcheck", subject, "has no healthcheck")
            elif job not in container["healthcheck"]["jobs"]:
                report.fail("cache-healthcheck", subject, "the healthcheck does not ping the server")
    for job, found in images.items():
        if len(found) > 1:
            report.fail("shared-image", job, f"stacks use different images: {', '.join(found)}")


def check_account(report, name, stack, facts):
    account = stack["account"]
    found = facts["accounts"][account["name"]]
    if found["uid"] is None:
        report.fail("account", name, f"{account['name']} does not resolve on the host")
    elif found["uid"] != account["uid"]:
        report.fail("account", name, f"{account['name']} is uid {found['uid']}, not {account['uid']}")
    elif found["name_of_uid"] != account["name"]:
        report.fail("account", name, f"uid {account['uid']} is {found['name_of_uid']}")


def check_files(report, name, stack, facts):
    for item in stack.get("private_paths", []):
        found = facts["paths"][item["path"]]
        if found is None:
            report.warn(name, f"{item['path']} does not exist, so its mode was not checked")
            continue
        if found["mode"] & 0o777 & ~int(item["max_mode"], 8):
            mode = f"{found['mode']:04o}"
            report.fail("file-mode", name, f"{item['path']} is {mode}, limit {item['max_mode']}")
        owner = item.get("owner", stack["account"]["uid"])
        if found["uid"] != owner:
            message = f"{item['path']} belongs to uid {found['uid']}, not {owner}"
            report.fail("file-mode", name, message)
        if found["world_writable"]:
            count = found["world_writable"]
            report.fail("file-mode", name, f"{item['path']} has {count} world-writable entries")
    for secret in facts["environment_files"].get(name, []):
        if secret["mode"] & 0o077:
            mode = f"{secret['mode']:04o}"
            report.fail("file-mode", name, f"{secret['path']} is {mode}, limit 0600")


def check(facts, policy):
    report = Report()
    stacks = policy["stacks"]
    by_project = {}
    for container in facts["containers"]:
        project = container["project"]
        if project is None:
            report.fail("unknown-stack", container["name"], "a container outside all stacks")
        elif project not in stacks:
            report.fail("unknown-stack", project, "the policy does not name this compose project")
        else:
            by_project.setdefault(project, []).append(container)

    for network in facts["networks"]:
        if network["project"] is not None and network["project"] not in stacks:
            message = f"network {network['name']} belongs to an unknown project"
            report.fail("unknown-stack", network["project"], message)
    for directory in facts["directories"]:
        if directory not in stacks:
            message = f"{policy['stack_root']}/{directory} is not a known stack"
            report.fail("unknown-stack", directory, message)

    inspected = []
    for name, stack in stacks.items():
        containers = by_project.get(name, [])
        if not containers and name not in facts["directories"]:
            report.warn(name, "not found on this host, so none of its rules were checked")
            continue
        if not containers:
            report.warn(
                name,
                "not running: its processes, images, capabilities, mounts and ports "
                "were not inspected",
            )
        for container in containers:
            if not container["running"] or not container["processes"]:
                report.warn(
                    f"{name}/{container['service']}",
                    "no running process: its processes and its job were not inspected",
                )
            check_container(report, name, stack, container, policy)
            inspected.append((f"{name}/{container['service']}", container))
        check_account(report, name, stack, facts)
        check_files(report, name, stack, facts)
    check_jobs(report, inspected, policy.get("jobs", {}))
    return report


def parse_rules(text):
    rules = {rule for rule in text.split(",") if rule}
    unknown = rules - set(RULES)
    if unknown:
        raise ValueError(f"unknown rule: {', '.join(sorted(unknown))}")
    return rules


def parse_violations(text):
    violations = json.loads(text)
    if not isinstance(violations, list) or not all(isinstance(item, str) for item in violations):
        raise ValueError("expected violations must be a JSON list of strings")
    return {f"FAIL {item}" for item in violations}


def main():
    parser = argparse.ArgumentParser(description=__doc__.splitlines()[0])
    parser.add_argument("--policy", required=True, help="YAML file that states the rules")
    parser.add_argument("--expect-rules", default="", help="comma-separated rules that must fail")
    parser.add_argument(
        "--expect-violations",
        default="[]",
        help="JSON list of the violations that must be reported, without the word FAIL",
    )
    options = parser.parse_args()
    try:
        expected = parse_rules(options.expect_rules)
        expected_lines = parse_violations(options.expect_violations)
        with open(options.policy, encoding="utf-8") as handle:
            policy = yaml.safe_load(handle)["compose_hardening_policy"]
        report = check(json.load(sys.stdin), policy)
    except (OSError, KeyError, TypeError, ValueError, yaml.YAMLError) as error:
        print(f"ERROR cannot judge the input: {type(error).__name__}: {error}")
        return 2

    ordered = sorted(report.violations, key=lambda item: RULES.index(item[0]))
    for line in [*report.permitted, *report.warnings, *(line for _, line in ordered)]:
        print(line)
    broken = {rule for rule, _ in ordered}
    print(f"Result: {len(ordered)} violations, {len(report.warnings)} warnings.")
    if expected and broken != expected:
        print(f"ERROR expected rules {sorted(expected)}, broken rules {sorted(broken)}")
    if not expected_lines:
        return 0 if broken == expected else 1
    found = {line for _, line in ordered}
    for line in sorted(found - expected_lines):
        print(f"ERROR not expected: {line}")
    for line in sorted(expected_lines - found):
        print(f"ERROR expected but not reported: {line}")
    return 0 if found == expected_lines else 1


if __name__ == "__main__":
    sys.exit(main())
