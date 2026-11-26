-- Verify odo:016_root_timezone on pg
--
-- Structure only. The deploy sets the root's zone, but an operator can
-- change or clear it in odo-admin afterwards, so the value is not a
-- property of every install.

BEGIN;

SELECT timezone FROM org.unit WHERE FALSE;

ROLLBACK;
