# User Roles and Permissions

## Basics

Access to perform actions is granted through a combination of roles and permissions.

### Roles

Roles are assigned to users at org units. The assigned role defines
which permissions are applicable. The assigned org unit defines the
portion of the org unit tree where the role is active: a role assigned
to an org unit implicitly also assigns the role at all descendant/child org units.

Note that "granting a role at an org unit" and "having permission at an org unit" 
are not identical concepts.  More below.

### Permissions

Permissions define an action to be performed and a minimum depth (maximum
height in the org unit tree) where the permission applies.

### Roles + Permissions

The combination of a role org unit and a permission's minimum depth define
total range of permissibility.

### Three Examples

#### An Org Tree

* Root (depth 0)
  * Region-A (depth 1)
    * Branch-A1 (depth 2)
    * Branch-A2 (depth 2)
      * Department-A2 (depth 3)
  * Region-B (depth 1)
    * Branch-B1 (depth 2)
    * Branch-B2 (depth 2)

#### Example 1: Role Depth Matches Permission Depth

* User U has the 'reporter' role at Branch-A2. The role grants the
  'report.create' permission with `min_depth` of 2.
* U can create reports at Branch-A2 and Department-A2.

#### Example 2: Role Depth Deeper Than Permission Depth

* User U has the 'reporter' role at Branch-A2. The role grants the
  'report.create' permission with `min_depth` of 1.
* U can create reports at Region-A, Branch-A1, Branch-A2, and Department-A2.

In this scenario, the permission checker walks up the org unit tree
until it encounters the org unit at the permission depth (`min_depth`
1 = Region-A), then includes all descendant org units at depth >=
`min_depth`. This enables "sibling expansion" - Branch-A1 is included
even though it's a sibling of Branch-A2.

#### Example 3: Role Depth Shallower Than Permission Depth

* User U has the 'reporter' role at Region-A. The role grants the
  'report.create' permission with `min_depth` of 2.
* U can create reports at Branch-A1, Branch-A2, and Department-A2.
  * Notably U cannot create reports linked to Region-A since the permission
    `min_depth` forbids it.

In this scenario, the permission checker grants the permission to U at
all descendant org units of the role org unit that have depth >= `min_depth` (depth >= 2).

## Database Schema

User roles and permissions are primarily expressed through 4 DB tables.

* ```authz.permission```
  * Specifies an action a user is allowed to perform.
* ```authz.role```
  * Defines a collection of permissions.
* ```authz.role_permission```
  * Links a permission to a role and specifies the minimum org unit tree depth 
    where the permission is granted.
* ```authz.usr_role_org_map```
  * Links a user to a role at an org unit, including its descendant org units.

* ```authz.saml_attr_role_map``` and ```authz.saml_default_role```
  * Roles granted automatically to users who sign in through SAML; see
    below.

## Roles from SAML Sign-in

A user who signs in through SAML is granted roles automatically, from
two sources:

* **Attribute mappings** (`authz.saml_attr_role_map`): a role for each
  active mapping whose attribute value matches one of the user's SAML
  attributes (e.g. job title "Branch Manager" -> `branch-manager`).
* **Default roles** (`authz.saml_default_role`): roles every SAML user
  gets, whatever their attributes, e.g. an app's "all staff" role, which
  would otherwise need a mapping for every job title.

Both are granted at each of the user's SAML working locations (the org
units matched from location-flagged attributes), flagged
`is_managed_by_saml`, by `authz.sync_saml_auto_roles()`. That runs on
every SAML sign-in, so a change to either reaches a user at their next
sign-in. A SAML-managed assignment is removed at the sync once neither
an active mapping nor an active default role calls for it at that
location; manual assignments are never touched. A SAML user with no
working location gets no automatic roles of either kind.

Manage both in odo-admin (SAML: an identity provider's page for its
mappings, the SAML overview for default roles), with `odo.auth.saml.read`
and `odo.auth.saml.write`. A role can't be deleted while a mapping or a
default role refers to it.

Outside odo-admin, a site installs them in SQL from its own sqitch
project (see `writing-data-in-sql.md`). A mapping belongs to an IdP's
attribute, so add one for every IdP that defines the key:

```sql
INSERT INTO authz.saml_attr_role_map (attr, role, attr_value)
SELECT a.id, 'branch-manager', 'Branch Manager'
  FROM auth.saml_idp_attribute a
 WHERE a.key = 'Title'
ON CONFLICT (attr, role, attr_value) DO NOTHING;

INSERT INTO authz.saml_default_role (role) VALUES ('incident-staff')
ON CONFLICT (role) DO NOTHING;
```

`is_active` defaults to true on both. A mapping's or default role's
role must exist first. Default roles are site data: which apps' roles
every staff member gets is a site's decision, so they belong in a site's
data (odo-deploy), not an app's.
