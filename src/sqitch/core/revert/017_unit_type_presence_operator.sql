-- Revert odo:017_unit_type_presence_operator from pg
--
-- Removes the five seeded types, brings back can_have_staff and
-- can_have_patrons, then drops presence and operator. A type still in use
-- by a unit, or named as another type's parent, stops the revert with a
-- foreign key error: re-type those units (or re-parent those types) first.
--
-- The flags' old values are gone, so both are set from the library
-- service point rule (presence building, mobile or online, run by the
-- library). That restores 002's seeded values exactly, and the answer
-- Current took from either flag; a type an operator had set otherwise
-- by hand comes back with the rule's answer.

BEGIN;

-- The seeded rows were never anyone's data but this change's, so this is
-- the deliberate hard delete the trigger allows.
SET LOCAL app.allow_hard_delete = 'on';

-- The foreign keys onto org.unit_type are deferred, and ALTER TABLE
-- refuses to run with their checks still pending: run each at once.
SET CONSTRAINTS ALL IMMEDIATE;

DELETE FROM org.unit_type
 WHERE uuid IN ('5eed0000-0000-4000-a000-000000000106',   -- Administrative
                '5eed0000-0000-4000-a000-000000000107',   -- Mobile
                '5eed0000-0000-4000-a000-000000000108',   -- Online
                '5eed0000-0000-4000-a000-000000000109');  -- Partner site
DELETE FROM org.unit_type
 WHERE uuid = '5eed0000-0000-4000-a000-000000000105';     -- Division

ALTER TABLE org.unit_type
    ADD COLUMN IF NOT EXISTS can_have_staff boolean DEFAULT true NOT NULL,
    ADD COLUMN IF NOT EXISTS can_have_patrons boolean DEFAULT true NOT NULL;

UPDATE org.unit_type
   SET can_have_staff = rule.is_service_point,
       can_have_patrons = rule.is_service_point
  FROM (SELECT id,
               presence IN ('building', 'mobile', 'online')
                   AND operator = 'library' AS is_service_point
          FROM org.unit_type) AS rule
 WHERE rule.id = org.unit_type.id;

ALTER TABLE org.unit_type
    DROP CONSTRAINT IF EXISTS unit_type_presence_check,
    DROP CONSTRAINT IF EXISTS unit_type_operator_check,
    DROP COLUMN IF EXISTS presence,
    DROP COLUMN IF EXISTS operator;

COMMIT;
