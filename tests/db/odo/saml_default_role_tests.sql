-- Tests for authz.saml_default_role and its part in
-- authz.sync_saml_auto_roles(): roles every SAML user gets at each SAML
-- working location, alongside the attribute-to-role mappings.

BEGIN;

SELECT plan(19);

-- =============================================================================
-- Seed data
-- =============================================================================

-- Test Branch North-A (9010) and Test Branch North-B (9011)
\i seed/org_unit_data.sql

-- Start from no default roles: an app's manifest may have registered
-- some, and every default role adds a SAML-managed grant at each working
-- location, which these tests count. Rolled back with the rest.
DELETE FROM authz.saml_default_role;

INSERT INTO auth.usr (id, auth_method, username, email) VALUES
    (8100, 'saml', 'saml.default1', 'saml.default1@localhost'),
    (8101, 'saml', 'saml.default2', 'saml.default2@localhost');

INSERT INTO auth.saml_idp_config (id, entity_id, sso_url, name) VALUES
    (8100, 'urn:test:saml:idp:8100', 'https://test-idp/sso', 'Default Role IDP');

INSERT INTO auth.usr_saml_identities (user_id, idp_id, name_id) VALUES
    (8100, 8100, 'default1@test-idp'),
    (8101, 8100, 'default2@test-idp');

INSERT INTO auth.saml_idp_attribute (id, idp, key, label) VALUES
    (8100, 8100, 'department', 'Department');

INSERT INTO auth.saml_idp_attribute (id, idp, key, label, is_location, normalizer) VALUES
    (8101, 8100, 'Location', 'Location', TRUE, 'split_slash_first');

INSERT INTO authz.role (code, label, description) VALUES
    ('sdr_staff', 'SDR Staff', 'Every-staff role for default role tests'),
    ('sdr_other', 'SDR Other', 'Second default role for default role tests'),
    ('sdr_circ', 'SDR Circ', 'Mapped role for default role tests');

-- =============================================================================
-- Suite D: default roles
-- =============================================================================

-- User 8100 works at both North branches and has no attribute mappings.
INSERT INTO auth.saml_usr_working_location (ident, org_unit) VALUES
    (8100, 9010),
    (8100, 9011);

INSERT INTO authz.saml_default_role (role) VALUES ('sdr_staff');

SELECT authz.sync_saml_auto_roles(8100);

SELECT is(
    (SELECT COUNT(*)::INTEGER FROM authz.usr_role_org_map
      WHERE usr = 8100 AND role = 'sdr_staff' AND is_managed_by_saml),
    2,
    'D.1 A default role is granted at each working location'
);

SELECT set_eq(
    $$SELECT org_unit FROM authz.usr_role_org_map
       WHERE usr = 8100 AND role = 'sdr_staff' AND is_managed_by_saml$$,
    ARRAY[9010, 9011],
    'D.2 ... at exactly the working locations'
);

SELECT ok(
    NOT EXISTS (SELECT 1 FROM authz.usr_role_org_map
                 WHERE usr = 8100 AND NOT is_managed_by_saml),
    'D.3 Default roles are SAML-managed, not manual'
);

SELECT authz.sync_saml_auto_roles(8100);

SELECT is(
    (SELECT COUNT(*)::INTEGER FROM authz.usr_role_org_map
      WHERE usr = 8100 AND role = 'sdr_staff'),
    2,
    'D.4 Re-running the sync is idempotent'
);

-- Inactive defaults grant nothing.
INSERT INTO authz.saml_default_role (role, is_active) VALUES ('sdr_other', FALSE);
SELECT authz.sync_saml_auto_roles(8100);

SELECT ok(
    NOT EXISTS (SELECT 1 FROM authz.usr_role_org_map
                 WHERE usr = 8100 AND role = 'sdr_other'),
    'D.5 An inactive default role is not granted'
);

-- Activate, then deactivate.
UPDATE authz.saml_default_role SET is_active = TRUE WHERE role = 'sdr_other';
SELECT authz.sync_saml_auto_roles(8100);

SELECT is(
    (SELECT COUNT(*)::INTEGER FROM authz.usr_role_org_map
      WHERE usr = 8100 AND role = 'sdr_other' AND is_managed_by_saml),
    2,
    'D.6 Activating a default role grants it on the next sync'
);

UPDATE authz.saml_default_role SET is_active = FALSE WHERE role = 'sdr_other';
SELECT authz.sync_saml_auto_roles(8100);

SELECT ok(
    NOT EXISTS (SELECT 1 FROM authz.usr_role_org_map
                 WHERE usr = 8100 AND role = 'sdr_other'),
    'D.7 Deactivating a default role removes it on the next sync'
);

SELECT is(
    (SELECT COUNT(*)::INTEGER FROM authz.usr_role_org_map
      WHERE usr = 8100 AND role = 'sdr_staff'),
    2,
    'D.8 ... and leaves the other default role alone'
);

-- Removing a default role removes its grants.
DELETE FROM authz.saml_default_role WHERE role = 'sdr_other';
UPDATE authz.saml_default_role SET is_active = TRUE WHERE role = 'sdr_staff';
DELETE FROM authz.saml_default_role WHERE role = 'sdr_staff';
SELECT authz.sync_saml_auto_roles(8100);

