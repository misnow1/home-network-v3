"""Print how many documents each user sees when that user is not a superuser.

Django runs this file in the Paperless container. It only reads.

    docker exec -i paperless-webserver-1 python3 manage.py shell < paperless-visible-counts.py

Each line has a user name and a count, with a tab between them. A version of a document does not
count. A user with no `view_document` permission gets a note, because such a user sees nothing in
Paperless until a group gives that permission.
"""

from django.contrib.auth.models import User
from documents.models import Document
from documents.permissions import permitted_object_ids

for user in User.objects.order_by("username"):
    # Only in memory. Paperless shows a superuser each document, so ask as a normal user.
    user.is_superuser = False
    visible = permitted_object_ids(user, Document, "view_document")
    count = Document.objects.filter(root_document__isnull=True).filter(id__in=visible).count()
    note = "" if user.has_perm("documents.view_document") else "\tno view_document permission"
    print(f"{user.username}\t{count}{note}")
