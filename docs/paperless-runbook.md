# Paperless multi-user scan-to-drive runbook

Paperless-ngx on **kif** (`/srv/docker/paperless`) is managed by `roles/paperless`
(`playbooks/paperless.yml`). Scanners drop files into per-user consume subdirectories over
**SMB** (`\\kif\paperless\<user>`) or **WebDAV** (`https://scan.home.2123studios.com/<user>/`);
Paperless assigns the document owner from the subdirectory name.

See also: [fileserver-runbook.md](fileserver-runbook.md), [certbot-runbook.md](certbot-runbook.md),
[edge-access-model.md](edge-access-model.md), [vault-schema.md](vault-schema.md).

## Architecture

| Piece | Detail |
|---|---|
| Stack | Compose project `paperless` — webserver, MariaDB, Valkey, paperless-gpt, `webdav` |
| Volumes | `paperless_{data,media,trash,dbdata,redisdata}` (names preserved; already in backup vars) |
| Consume | A file in `/home/paperless/consume/<user>/` gets the Paperless owner `<user>` |
| Isolation | POSIX ACLs on each user folder. WebDAV uses `Require ldap-user` for each path |
| WebDAV | Apache httpd + mod_dav, LDAPS bind as the user (`ldap.home`), TLS cert for `scan.home` |
| Reachability | UFW on `br0`: 443 from LAN + SD-WAN CIDRs only; 8080 (paperless-gpt) LAN only; 8000 stays on VLAN 4 for proxy01 |

WebDAV requires **both** AD membership in `g-paperless` and an entry in `paperless_users`.
Apache binds as `svc-webdav-ldap` (read-only AD account created by `samba_dc_ldap_readers`,
password `vault_svc_webdav_ldap_password`) to look up users and group membership.

## Accounts and networks

The database and cache run as the Paperless account, with no capabilities
([ADR 005](adr/005-stack-account.md)). Their volume directories are 0700.
They join only the internal `backend` network. The web server joins `backend` and the default network.
The other services cannot reach the database or the cache.

## Directories and access

The Paperless account (uid 10003) owns these directories. The group is `g-paperless`.
Other users get no access.

| Directory below `/home/paperless` | Mode | Members of `g-paperless` |
|---|---|---|
| `.` | 0750 | Can read it |
| `consume` | 2750 | Can list it and enter their own user folder |
| `consume/<user>` | 2770 | No access. ACL entries give access to `<user>` and the account |
| `consume-staging`, `data`, `export`, `scripts`, `gpt`, `gpt/hocr`, `gpt/pdf`, `gpt/config`, `gpt/db` | 0700 | No access |

Send each scan to a user folder. You cannot write to the root of the share.
Only the Paperless account can put a file in the root. That file goes to `paperless_default_owner`.
`playbooks/paperless.yml` and the `[paperless]` share in `playbooks/fileserver.yml` set the same owner and mode on `consume`.
In `fileserver_shares`, set `manage_path` to owner `"10003"`, group `g-paperless` and mode `"2750"`.
Do this before you converge the file server. An old value opens `consume` again.

### Remove the ACL entries of the old uid

Earlier versions of the role gave uid 1001 access to the user folders. No account has this uid now.
Do this step one time:

```bash
sudo find /home/paperless/consume -mindepth 1 -type d -exec setfacl -x u:1001,d:u:1001 {} +
sudo find /home/paperless/consume -mindepth 2 -type f -exec setfacl -x u:1001 {} +
sudo getfacl -Rn /home/paperless/consume | grep ':1001:'   # no output
```

## Image versions

