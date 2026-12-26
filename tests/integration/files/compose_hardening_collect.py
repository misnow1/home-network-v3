#!/usr/bin/env python3
"""Collect the facts that the hardening check judges. Read-only. Run as root.

Prints one JSON document. It decides nothing: compose_hardening_check.py does that.
prod-run.sh logs the output of a production run. Therefore no free text from a container
leaves the host: no environment variables, healthcheck commands or unexpected arguments.
"""

import argparse
import base64
import json
import os
import pwd
import re
import stat
import subprocess
import sys

def docker(*arguments):
    return subprocess.run(
        ["docker", *arguments], check=True, capture_output=True, text=True
    ).stdout


def inspect(kind, identifiers):
    if not identifiers:
        return []
    return json.loads(docker(kind, "inspect", *identifiers))


def read_process(pid, known_arguments):
    """Read one process, or return None if it has exited."""
    try:
        with open(f"/proc/{pid}/status", encoding="utf-8", errors="replace") as handle:
            fields = dict(line.split(":", 1) for line in handle if ":" in line)
        process = {
            "pid": pid,
            "ppid": int(fields["PPid"]),
            "name": fields["Name"].strip(),
            "uid": [int(value) for value in fields["Uid"].split()],
            "gid": [int(value) for value in fields["Gid"].split()],
            "groups": [int(value) for value in fields["Groups"].split()],
        }
        if 0 in process["uid"]:
            with open(f"/proc/{pid}/cmdline", "rb") as handle:
                words = handle.read().decode("utf-8", "replace").split("\0")
            arguments = " ".join(words).strip()
            if arguments in known_arguments:
                process["args"] = arguments
    except (FileNotFoundError, ProcessLookupError):
        return None
    return process


def processes(identifier, known_arguments):
    try:
        listing = docker("top", identifier, "-eo", "pid")
    except subprocess.CalledProcessError:
        # A container that stopped after the inspection has no processes to read.
        state = inspect("container", [identifier])[0]["State"]
        if state["Running"] and not state["Restarting"]:
            raise
        return []
    pids = [int(line) for line in listing.split()[1:]]
    found = (read_process(pid, known_arguments) for pid in pids)
    return [process for process in found if process]


def ports(data):
    bindings = [data["HostConfig"].get("PortBindings") or {}]
    bindings.append((data.get("NetworkSettings") or {}).get("Ports") or {})
    found = set()
    for binding in bindings:
        for container_port, hosts in binding.items():
            for host in hosts or []:
                found.add((container_port, host.get("HostIp", "")))
    return [{"container_port": port, "host_ip": address} for port, address in sorted(found)]


def mount_facts(mount):
    """A named volume that binds a host directory counts as a bind mount of it."""
    kind, source = mount["Type"], mount.get("Source", "")
    if kind == "volume":
        options = inspect("volume", [mount["Name"]])[0].get("Options") or {}
        if "bind" in options.get("o", "") and options.get("device", "").startswith("/"):
            kind, source = "bind", options["device"]
    return {"type": kind, "real_source": os.path.realpath(source)}


def healthcheck_facts(test, jobs):
    """Say which jobs the healthcheck satisfies. The command itself can hold a password."""
    command = " ".join(test or [])
    present = command not in ("", "NONE")
    return {
        "present": present,
        "jobs": [
            name
            for name, settings in jobs.items()
            if present and "healthcheck" in settings and re.search(settings["healthcheck"], command)
        ],
    }


def known_arguments(policy):
    """The command lines that the policy names for permitted root processes."""
    return {
        entry[key]
        for stack in policy["stacks"].values()
        for service in stack.get("services", {}).values()
        for entry in service.get("root_processes", [])
        for key in ("args", "parent_args")
        if key in entry
    }


