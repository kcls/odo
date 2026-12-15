-- Deploy odo-demo:003_demo_unit_kinds to pg
-- requires: 001_demo_org_tree
-- requires: odo:017_unit_type_presence_operator

-- One unit of each kind odo:017 added, so applications deciding by a
-- type's presence and operator have each case to test against:
--
--   <root>
--   |-- East Region (ERG)
--   |-- West Region (WRG)
--   |   `-- Harbor Community Center (HCC)   Partner site
--   `-- Support Services (SUPP)             Division
--       |-- Operations Center (OPS)         Administrative
--       |-- Bookmobile (BKMB)               Mobile
--       `-- Online Services (ONLN)          Online
--
-- Types by the uuids odo:017 pins, units by the 02xx demo range. A
-- division sits at depth 1 beside the regions, as applications treat
-- depth 1 as the region.
\if :{?root_code}
\else
  \set root_code OLS
\endif

BEGIN;

INSERT INTO org.unit (label, code, parent, unit_type, timezone, uuid) VALUES
    ('Support Services', 'SUPP', (SELECT id FROM org.unit WHERE code = :'root_code'),
     (SELECT id FROM org.unit_type WHERE uuid = '5eed0000-0000-4000-a000-000000000105'),
     NULL, '5eed0000-0000-4000-a000-000000000209');
INSERT INTO org.unit (label, code, parent, unit_type, timezone, uuid) VALUES
    ('Operations Center', 'OPS', (SELECT id FROM org.unit WHERE code = 'SUPP'),
     (SELECT id FROM org.unit_type WHERE uuid = '5eed0000-0000-4000-a000-000000000106'),
     'America/Los_Angeles', '5eed0000-0000-4000-a000-00000000020a');
INSERT INTO org.unit (label, code, parent, unit_type, timezone, uuid) VALUES
    ('Bookmobile', 'BKMB', (SELECT id FROM org.unit WHERE code = 'SUPP'),
     (SELECT id FROM org.unit_type WHERE uuid = '5eed0000-0000-4000-a000-000000000107'),
     'America/Los_Angeles', '5eed0000-0000-4000-a000-00000000020b');
INSERT INTO org.unit (label, code, parent, unit_type, timezone, uuid) VALUES
    ('Online Services', 'ONLN', (SELECT id FROM org.unit WHERE code = 'SUPP'),
     (SELECT id FROM org.unit_type WHERE uuid = '5eed0000-0000-4000-a000-000000000108'),
     'America/Los_Angeles', '5eed0000-0000-4000-a000-00000000020c');
INSERT INTO org.unit (label, code, parent, unit_type, timezone, uuid) VALUES
    ('Harbor Community Center', 'HCC', (SELECT id FROM org.unit WHERE code = 'WRG'),
     (SELECT id FROM org.unit_type WHERE uuid = '5eed0000-0000-4000-a000-000000000109'),
     'America/Los_Angeles', '5eed0000-0000-4000-a000-00000000020d');

COMMIT;
