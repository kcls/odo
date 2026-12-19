-- Verify odo:019_retire_registration_role on pg

BEGIN;

-- The role is gone...
SELECT 1/(NOT EXISTS (SELECT 1 FROM authz.role
                       WHERE code = 'odo-registration'))::int;

-- ...and the account stays, since installed data names it as author.
SELECT 1/COUNT(*) FROM auth.usr
 WHERE uuid = '5eed0000-0000-4000-a000-000000000002';

ROLLBACK;