def container(data, policy):
    """Reduce an inspection to the fields that the rules need."""
    config = data["Config"]
    host = data["HostConfig"]
    labels = config.get("Labels") or {}
    # A container in its restart delay reports that it runs, but it has no processes.
    running = data["State"]["Running"] and not data["State"]["Restarting"]
    return {
        "name": data["Name"].lstrip("/"),
        "project": labels.get("com.docker.compose.project"),
        "service": labels.get("com.docker.compose.service"),
        "running": running,
        "main_pid": data["State"]["Pid"],
        "image": config["Image"],
        "privileged": host.get("Privileged", False),
        "cap_add": host.get("CapAdd") or [],
        "network_mode": host.get("NetworkMode", ""),
        "publish_all": host.get("PublishAllPorts", False),
        "ports": ports(data),
        "mounts": [mount_facts(mount) for mount in data.get("Mounts") or []],
        "healthcheck": healthcheck_facts(
            (config.get("Healthcheck") or {}).get("Test"), policy.get("jobs", {})
        ),
        "processes": processes(data["Id"], known_arguments(policy)) if running else [],
    }


def raise_unless_vanished(error):
    if not isinstance(error, FileNotFoundError):
        raise error


def count_world_writable(path):
    """Count the files and directories below path that every user can write."""
    device = os.lstat(path).st_dev
    count = 0
    for directory, subdirectories, files in os.walk(path, onerror=raise_unless_vanished):
        for name in subdirectories + files:
            try:
                status = os.lstat(os.path.join(directory, name))
            except FileNotFoundError:
                continue
            is_file_or_directory = stat.S_ISREG(status.st_mode) or stat.S_ISDIR(status.st_mode)
            if is_file_or_directory and status.st_dev == device and status.st_mode & stat.S_IWOTH:
                count += 1
    return count


def path_facts(path):
    try:
        status = os.stat(path)
    except FileNotFoundError:
        return None
    directory = stat.S_ISDIR(status.st_mode)
    return {
        "mode": stat.S_IMODE(status.st_mode),
        "uid": status.st_uid,
        "world_writable": count_world_writable(path) if directory else 0,
    }


def environment_files(directory):
    found = []
    for entry in sorted(os.scandir(directory), key=lambda item: item.name):
        name = entry.name
        secret = name == ".env" or name.startswith(".env.") or name.endswith(".env")
        if secret and not name.endswith(".example") and entry.is_file():
            found.append({"path": entry.path, "mode": stat.S_IMODE(entry.stat().st_mode)})
    return found


def account(name, uid):
    try:
        found_uid = pwd.getpwnam(name).pw_uid
    except KeyError:
        found_uid = None
    try:
        found_name = pwd.getpwuid(uid).pw_name
    except KeyError:
        found_name = None
    return {"uid": found_uid, "name_of_uid": found_name}


def collect(policy):
    stack_root = policy["stack_root"]
    identifiers = docker("ps", "--all", "--quiet", "--no-trunc").split()
    networks = inspect("network", docker("network", "ls", "--quiet").split())
    directories = []
    if os.path.isdir(stack_root):
        directories = sorted(entry.name for entry in os.scandir(stack_root) if entry.is_dir())
    stacks = policy["stacks"]
    return {
        "containers": [container(data, policy) for data in inspect("container", identifiers)],
        "networks": [
            {
                "name": network["Name"],
                "project": (network.get("Labels") or {}).get("com.docker.compose.project"),
            }
            for network in networks
        ],
        "directories": directories,
        "paths": {
            item["path"]: path_facts(item["path"])
            for stack in stacks.values()
            for item in stack.get("private_paths", [])
        },
        "environment_files": {
            name: environment_files(os.path.join(stack_root, name))
            for name in directories
            if name in stacks
        },
        "accounts": {
            stack["account"]["name"]: account(stack["account"]["name"], stack["account"]["uid"])
            for stack in stacks.values()
        },
    }


def main():
    parser = argparse.ArgumentParser(description=__doc__.splitlines()[0])
    parser.add_argument("policy", help="the policy as base64-encoded JSON")
    arguments = parser.parse_args()
    json.dump(collect(json.loads(base64.b64decode(arguments.policy))), sys.stdout)


if __name__ == "__main__":
    main()
