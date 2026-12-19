-- Tests for 019_retire_registration_role: the odo-registration role is
-- gone with its grants, and the account stays as the inert author of
-- data apps and sites install in SQL.

BEGIN;

SELECT plan(5);

SELECT is_empty(
    $$SELECT 1 FROM authz.role WHERE code = 'odo-registration'$$,
    'The odo-registration role is gone');

SELECT is_empty(
    $$SELECT 1 FROM authz.role_permission WHERE role = 'odo-registration'$$,
    'No grants are left on it');

SELECT is(
    (SELECT status::text FROM auth.usr
      WHERE uuid = '5eed0000-0000-4000-a000-000000000002'),
    'inactive',
    'The account exists and cannot log in');

SELECT is_empty(
    $$SELECT 1 FROM authz.usr_role_org_map m
        JOIN auth.usr u ON u.id = m.usr
       WHERE u.uuid = '5eed0000-0000-4000-a000-000000000002'$$,
    'The account holds no roles');

SELECT is(
    (SELECT count(*)::int FROM auth.local_account la
       JOIN auth.usr u ON u.id = la.usr
      WHERE u.uuid = '5eed0000-0000-4000-a000-000000000002'
        AND la.password_hash = crypt('odo-registration-dev-only', la.password_hash)),
    0,
    'The published dev password no longer works');

SELECT * FROM finish();

ROLLBACK;
