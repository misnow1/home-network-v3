#!/usr/bin/env python3
"""Test the collector functions that decide what leaves the host. No Docker is necessary."""

import sys
import unittest
from pathlib import Path
from unittest import mock

import yaml

ROOT = Path(__file__).resolve().parent.parent
sys.dont_write_bytecode = True
sys.path.insert(0, str(ROOT / "tests/integration/files"))

import compose_hardening_collect as collect  # noqa: E402

POLICY = yaml.safe_load(
    (ROOT / "tests/integration/vars/compose_hardening.yml").read_text(encoding="utf-8")
)["compose_hardening_policy"]


class HealthcheckTest(unittest.TestCase):
    def facts(self, test):
        return collect.healthcheck_facts(test, POLICY["jobs"])

    def test_ping_satisfies_the_cache(self):
        found = self.facts(["CMD", "valkey-cli", "-a", "hunter2", "ping"])
        self.assertEqual(found, {"present": True, "jobs": ["cache"]})

    def test_a_version_command_does_not(self):
        found = self.facts(["CMD", "valkey-server", "--version"])
        self.assertEqual(found, {"present": True, "jobs": []})

    def test_no_healthcheck(self):
        for test in (None, [], ["NONE"]):
            self.assertEqual(self.facts(test), {"present": False, "jobs": []}, test)


class MountTest(unittest.TestCase):
    def facts(self, options):
        mount = {"Type": "volume", "Name": "data", "Source": "/var/lib/docker/volumes/data/_data"}
        with mock.patch.object(collect, "inspect", return_value=[{"Options": options}]):
            return collect.mount_facts(mount)

    def test_a_volume_that_binds_a_directory_is_a_bind_mount(self):
        found = self.facts({"type": "none", "o": "bind", "device": "/home"})
        self.assertEqual(found, {"type": "bind", "real_source": "/home"})

    def test_a_plain_volume_stays_a_volume(self):
        self.assertEqual(self.facts(None)["type"], "volume")


class ArgumentsTest(unittest.TestCase):
    def test_only_the_command_lines_of_the_policy_are_known(self):
        expected = {"bash ./run svc-cron", "sleep infinity", "busybox crond -f -S -l 5"}
        self.assertEqual(collect.known_arguments(POLICY), expected)


if __name__ == "__main__":
    unittest.main()
