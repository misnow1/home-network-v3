"""Print how many documents each user sees when that user is not a superuser.

Django runs this file in the Paperless container. It only reads. The runbook has the command,
see "Document visibility" in docs/paperless-runbook.md.

Each line has a user name, a count and sometimes notes, with a tab between them. A version of a
document does not count. The notes are:

- `superuser`: the user is a superuser now. An active superuser sees each document in Paperless.
- `inactive`: the account is off, and sees nothing.
- `no view_document permission`: the user sees nothing until a group gives that permission.
"""

from django.contrib.auth.models import User
from documents.models import Document
from documents.permissions import permitted_object_ids

for user in User.objects.order_by("username"):
    notes = ["superuser"] if user.is_superuser else []
    # Only in memory. Paperless shows a superuser each document, so ask as a normal user.
    user.is_superuser = False
    visible = permitted_object_ids(user, Document, "view_document")
    count = Document.objects.filter(root_document__isnull=True).filter(id__in=visible).count()
    if not user.is_active:
        notes.append("inactive")
    elif not user.has_perm("documents.view_document"):
        notes.append("no view_document permission")
    print("\t".join([user.username, str(count), *([", ".join(notes)] if notes else [])]))
