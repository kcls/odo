# Writing odo data in SQL

An application's platform data, and an installation's own site data, are
installed by a sqitch project that writes odo's tables directly. That
replaced odo-register, a CLI that applied JSON manifests through the
admin APIs and could only create. A sqitch project can also change and
remove what it installed.

Writing directly skips the APIs' input checks. 018 makes the database
enforce the three that matter; the rest of this page covers what a SQL
author has to do by hand.

## Which tables

These tables are a contract: odo keeps their columns stable, and says so
in a release's notes when one has to change.

| Owner | Tables |
|---|---|
| An application | `authz.permission`, `authz.role`, `authz.role_permission`, `notification.template`, `asset.directory` |
| A site | `org.unit`, `auth.saml_idp_config`, `auth.saml_sp_config`, `auth.saml_idp_attribute`, `authz.saml_attr_role_map`, `authz.saml_default_role`, `notification.email_group`, `notification.email_group_member`, plus the application tables for roles and grants of its own |

Don't write any other table. The seeded org unit types (017) need no
site data. An installation that adds a type of its own writes
`org.unit_type` the same way as `org.unit`.

## What the database checks

- **Uniqueness and keys:**
  - Natural keys: permission and role `code`; `(role, perm)`; template `code`; IdP `entity_id`.
  - Live-row partial indexes: org unit `code` and `label`, email group `code`, active SP `entity_id`.
  - Every foreign key.
- **018's rules:**
  - Org unit codes are 1-100 bytes with no whitespace.
  - Asset directory paths are relative, with no empty, `.` or `..` segment.
  - A SAML attribute's normalizer is NULL or one that `auth.normalize_saml_attr_value()` knows.
- **Hard deletes are blocked by a trigger.** Remove a row by setting `deleted_at`. A revert that has to delete rows it inserted sets `SET LOCAL app.allow_hard_delete = 'on'`.
- **Template versions are recorded by a trigger**, `notification.record_template_version`, for SQL writes as for API ones.

## What it doesn't check

- **Templates compile.** The API compiles the subject and bodies against `sample_data` on create. In SQL, a broken template shows up only when a notification is sent, as a render error. Check it in the application's CI instead, by rendering each template with its sample data.
- **`notification.template.created_by`** is NOT NULL with no default. Set it to the `odo-registration` account (uuid `5eed0000-0000-4000-a000-000000000002`), looked up by uuid: it can't log in, and exists to be the author of installed data. Also set `app.actor_id` to that account's id, so the version trigger records who made the change. That lets an update be told apart from one made by hand in odo-admin.
- **`notification.template.org_unit`** defaults to a hard-coded `1`. Set it to the root instead: `(SELECT id FROM org.unit WHERE parent IS NULL AND deleted_at IS NULL)`.
- **A NULL normalizer escapes the unique key.** `auth.saml_idp_attribute` is unique on `(idp, key, normalizer)`, so a second row with a NULL normalizer is not a conflict. Insert with `WHERE NOT EXISTS`, not `ON CONFLICT`.
- **SAML attribute maps are expanded per IdP.** A map belongs to one IdP's attribute, so add one for every IdP that defines the key: join on `auth.saml_idp_attribute` by key.
- **Trimming.** The API trims labels and codes; SQL stores what it's given.

## Writing changes

- **Insert only what's missing,** by natural key: `ON CONFLICT DO NOTHING`, or `WHERE NOT EXISTS` where the key is a partial index or holds a NULL. This lets a project's first change run over data installed earlier, by hand or by the old odo-register, without failing or changing it.
- **Pin a uuid for anything another database refers to,** such as org units and email groups that an application stores. A rebuilt database then gets the same uuids, and those references still resolve.
- **Guard updates on the value being replaced** (`… AND label = 'old label'`), so a change made by hand in odo-admin since stays as it was set. The revert guards on the new value the same way.
- **Name the odo changes the data needs** with a cross-project dependency, such as `odo:018_data_checks`. sqitch then refuses to deploy until they're there.
- **The deferred foreign keys on `org.unit_type`** mean an `ALTER TABLE` after DML in the same transaction needs `SET CONSTRAINTS ALL IMMEDIATE` first.
- **Verify scripts assert structure only.** An admin may change any of these rows in odo-admin afterwards, and verify has to keep passing.

No odo service caches these rows: each reads them per request, so a
change takes effect at once. SAML attribute maps and default roles reach a
user at their next SAML sign-in, as they do through the API.

## Deploying an application's project

An application keeps its project in `src/sqitch/odo-registration` in its
own repository. It deploys into odo's database and sqitch registry, so
its plan can name odo's changes as dependencies. In a cluster, the
application's migrate image deploys it after the application's own
schema. In development, run odo's `manage-database.sh` from the
application's checkout:

```bash
scripts/manage-database.sh deploy-registration   # also revert-, status-, verify-registration
scripts/manage-database.sh deploy-test-registration   # dev only: tests/fixtures/odo-registration/
```

The second loads the application's dev fixtures for odo's database, its
test users and their roles, as plain SQL like odo's own `tests/fixtures/`.

These commands take the plan from the application's checkout and connect
to odo's database, not the application's. While an application's
project is deployed, odo's `revert-all` and `reset-demo` refuse to run,
because the project requires odo's changes. Revert it first with
`revert-registration`, then deploy it again afterwards.
