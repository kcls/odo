-- Revert odo:016_root_timezone from pg
--
-- Leaves the root's zone in place. It may predate this change (set in
-- odo-admin), nothing before this change relies on its absence, and
-- clearing it would take the organisation's zone from the applications
-- that read it.

BEGIN;

COMMIT;