Each image has a version in `roles/paperless/defaults/main.yml`. No automatic update changes these versions.
To upgrade, change the version, preview the converge and apply it.
Do not change the major version of MariaDB without its own procedure (issue #97).

## Migration to the Paperless account

The first converge after issue #96 moves the data. It does these steps by itself:

1. It pulls the new images.
2. It stops the consumer, the scheduler and the web server. It waits for the task queue to empty.
3. It stops the stack and deletes the Redis dump. Valkey cannot read it.
4. It changes the owner of the database and cache volumes, and starts the stack.

Paperless is down during these steps. A long task can make the wait take 35 minutes or more.
Do not run it between 02:00 and 04:00, because the backup stops the same containers.
The play refuses to stop the stack while the backup runs.
If the drain fails, the services start again and no data changes.
If they do not start, run `docker compose restart webserver` in `/srv/docker/paperless`.
Do this only while the old compose file is in place.

Do these steps:

1. Dump the database, as in step 1 of [Rotate the database passwords](#rotate-the-database-passwords).
2. Confirm that the last backup succeeded.
3. Keep the settings and the history of paperless-gpt. See [Move the old settings and history](#move-the-old-settings-and-history).
4. Preview the converge, then apply it.
5. Run the [Hardening check](compose-hardening-runbook.md) and scan one document.

If the play says that the old cache can hold queued tasks, start the old stack and converge again.
If you cannot, or if you restored an old backup of `paperless_redisdata`, add `-e paperless_discard_cache=true`.
You lose the tasks that wait in Redis or in its dump. You lose no documents.

If the play says that containers run without a compose file, put `docker-compose.yml` back.
If you have no copy, do these steps:

1. Wait until Paperless shows no running task.
2. Run `docker stop paperless-webserver-1 paperless-broker-1 paperless-db-1 paperless-webdav-1 paperless-paperless-gpt-1`.
3. Converge with `-e paperless_discard_cache=true`.

### Roll back

1. Drain the queue: wait until Paperless shows no running task.
2. Remove the containers and networks. Never add `-v`, because it deletes the volumes.
   ```bash
   cd /srv/docker/paperless && sudo docker compose down
   ```
3. Delete the Valkey dump and give both volumes back to uid 999:
   ```bash
   sudo rm -f /var/lib/docker/volumes/paperless_redisdata/_data/dump.rdb
   sudo chown -R 999:999 /var/lib/docker/volumes/paperless_{dbdata,redisdata}/_data
   ```
4. Converge the commit before this change.

## Prerequisites (manual)

1. **AD attributes/group.** Users need RFC2307 attributes and `g-paperless` membership
   (`ctsnow` currently does not resolve on kif):
   ```bash
   samba-tool user addunixattrs ctsnow <uid> --gid-number=<gid>   # match fgoodwin's scheme
   samba-tool group addmembers g-paperless misnow1,fgoodwin,ctsnow
   getent passwd ctsnow; id ctsnow          # on kif
   ```
2. **DNS:** `scan.home.2123studios.com A 192.168.1.152` (and remote-site resolvers via AD DNS).
3. **LDAP reader account:** set `samba_dc_ldap_readers` (see `group_vars/dc/vars.yml.example`)
   and run `dc-converge.yml --limit dc`. Confirm the group DN (default
   `CN=g-paperless,CN=Users,DC=home,DC=2123studios,DC=com`):
   `samba-tool group show g-paperless | grep dn` and override `paperless_webdav_ldap_group_dn` if it differs.
   (Production, confirmed: `CN=g-paperless,CN=Users,DC=home,DC=2123studios,DC=com` — the default.)
4. **Vault:** add the `vault_paperless_*` keys. Use the existing `PAPERLESS_SECRET_KEY`.
   **Rotate** the OpenAI key and paperless-gpt API token (the old values were stored in
   plaintext); create an admin API token for Ansible. Revoke the old ones afterwards.
5. **Backup before cutover:**
   ```bash
   docker compose -f /srv/docker/paperless/docker-compose.yml exec webserver document_exporter ../export
   cp -a /srv/docker/paperless /srv/docker/paperless.pre-ansible
   ```
6. **Inventory:** add `kif` to a `paperless` group in `hosts.yml` and to `certbot`; copy the new
   variables from `host_vars/kif…/vars.yml.example`.

## Converge

```bash
ansible-playbook playbooks/fileserver.yml  --limit kif.home.2123studios.com
ansible-playbook playbooks/certbot.yml     --limit kif.home.2123studios.com
ansible-playbook playbooks/paperless.yml   --limit kif.home.2123studios.com -e allow_production=true --check --diff
ansible-playbook playbooks/paperless.yml   --limit kif.home.2123studios.com -e allow_production=true
```

## Rotate the database passwords

MariaDB reads `MARIADB_PASSWORD` and `MARIADB_ROOT_PASSWORD` only when it first creates the
database, so change them inside MariaDB **and** in the vault. Use `openssl rand -hex 32` for each
(hex needs no quoting in SQL or the compose `.env`).

1. Dump the database:
   ```bash
   (umask 077; docker exec paperless-db-1 sh -c \
     'mariadb-dump -h localhost -uroot -p"$MARIADB_ROOT_PASSWORD" --single-transaction paperless' \
     > ~/paperless-pre-rotation.sql) && tail -1 ~/paperless-pre-rotation.sql
   ```
2. Set `vault_paperless_db_password` and `vault_paperless_db_root_password`, then preview the converge.
3. Change the passwords in MariaDB, then converge **straight away**: Paperless cannot open new
   database connections in between.
   ```bash
   read -rs "APP?App password: "; echo; read -rs "ROOT?Root password: "; echo   # zsh
   printf "ALTER USER 'paperless'@'%%' IDENTIFIED BY '%s';\nALTER USER 'root'@'%%' IDENTIFIED BY '%s';\nALTER USER 'root'@'localhost' IDENTIFIED BY '%s';\n" \
     "$APP" "$ROOT" "$ROOT" |
     docker exec -i paperless-db-1 sh -c 'mariadb -h localhost -uroot -p"$MARIADB_ROOT_PASSWORD"'
   unset APP ROOT
   ```
4. Check that the web UI loads and `docker compose logs webserver` shows no access-denied errors,
   then delete the dump.

## Onboard a user

1. AD account with unix attributes, in `g-paperless`.
2. Add `- name: <user>` to `paperless_users`; set `vault_paperless_initial_passwords.<user>` if
   the Paperless user does not exist.
3. Re-run the playbook (creates dir + ACL, Paperless user, owner workflow, WebDAV `<Location>`).

## Add a Paperless setting

The role writes its own settings to `docker-compose.env`. Put each other setting in `paperless_extra_settings`:

```yaml
paperless_extra_settings:
  PAPERLESS_CONSUMER_ENABLE_BARCODES: true
```

See the [Paperless options](https://docs.paperless-ngx.com/configuration/).
Then preview the converge and apply it. A changed setting recreates the web server.
A converge replaces lines that you add to the file by hand.

The role writes each value in single quotes, so Compose reads it as it is.
For a secret value, refer to a `vault_` variable.

The role refuses a setting that it already manages. A name can use only `A-Z`, `0-9` and `_`.
A value must be a string, a number or a boolean. The role also refuses a value on two lines,
and a value that contains `\'` or ends with `\`.

## Pre-consume scripts

Paperless runs `pre-consume.sh` before it imports a file.
The scripts come from [paperless-ngx-multiuser](https://github.com/misnow1/paperless-ngx-multiuser).
Its README describes what they do.
The role downloads one pinned version to `/var/cache/paperless-scripts/` and checks each file.
Then it installs the files in `/home/paperless/scripts/`.
A preview with `--check` also downloads and checks them.
A converge replaces edits that you make on the host.

| Script | Function |
|---|---|
| `removepassword.py` | Decrypts a PDF and copies its PDF attachments to the user folder |
| `remove-blank-pages.sh` | Logs the blank pages. Removes them only when you turn removal on |

Set the PDF passwords in `vault_paperless_pdf_passwords`. The role writes them to `passwords.txt`.
When the list is empty, the role does not change a file that exists.

- The import of a PDF that needs a password fails when no password opens it.
  It also fails when the script cannot use `passwords.txt`.
- The attachments of a PDF in a user folder go to that folder.
- A web upload, a mail import and a file in the root of `consume` keep their attachments in the stored PDF.
- A barcode split copies only the pages, so the attachments of a split PDF are lost.

### Upgrade the scripts

1. Read the README of the new version.
2. Set `paperless_scripts_commit` to the full commit hash of the version.
3. Set `paperless_scripts_sha256`. Get each value with this command:
   ```bash
   curl -fsSL https://raw.githubusercontent.com/misnow1/paperless-ngx-multiuser/<commit>/pre-consume/<file> | sha256sum
   ```
4. Preview the converge, then apply it. A wrong commit or checksum fails the preview.

### Blank-page removal

Removal is off by default. The script writes `Would remove pages:` and the page numbers to the log:

```bash
cd /srv/docker/paperless && sudo docker compose logs webserver | grep 'Would remove pages'
```

Each line of one import has the same task ID. Search the log for that ID to find the file name.
Check the named pages in several documents.
Then set `paperless_remove_blank_pages: true` and converge.
Paperless keeps the edited file as the original. You cannot get a removed page back from Paperless.

## Scanner settings

| Protocol | Settings |
|---|---|
| WebDAV | `https://scan.home.2123studios.com/<user>/`, AD username/password, TLS on |
| SMB | `\\kif.home.2123studios.com\paperless\<user>`, AD credentials (`HOME\<user>`) |

If a scanner cannot trust Let's Encrypt, import ISRG Root X1 or use SMB.

### Separator sheets

A PATCH-T sheet splits one scan into several documents.
This needs `PAPERLESS_CONSUMER_ENABLE_BARCODES: true` in `paperless_extra_settings`.
Paperless removes each page that has the code.

For a duplex scan, print the code on both sides of the sheet.
A sheet with a code on one side can leave a blank first page in the next document.

## paperless-gpt

OCR reads each page of a document and replaces its whole text.
The history in the paperless-gpt page is the only way to undo this, so keep `gpt/db`.

The provider `llm` uploads no PDF. `PDF_UPLOAD_MODE` is `version` for a later change of provider.
An upload is then a new version of the same document. The owner stays.

| Folder below `/home/paperless/gpt` | Holds |
|---|---|
| `config` | Settings that a person saved in the paperless-gpt page. They override the environment. |
| `db` | The history for undo, and the OCR run log |
| `hocr`, `pdf` | Local OCR results |

A saved page limit is in `config/settings.json`, as `limit_pages`. The value `0` reads each page.
A workflow of paperless-gpt can also have its own limit, as `ocr_limit_pages`.
Do not reset the OCR defaults in the page. With `llm`, "Run OCR" then fails until you select "No PDF".

### Move the old settings and history

A container from before these folders keeps both inside itself. A converge replaces the container, so copy them first.
Do these steps on the Paperless host, before the converge:

1. Make the two folders:
   ```bash
   sudo install -d -o 10003 -g 10003 -m 0700 /home/paperless/gpt/config /home/paperless/gpt/db
   ```
2. Stop paperless-gpt, so that the history does not change during the copy:
   ```bash
   docker stop paperless-paperless-gpt-1
   ```
3. Keep a separate copy, in a new folder that only you can open. Each attempt gets its own folder:
   ```bash
   copy=~/paperless-gpt-copy-$(date +%Y%m%d-%H%M%S)
   mkdir -m 0700 "$copy"
   docker cp paperless-paperless-gpt-1:/app/config "$copy"
   docker cp paperless-paperless-gpt-1:/app/db "$copy"
   ```
4. Compare the size of the history in the copy with the size in the new folder:
   ```bash
   ls -l "$copy"/db/modification_history.db
   sudo ls -l /home/paperless/gpt/db/modification_history.db
   ```
   The second file does not exist at the first attempt.
   If the copy is missing or smaller than the file in the new folder, stop.
   The container then lost the old history, so keep the files in the new folders.
5. Copy both folders into the new folders, and give the files to the Paperless account:
   ```bash
   sudo cp -a "$copy"/config/. /home/paperless/gpt/config
   sudo cp -a "$copy"/db/. /home/paperless/gpt/db
   sudo chown -R 10003:10003 /home/paperless/gpt/config /home/paperless/gpt/db
   ```
6. Look for a saved page limit, also in the workflows of paperless-gpt:
   ```bash
   sudo grep limit_pages /home/paperless/gpt/config/settings.json
   sudo grep -r ocr_limit_pages /srv/docker/paperless/prompts
   ```
   If a number is not `0`, change that number to `0` with `sudoedit`.

Then converge. The converge starts paperless-gpt again.
If the old container starts again before a converge succeeds, do steps 2 to 6 again.
A container that `docker compose down` or a rollback made new has no old history. Step 4 finds this.
Delete the copies only when paperless-gpt shows its old history.

## Verify

```bash
ss -tlnp | grep -E ':(443|8080|8000)\b'
curl -u ctsnow -T t.pdf https://scan.home.2123studios.com/ctsnow/    # 201
curl -u ctsnow -T t.pdf https://scan.home.2123studios.com/fgoodwin/  # 401
```
Scan one PDF through SMB and one through WebDAV to the folder of `ctsnow`.
Confirm that Paperless gives both the owner `ctsnow`. From a remote-site host the cert must validate; from the Internet
the port must not answer.

The `webdav` workers must not run as root. After a converge, the parent `httpd` process is
uid 0 and every child is `paperless_container_uid`, with no `AH02155` in the log:

```bash
docker top paperless-webdav-1 -eo uid,pid,ppid,comm
docker compose -f /srv/docker/paperless/docker-compose.yml logs webdav | grep AH02155   # no new lines
```

Apache needs a name for that uid to drop privileges, and the container cannot see AD accounts,
so the role mounts its own `/etc/passwd` (`webdav/passwd`).

## Document visibility (per-user isolation)

Paperless shows a document to its **owner**, to users/groups it is explicitly shared
with, and to superusers. A document with **no owner is visible to every user holding
the global `view_document` permission** (and editable by anyone with `change_document`),
so it must never be left unowned.

- New scans: the consume-root workflow assigns `paperless_default_owner`; per-user
  workflows assign `consume/<user>/` to that user. Web/app uploads are owned by the uploader.
- The access policy in [paperless-ngx-multiuser](https://github.com/misnow1/paperless-ngx-multiuser#access-policy)
  sets the permissions of the group `Family`. Its README lists them and their limits.
- The policy tool is `policy/paperless_policy.py` in that repository.
  `check` prints the differences. `apply` adds access and corrects the workflows of the policy.
  `apply` does not remove a permission or a member. Read the README before you run `apply`.
- `apply` also shares, view only, each tag, correspondent and document type of both superusers.
  It does not share inbox tags. The tool cannot undo this, and a matching rule can hold private text.
- To remove a member, delete the name from `members`, and remove the user from `Family` in Paperless.
  If the name stays in `members`, the next `apply` adds the user again.
- `policy/local.toml` is not in Git. It lists `members`, `superusers` and `paperless_gpt_members`.
  See [Set up](https://github.com/misnow1/paperless-ngx-multiuser#set-up).
- A new user gets no access from the playbook. Add the name to `members`.
  Then run `check`, review the output and run `apply`.
- A member can add documents. The owners and grants limit which documents they can change and delete.
- A member can make share links of one document, not of several.
  A link needs no sign-in. A member can make one for each document that they can view.
- A member can revoke only their own links, and links with no owner.
  A link still works after its maker loses access. A superuser can delete it.
- Before you delete a user, delete their share links.
  Give their documents and saved views to another user.
- Members get no workflow permissions. Workflows have no owner and run on the documents of everyone.
- The two superuser and staff accounts are `svc-ansible` and `misnow1-admin`. Do not use them for daily work.
  `svc-ansible` owns the shared tags, correspondents and document types, and holds the Ansible token.
  `misnow1-admin` is the admin account of the maintainer.
- Do not give a member superuser or staff status. The Django admin site ignores document owners.
- The daily accounts have only the permissions of their groups. Give them no direct permissions.
- The group `Cars` stays, and the policy does not list it.
  Thus `check` exits with status 1. Expect only the line `group 'Cars' is not in the policy`.
- The policy tool does not check direct permissions, or the permissions and members of `Cars`.
  Review them by hand. On 2026-12-23, `Cars` had add, change and delete on documents and tags.
- Audit for leaks (read-only, needs the admin token and `Host: webserver`):
  `GET /api/documents/?owner__isnull=true` must return `count: 0`.
  This does not read the trash. `check` also reports documents with no owner in the trash.
  Each member can delete such a document for good.
- Count the documents that each user sees, without their passwords. The script only reads.
  It counts as if no user is a superuser. Compare the counts before and after you remove the superuser rights of a user.
  Equal counts do not prove that you removed the rights. The note `superuser` must be gone in the second run.
  A version of a document does not count. Run this from your clone:
  ```bash
  ssh <paperless-host> docker exec -i paperless-webserver-1 python3 manage.py shell -v 0 < scripts/paperless-visible-counts.py
  ```
  A user with the note `no view_document permission` sees nothing until a group gives that permission.
  A user with the note `inactive` sees nothing. If the output has no user line, or shows `>>>`, run it again.

## Troubleshooting

| Symptom | Check |
|---|---|
| `getent passwd <user>` empty | RFC2307 attributes missing in AD |
| Scanner reports 404 for a folder that exists | The log shows `GET` with 404. Converge `playbooks/paperless.yml`: `httpd.conf` must load `mod_autoindex` and set `Options Indexes` |
| WebDAV 401 for a valid user | `docker compose logs webdav`; LDAPS reachable; user in `paperless_users` and in the AD group; bind password and `paperless_webdav_ldap_group_dn` correct |
| File stays in consume | container UID ACL (`getfacl consume/<user>`); `docker compose logs webserver` |
| Wrong owner | workflow order — per-user workflows (order ≥ 10) must follow the default (0) |
| Workflow API errors after an upgrade | Paperless workflow API shape changed; adjust `tasks/api.yml` |