SELECT ok(
    NOT EXISTS (SELECT 1 FROM authz.usr_role_org_map WHERE usr = 8100),
    'D.9 Removing a default role removes its grants on the next sync'
);

-- Losing a working location removes the default role there.
INSERT INTO authz.saml_default_role (role) VALUES ('sdr_staff');
SELECT authz.sync_saml_auto_roles(8100);
DELETE FROM auth.saml_usr_working_location WHERE ident = 8100 AND org_unit = 9011;
SELECT authz.sync_saml_auto_roles(8100);

SELECT set_eq(
    $$SELECT org_unit FROM authz.usr_role_org_map
       WHERE usr = 8100 AND role = 'sdr_staff'$$,
    ARRAY[9010],
    'D.10 A default role leaves with a working location'
);

-- =============================================================================
-- Suite B: a role that is both mapped and default
-- =============================================================================

INSERT INTO auth.saml_usr_attr (ident, attr, value) VALUES (8100, 8100, 'Circulation');
INSERT INTO authz.saml_attr_role_map (attr, role, attr_value) VALUES
    (8100, 'sdr_staff', 'Circulation');
SELECT authz.sync_saml_auto_roles(8100);

SELECT is(
    (SELECT COUNT(*)::INTEGER FROM authz.usr_role_org_map
      WHERE usr = 8100 AND role = 'sdr_staff'),
    1,
    'B.1 A role both mapped and default is granted once per location'
);

DELETE FROM authz.saml_default_role WHERE role = 'sdr_staff';
SELECT authz.sync_saml_auto_roles(8100);

SELECT ok(
    EXISTS (SELECT 1 FROM authz.usr_role_org_map
             WHERE usr = 8100 AND role = 'sdr_staff' AND org_unit = 9010),
    'B.2 Removing the default keeps the role while the mapping still matches'
);

INSERT INTO authz.saml_default_role (role) VALUES ('sdr_staff');
UPDATE authz.saml_attr_role_map SET is_active = FALSE WHERE attr = 8100;
SELECT authz.sync_saml_auto_roles(8100);

SELECT ok(
    EXISTS (SELECT 1 FROM authz.usr_role_org_map
             WHERE usr = 8100 AND role = 'sdr_staff' AND org_unit = 9010),
    'B.3 Deactivating the mapping keeps the role while it is a default'
);

DELETE FROM authz.saml_default_role WHERE role = 'sdr_staff';
SELECT authz.sync_saml_auto_roles(8100);

SELECT ok(
    NOT EXISTS (SELECT 1 FROM authz.usr_role_org_map WHERE usr = 8100),
    'B.4 With neither source left, the role is removed'
);

DELETE FROM authz.saml_attr_role_map WHERE attr = 8100;
DELETE FROM auth.saml_usr_attr WHERE ident = 8100;

-- =============================================================================
-- Suite M: manual assignments and users without a working location
-- =============================================================================

-- A manual assignment of a default role survives the default's removal.
INSERT INTO authz.usr_role_org_map (usr, role, org_unit) VALUES (8100, 'sdr_staff', 9010);
INSERT INTO authz.saml_default_role (role) VALUES ('sdr_staff');
SELECT authz.sync_saml_auto_roles(8100);
DELETE FROM authz.saml_default_role WHERE role = 'sdr_staff';
SELECT authz.sync_saml_auto_roles(8100);

SELECT ok(
    EXISTS (SELECT 1 FROM authz.usr_role_org_map
             WHERE usr = 8100 AND role = 'sdr_staff' AND org_unit = 9010
               AND NOT is_managed_by_saml),
    'M.1 A manual assignment of the same role is untouched'
);

-- User 8101 has no working location: like mapped roles, defaults grant
-- nothing (there is no org unit to grant them at).
INSERT INTO authz.saml_default_role (role) VALUES ('sdr_staff');
SELECT authz.sync_saml_auto_roles(8101);

SELECT ok(
    NOT EXISTS (SELECT 1 FROM authz.usr_role_org_map WHERE usr = 8101),
    'M.2 A SAML user with no working location gets no default roles'
);

-- =============================================================================
-- Suite E: end to end, through the sign-in trigger
-- =============================================================================

-- A sign-in stores the assertion's attributes; the trigger derives the
-- working location and syncs roles, defaults included.
UPDATE auth.usr_saml_identities
   SET attributes = '{"Location": "Test Branch North-B/IT"}'::jsonb
 WHERE user_id = 8101;

SELECT ok(
    EXISTS (SELECT 1 FROM authz.usr_role_org_map
             WHERE usr = 8101 AND role = 'sdr_staff' AND org_unit = 9011
               AND is_managed_by_saml),
    'E.1 A sign-in grants the default role at the derived working location'
);

-- =============================================================================
-- Suite C: constraints
-- =============================================================================

SELECT throws_ok(
    $$INSERT INTO authz.saml_default_role (role) VALUES ('sdr_staff')$$,
    '23505', NULL,
    'C.1 A role is a default role at most once'
);

SET CONSTRAINTS ALL IMMEDIATE;

SELECT throws_ok(
    $$INSERT INTO authz.saml_default_role (role) VALUES ('sdr_no_such_role')$$,
    '23503', NULL,
    'C.2 A default role must be an existing role'
);

SELECT * FROM finish();

ROLLBACK;
