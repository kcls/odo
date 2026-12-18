-- Tests for 018_data_checks: the code, asset path and SAML normalizer
-- rules the admin API checks, enforced by the database for rows written
-- in SQL.

BEGIN;

SELECT plan(22);

-- =============================================================================
-- Seed data
-- =============================================================================

-- Test Root (9000) and its subtree
\i seed/org_unit_data.sql

INSERT INTO auth.saml_idp_config (id, entity_id, sso_url, name) VALUES
    (8200, 'urn:test:saml:idp:8200', 'https://test-idp/sso', 'Data Check IDP');

-- Each case inserts one row under Test Branch North-A (9010) with the
-- given code.
CREATE FUNCTION pg_temp.unit_with_code(code text) RETURNS void AS $$
    INSERT INTO org.unit (label, code, parent, unit_type)
    SELECT 'Data check ' || md5(code), code, 9010,
           (SELECT id FROM org.unit_type
             WHERE uuid = '5eed0000-0000-4000-a000-000000000103')
$$ LANGUAGE sql;

CREATE FUNCTION pg_temp.directory(path text) RETURNS void AS $$
    INSERT INTO asset.directory (path, read_perm, write_perm)
    VALUES (path, 'odo.asset.directory.read', 'odo.asset.directory.write')
$$ LANGUAGE sql;

CREATE FUNCTION pg_temp.attribute(normalizer text) RETURNS void AS $$
    INSERT INTO auth.saml_idp_attribute (idp, key, label, normalizer)
    VALUES (8200, 'attr-' || COALESCE(normalizer, 'none'), 'Attr', normalizer)
$$ LANGUAGE sql;

-- =============================================================================
-- A. org.unit.code: 1-100 bytes, no whitespace
-- =============================================================================

SELECT lives_ok($$SELECT pg_temp.unit_with_code('DC-OK_1')$$,
    'A.1 A plain code is accepted');
SELECT lives_ok($$SELECT pg_temp.unit_with_code(repeat('X', 100))$$,
    'A.2 A 100-byte code is accepted');
SELECT throws_ok($$SELECT pg_temp.unit_with_code(repeat('Y', 101))$$,
    '23514', NULL, 'A.3 A 101-byte code is refused');
SELECT throws_ok($$SELECT pg_temp.unit_with_code('')$$,
    '23514', NULL, 'A.4 An empty code is refused');
SELECT throws_ok($$SELECT pg_temp.unit_with_code('DC BAD')$$,
    '23514', NULL, 'A.5 A code with a space is refused');
SELECT throws_ok($$SELECT pg_temp.unit_with_code(E'DCBAD\t')$$,
    '23514', NULL, 'A.6 A code with a tab is refused');

-- =============================================================================
-- B. asset.directory.path: relative, at most 200 bytes, no whitespace,
--    no empty, '.' or '..' segment
-- =============================================================================

SELECT lives_ok($$SELECT pg_temp.directory('dc-test')$$,
    'B.1 A single segment is accepted');
SELECT lives_ok($$SELECT pg_temp.directory('dc-test/photos.2026/a..b')$$,
    'B.2 Nested segments, dots inside a name, are accepted');
SELECT lives_ok($$SELECT pg_temp.directory('dc/' || repeat('p', 197))$$,
    'B.3 A 200-byte path is accepted');
SELECT throws_ok($$SELECT pg_temp.directory('dc/' || repeat('q', 198))$$,
    '23514', NULL, 'B.4 A 201-byte path is refused');
SELECT throws_ok($$SELECT pg_temp.directory('/dc-abs')$$,
    '23514', NULL, 'B.5 A leading / is refused');
SELECT throws_ok($$SELECT pg_temp.directory('dc-trail/')$$,
    '23514', NULL, 'B.6 A trailing / is refused');
SELECT throws_ok($$SELECT pg_temp.directory('dc//double')$$,
    '23514', NULL, 'B.7 An empty segment is refused');
SELECT throws_ok($$SELECT pg_temp.directory('dc/../escape')$$,
    '23514', NULL, 'B.8 A .. segment is refused');
SELECT throws_ok($$SELECT pg_temp.directory('..')$$,
    '23514', NULL, 'B.9 A path that is only .. is refused');
SELECT throws_ok($$SELECT pg_temp.directory('dc/./here')$$,
    '23514', NULL, 'B.10 A . segment is refused');
SELECT throws_ok($$SELECT pg_temp.directory('dc space')$$,
    '23514', NULL, 'B.11 Whitespace is refused');
SELECT throws_ok($$SELECT pg_temp.directory('')$$,
    '23514', NULL, 'B.12 An empty path is refused');

-- =============================================================================
-- C. auth.saml_idp_attribute.normalizer: NULL or a known name
-- =============================================================================

SELECT lives_ok($$SELECT pg_temp.attribute(NULL)$$,
    'C.1 No normalizer is accepted');
SELECT lives_ok($$SELECT pg_temp.attribute('split_slash_first')$$,
    'C.2 split_slash_first is accepted');
SELECT lives_ok($$SELECT pg_temp.attribute('split_slash_last')$$,
    'C.3 split_slash_last is accepted');
SELECT throws_ok($$SELECT pg_temp.attribute('split_slash_frist')$$,
    '23514', NULL, 'C.4 An unknown normalizer is refused');

SELECT * FROM finish();

ROLLBACK;
