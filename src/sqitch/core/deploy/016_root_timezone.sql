-- Deploy odo:016_root_timezone to pg
-- requires: 002_odo_seed

-- Give the root org unit the organisation's time zone, so applications
-- can take "today" and due dates from odo-org rather than each carrying
-- a setting of its own. 002_odo_seed created the root without one, and
-- the demo tree carries zones on its branches only.
--
-- The zone is a deploy-time variable, like the root's code and label,
-- and defaults to the demo tree's. An installation elsewhere sets it in
-- sqitch.conf under [core "variables"]:
--
--   root_timezone = America/Chicago
--
-- Only a root without a zone gets one: a zone already set (in odo-admin)
-- stays. A name PostgreSQL's IANA database lacks fails the deploy, since
-- applications parse it as one.
\if :{?root_timezone}
\else
  \set root_timezone America/Los_Angeles
\endif

BEGIN;

SET LOCAL odo.root_timezone = :'root_timezone';

DO $$
DECLARE
    tz text := current_setting('odo.root_timezone');
BEGIN
    IF NOT EXISTS (SELECT 1 FROM pg_timezone_names WHERE name = tz) THEN
        RAISE EXCEPTION 'root_timezone "%" is not an IANA time zone name', tz;
    END IF;
    UPDATE org.unit
       SET timezone = tz
     WHERE parent IS NULL
       AND deleted_at IS NULL
       AND COALESCE(timezone, '') = '';
END
$$;

COMMIT;
