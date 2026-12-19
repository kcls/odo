-- Deploy odo:019_retire_registration_role to pg
-- requires: 013_registration_read_perms

-- Retire the odo-registration role. Its grants (002, 005, 013) existed
-- for odo-register, the CLI that applied apps' and sites' JSON manifests
-- through the admin APIs. odo-register is gone: apps and sites install
-- their data with sqitch projects that write odo's tables directly
-- (docs/tech-docs/writing-data-in-sql.md), so nothing logs in as this
-- account any more, and a broadly privileged role with no user is only
-- something to get wrong.
--
-- The account itself stays, inactive and with a password nobody holds.
-- It is the author recorded on data installed that way (templates'
-- created_by and their version history), and apps pin its uuid in their
-- own databases (Current's ban letters), so it has to keep resolving.
--
-- Dev and CI databases that loaded the old dev fixture have it active
-- with a published password; this switches it off there too, as 004 did
-- for installs.

BEGIN;

DELETE FROM authz.usr_role_org_map WHERE role = 'odo-registration';
DELETE FROM authz.role_permission WHERE role = 'odo-registration';
DELETE FROM authz.role WHERE code = 'odo-registration';

UPDATE auth.usr
   SET status = 'inactive',
       updated_at = CURRENT_TIMESTAMP
 WHERE uuid = '5eed0000-0000-4000-a000-000000000002';

UPDATE auth.local_account
   SET password_hash = crypt(gen_random_uuid()::text || gen_random_uuid()::text,
                             gen_salt('bf', 10)),
       failed_login_attempts = 0,
       locked_until = NULL,
       updated_at = CURRENT_TIMESTAMP
 WHERE usr = (SELECT id FROM auth.usr
               WHERE uuid = '5eed0000-0000-4000-a000-000000000002');

COMMIT;
