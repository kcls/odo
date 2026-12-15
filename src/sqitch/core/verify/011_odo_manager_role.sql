-- Verify odo:011_odo_manager_role on pg
--
-- Structure only. 014_odo_viewer_notify_admin moves every odo-manager
-- holder to its two successors and deletes the role, so an install past
-- 014 never has it: a check for the role and its grants failed there on
-- every run, costing `sqitch verify` as a gate. 014's verify checks the
-- successors instead.

BEGIN;

SELECT code, description, label FROM authz.role WHERE FALSE;
SELECT role, perm, min_depth FROM authz.role_permission WHERE FALSE;

ROLLBACK;
