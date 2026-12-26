# ADR 005: One account for each compose stack

## Status

Accepted

## Context

The app, cache and database of a compose stack can run as one host account or as separate accounts.
The containers do not share files. A broken web server cannot read the volume of its database.
It already has the database password and can reach the cache, so separate accounts do not protect them.

## Decision

Each stack uses **one account** for its app, cache and database ([issue #76](https://github.com/misnow1/home-network-v3/issues/76)).
The database and cache also get these limits:

- They run with no capabilities and with `no-new-privileges`.
- They join only an internal network that the app also joins. Other services cannot reach them.
- Their volume directories are 0700, because the group of the account can have people in it.

## Accepted risk

A process that escapes its container as this account can read the files and processes of the whole stack.
Separate accounts would limit that. An escape that gets root is not limited by either design.

## Options considered

| Option | Why not |
|---|---|
| Separate accounts for database and cache | More AD accounts and rules, for protection only after a container escape |
| Image default ids | uid 999 and gid 999 belong to other host accounts |
