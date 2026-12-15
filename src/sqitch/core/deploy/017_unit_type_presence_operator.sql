-- Deploy odo:017_unit_type_presence_operator to pg
-- requires: 002_odo_seed

-- Say what each org unit type is, so applications decide by that rather
-- than by a type's label:
--
--   presence  how a unit of the type exists:
--               building  a fixed place people go into: a whole building
--                         or a space within one
--               device    unattended self-service: lockers, kiosks,
--                         book drops
--               mobile    a vehicle or service that moves between stops
--               online    a service delivered remotely: web, chat, phone
--               grouping  a node in the tree with no presence of its own
--   operator  who runs the service: library or partner. Not who owns the
--             building; many library-run places are in someone else's.
--
-- These replace can_have_staff and can_have_patrons, which go. Nothing in
-- odo read them; the one application that did (Current) asks instead
-- whether a unit is a library service point -- presence building, mobile
-- or online, run by the library -- which gave the same answer as either
-- flag for every type 002 seeded. Any other application still reading
-- the flags has to move to the rule before this deploys.
--
-- Root and Region are groupings and the Locker a device; Branch keeps the
-- defaults. Types an installation created itself get the defaults too
-- (a library-run building) and can be changed in odo-admin.
--
-- Five more types are seeded beside 002's four:
--   Division        a grouping that is not geographic, under the root
--                   (Region stays geographic)
--   Administrative  library offices and support buildings the public
--                   does not visit
--   Mobile          bookmobiles and other services that travel
--   Online          services delivered remotely
--   Partner site    a place a partner runs, with the library's service
-- A type's parent is advisory: nothing requires a unit of the type to sit
-- under a unit of the parent type. Each is skipped where its uuid or an
-- active type with its label already exists, so an installation's own
-- type of the same name stays as it is.

BEGIN;

-- One ALTER, before any row changes: the foreign keys onto this table
-- are deferred, and ALTER TABLE refuses to run with their checks pending.
ALTER TABLE org.unit_type
    ADD COLUMN presence text NOT NULL DEFAULT 'building',
    ADD COLUMN operator text NOT NULL DEFAULT 'library',
    ADD CONSTRAINT unit_type_presence_check
        CHECK (presence IN ('building', 'device', 'mobile', 'online', 'grouping')),
    ADD CONSTRAINT unit_type_operator_check
        CHECK (operator IN ('library', 'partner')),
    DROP COLUMN can_have_staff,
    DROP COLUMN can_have_patrons;

COMMENT ON COLUMN org.unit_type.presence IS
    'How a unit of this type exists: building, device, mobile, online or grouping';
COMMENT ON COLUMN org.unit_type.operator IS
    'Who runs the service: library or partner';

UPDATE org.unit_type SET presence = 'grouping'
 WHERE uuid IN ('5eed0000-0000-4000-a000-000000000101',   -- Root
                '5eed0000-0000-4000-a000-000000000102');  -- Region
UPDATE org.unit_type SET presence = 'device'
 WHERE uuid = '5eed0000-0000-4000-a000-000000000104';     -- Locker

-- Division first: three of the others name it as their parent.
INSERT INTO org.unit_type (label, parent, presence, operator, uuid)
SELECT v.label, p.id, v.presence, v.operator, v.uuid
  FROM (VALUES
        ('Division', '5eed0000-0000-4000-a000-000000000101'::uuid,
         'grouping', 'library', '5eed0000-0000-4000-a000-000000000105'::uuid)
       ) AS v (label, parent_uuid, presence, operator, uuid)
  LEFT JOIN org.unit_type p ON p.uuid = v.parent_uuid
 WHERE NOT EXISTS (
        SELECT 1 FROM org.unit_type t
         WHERE t.uuid = v.uuid
            OR (t.label = v.label AND t.deleted_at IS NULL));

INSERT INTO org.unit_type (label, parent, presence, operator, uuid)
SELECT v.label, p.id, v.presence, v.operator, v.uuid
  FROM (VALUES
        ('Administrative', '5eed0000-0000-4000-a000-000000000105'::uuid,
         'building', 'library', '5eed0000-0000-4000-a000-000000000106'::uuid),
        ('Mobile', '5eed0000-0000-4000-a000-000000000105'::uuid,
         'mobile', 'library', '5eed0000-0000-4000-a000-000000000107'::uuid),
        ('Online', '5eed0000-0000-4000-a000-000000000105'::uuid,
         'online', 'library', '5eed0000-0000-4000-a000-000000000108'::uuid),
        ('Partner site', '5eed0000-0000-4000-a000-000000000102'::uuid,
         'building', 'partner', '5eed0000-0000-4000-a000-000000000109'::uuid)
       ) AS v (label, parent_uuid, presence, operator, uuid)
  LEFT JOIN org.unit_type p ON p.uuid = v.parent_uuid
 WHERE NOT EXISTS (
        SELECT 1 FROM org.unit_type t
         WHERE t.uuid = v.uuid
            OR (t.label = v.label AND t.deleted_at IS NULL));

COMMIT;
