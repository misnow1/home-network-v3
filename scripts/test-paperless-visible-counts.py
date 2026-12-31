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
    def __init__(
        self,
        pk: int,
        username: str,
        superuser: bool = False,
        view: bool = True,
        active: bool = True,
    ):
        self.pk, self.username, self.is_superuser, self.view = pk, username, superuser, view
        self.is_active = active

    def has_perm(self, perm: str) -> bool:
        # As Django does it: an inactive user has no permission.
        return self.is_active and (self.is_superuser or (self.view and perm == "documents.view_document"))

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
        if not user.is_active:
            return []
        return [
            row[0]
            for row in rows
            if user.is_superuser or row[1] in (None, user.pk) or user.pk in row[3]
        ]

    manager = types.SimpleNamespace(
        order_by=lambda field: sorted(users, key=lambda u: getattr(u, field))
    )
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
        # The line also says who is a superuser now, because the count does not show it.
        lines = run([User(1, "admin", superuser=True)], self.ROWS)
        self.assertEqual(lines, ["admin\t3\tsuperuser"])

    def test_each_user_gets_a_line_in_name_order(self) -> None:
        # The order of the ids is not the order of the names.
        users = [User(1, "bob"), User(2, "alice")]
        self.assertEqual(run(users, self.ROWS), ["alice\t3", "bob\t3"])

    def test_it_says_when_a_user_lacks_the_view_permission(self) -> None:
        users = [User(3, "carol", superuser=True, view=False)]
        self.assertEqual(
            run(users, self.ROWS), ["carol\t1\tsuperuser, no view_document permission"]
        )

    def test_an_inactive_user_sees_nothing_and_needs_no_permission_note(self) -> None:
        users = [User(1, "dave", active=False)]
        self.assertEqual(run(users, self.ROWS), ["dave\t0\tinactive"])


if __name__ == "__main__":
    unittest.main()
