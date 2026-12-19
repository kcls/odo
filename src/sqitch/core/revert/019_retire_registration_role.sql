-- Revert odo:019_retire_registration_role from pg

-- Restores the role, its grants from 002, 005 and 013, and the account's
-- assignment. The account stays inactive: nothing that could use it is
-- left, and 004 is what an install expects anyway.

BEGIN;

INSERT INTO authz.role (code, description, label)
VALUES ('odo-registration',
        'Machine account role holding exactly the permissions app registration needs',
        'App Registration Service Account')
ON CONFLICT DO NOTHING;

INSERT INTO authz.role_permission (role, perm, min_depth) VALUES
    -- 002_odo_seed
    ('odo-registration', 'odo.auth.session', 0),
    ('odo-registration', 'odo.auth.role.write', 0),
    ('odo-registration', 'odo.auth.user.write', 0),
    ('odo-registration', 'odo.auth.user_role.write', 0),
    ('odo-registration', 'odo.auth.saml.read', 0),
    ('odo-registration', 'odo.auth.saml.write', 0),
    ('odo-registration', 'odo.notify.template.write', 0),
    ('odo-registration', 'odo.notify.email_group.write', 0),
    ('odo-registration', 'odo.asset.directory.write', 0),
    -- 005_registration_org_units
    ('odo-registration', 'odo.org.unit.read', 0),
    ('odo-registration', 'odo.org.unit.write', 0),
    -- 013_registration_read_perms
    ('odo-registration', 'odo.auth.role.read', 0),
    ('odo-registration', 'odo.auth.user.read', 0),
    ('odo-registration', 'odo.auth.user_role.read', 0),
    ('odo-registration', 'odo.notify.template.read', 0),
    ('odo-registration', 'odo.asset.directory.read', 0)
ON CONFLICT DO NOTHING;

INSERT INTO authz.usr_role_org_map (usr, role, org_unit)
SELECT u.id, 'odo-registration', (SELECT id FROM org.root())
  FROM auth.usr u
 WHERE u.uuid = '5eed0000-0000-4000-a000-000000000002'
   AND NOT EXISTS (SELECT 1 FROM authz.usr_role_org_map m
                    WHERE m.usr = u.id AND m.role = 'odo-registration');

COMMIT;
