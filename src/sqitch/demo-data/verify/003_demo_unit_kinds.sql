-- Verify odo-demo:003_demo_unit_kinds on pg
--
-- Checks each unit's type by uuid, not what the type says: an operator
-- can change a type's presence or operator in odo-admin.

BEGIN;

DO $$
BEGIN
    IF (SELECT COUNT(*) FROM org.unit u
          JOIN org.unit p ON p.id = u.parent
          JOIN org.unit_type t ON t.id = u.unit_type
         WHERE u.deleted_at IS NULL
           AND (u.code, p.code, t.uuid::text) IN (
                ('OPS',  'SUPP', '5eed0000-0000-4000-a000-000000000106'),
                ('BKMB', 'SUPP', '5eed0000-0000-4000-a000-000000000107'),
                ('ONLN', 'SUPP', '5eed0000-0000-4000-a000-000000000108'),
                ('HCC',  'WRG',  '5eed0000-0000-4000-a000-000000000109'))) <> 4 THEN
        RAISE EXCEPTION 'demo tree no longer has one unit of each type odo:017 added';
    END IF;

    -- The division hangs off the root, whatever it is called.
    IF NOT EXISTS (
        SELECT 1 FROM org.unit u
          JOIN org.unit_type t ON t.id = u.unit_type
         WHERE u.code = 'SUPP'
           AND t.uuid = '5eed0000-0000-4000-a000-000000000105'
           AND u.parent = (SELECT id FROM org.root())
    ) THEN
        RAISE EXCEPTION 'demo division is missing or not parented to the root';
    END IF;
END $$;

ROLLBACK;
