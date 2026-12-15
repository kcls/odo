-- Shared test org unit hierarchy.
-- Included via \i from individual test files (within their BEGIN/ROLLBACK).
--
-- Depth 0: Test Root (9000)
-- Depth 1: Test Region North (9001)
--           Test Region South (9002)
-- Depth 2: Test Branch North-A (9010) — child of Test Region North
--           Test Branch North-B (9011) — child of Test Region North
--           Test Branch South-A (9012) — child of Test Region South
--           Test Branch South-B (9013) — child of Test Region South
-- Depth 3: Test Dept North-A1 (9020)  — child of Test Branch North-A
--           Test Dept North-B1 (9021)  — child of Test Branch North-B
--           Test Dept South-A1 (9022)  — child of Test Branch South-A

-- A single live root is enforced by org.unit's unit_single_root partial index
-- (migration 091). Soft-delete any existing live root so this seed's detached
-- tree (rooted at 9000) is the sole live root; org.root() filters deleted_at,
-- so it now resolves to 9000. Everything rolls back at end of the test tx.
UPDATE org.unit SET deleted_at = now()
    WHERE parent IS NULL AND deleted_at IS NULL;

-- Unit types by the uuids 002_odo_seed pins (Root, Region, Branch,
-- Locker), not by id: the seed generates the ids. Nothing here depends on
-- what the types say, only that each unit has one.
INSERT INTO org.unit (id, label, code, parent, unit_type)
SELECT v.id, v.label, v.code, v.parent, t.id
  FROM (VALUES
    (9000, 'Test Root',             'TEST-ROOT',       NULL, '5eed0000-0000-4000-a000-000000000101'),

    (9001, 'Test Region North',     'TEST-NORTH',      9000, '5eed0000-0000-4000-a000-000000000102'),
    (9002, 'Test Region South',     'TEST-SOUTH',      9000, '5eed0000-0000-4000-a000-000000000102'),

    (9010, 'Test Branch North-A',   'TEST-BRANCH-NA',  9001, '5eed0000-0000-4000-a000-000000000103'),
    (9011, 'Test Branch North-B',   'TEST-BRANCH-NB',  9001, '5eed0000-0000-4000-a000-000000000103'),
    (9012, 'Test Branch South-A',   'TEST-BRANCH-SA',  9002, '5eed0000-0000-4000-a000-000000000103'),
    (9013, 'Test Branch South-B',   'TEST-BRANCH-SB',  9002, '5eed0000-0000-4000-a000-000000000103'),

    (9020, 'Test Dept North-A1',    'TEST-DEPT-NA1',   9010, '5eed0000-0000-4000-a000-000000000104'),
    (9021, 'Test Dept North-B1',    'TEST-DEPT-NB1',   9011, '5eed0000-0000-4000-a000-000000000104'),
    (9022, 'Test Dept South-A1',    'TEST-DEPT-SA1',   9012, '5eed0000-0000-4000-a000-000000000104')
  ) AS v (id, label, code, parent, type_uuid)
  JOIN org.unit_type t ON t.uuid = v.type_uuid::uuid
 ORDER BY v.id;
