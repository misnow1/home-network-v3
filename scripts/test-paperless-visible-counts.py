#!/usr/bin/env python3
"""Test paperless-visible-counts.py with small stand-ins for Django and Paperless."""

from __future__ import annotations

import contextlib
import io
import runpy
import sys
import types
import unittest
from pathlib import Path
from unittest import mock

SCRIPT = Path(__file__).with_name("paperless-visible-counts.py")


class User:
    def __init__(self, pk: int, username: str, superuser: bool = False, view: bool = True):
        self.pk, self.username, self.is_superuser, self.view = pk, username, superuser, view

    def has_perm(self, perm: str) -> bool:
        return self.is_superuser or (self.view and perm == "documents.view_document")

    def save(self) -> None:
        raise AssertionError("the script must not change a user")


class Documents:
    """Document.objects: rows of (id, owner, root, ids of the users with a grant)."""

    def __init__(self, rows: list[tuple]):
        self.rows = rows

    def filter(self, **query: object) -> "Documents":
        rows = self.rows
        for name, value in query.items():
            if name == "root_document__isnull":
                rows = [row for row in rows if (row[2] is None) == value]
            elif name == "id__in":
                rows = [row for row in rows if row[0] in value]
            else:
                raise AssertionError(f"unexpected filter {name}")
        return Documents(rows)

    def count(self) -> int:
        return len(self.rows)


def run(users: list[User], rows: list[tuple]) -> list[str]:
    document = types.SimpleNamespace(objects=Documents(rows))

    # As documents.permissions does it: a superuser gets each document.
    def permitted_object_ids(user: User, model: object, perm: str) -> list[int]:
        assert model is document and perm == "view_document"
        return [
            row[0]
            for row in rows
            if user.is_superuser or row[1] in (None, user.pk) or user.pk in row[3]
        ]

    manager = types.SimpleNamespace(order_by=lambda field: sorted(users, key=lambda u: u.username))
    modules = {
        "django.contrib.auth.models": types.SimpleNamespace(User=types.SimpleNamespace(objects=manager)),
        "documents.models": types.SimpleNamespace(Document=document),
        "documents.permissions": types.SimpleNamespace(permitted_object_ids=permitted_object_ids),
    }
    output = io.StringIO()
    with mock.patch.dict(sys.modules, modules), contextlib.redirect_stdout(output):
        runpy.run_path(str(SCRIPT))
    return output.getvalue().splitlines()


class CountTest(unittest.TestCase):
    ROWS = [
        (1, 1, None, set()),
        (2, 2, None, {1}),
        (3, 2, None, set()),
        (4, None, None, set()),
        (5, 1, 1, set()),  # a version of document 1
    ]

    def test_a_superuser_counts_only_owned_granted_and_unowned_documents(self) -> None:
        self.assertEqual(run([User(1, "admin", superuser=True)], self.ROWS), ["admin\t3"])

    def test_each_user_gets_a_line_in_name_order(self) -> None:
        users = [User(2, "bob"), User(1, "alice")]
        self.assertEqual(run(users, self.ROWS), ["alice\t3", "bob\t3"])

    def test_it_says_when_a_user_lacks_the_view_permission(self) -> None:
        users = [User(3, "carol", superuser=True, view=False)]
        self.assertEqual(run(users, self.ROWS), ["carol\t1\tno view_document permission"])


if __name__ == "__main__":
    unittest.main()
