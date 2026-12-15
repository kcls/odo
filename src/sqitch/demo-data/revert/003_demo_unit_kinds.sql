-- Revert odo-demo:003_demo_unit_kinds from pg
--
-- Deepest first, by the pinned demo uuids, with the transaction-local
-- opt-out from org.unit's hard-delete guard: as in 001's revert, these
-- rows were only ever this change's.

BEGIN;

SET LOCAL app.allow_hard_delete = 'on';

DELETE FROM org.unit WHERE uuid IN (
    '5eed0000-0000-4000-a000-00000000020a',  -- Operations Center
    '5eed0000-0000-4000-a000-00000000020b',  -- Bookmobile
    '5eed0000-0000-4000-a000-00000000020c',  -- Online Services
    '5eed0000-0000-4000-a000-00000000020d'   -- Harbor Community Center
);
DELETE FROM org.unit
 WHERE uuid = '5eed0000-0000-4000-a000-000000000209';  -- Support Services

COMMIT;
