-- Deploy odo:018_data_checks to pg
-- requires: 001_odo_baseline
--
-- Three rules the admin API checks on create, now enforced by the
-- database as well, so rows written in SQL (an app's or a site's sqitch
-- project) meet them too. The API keeps its own checks for their
-- clearer error messages; keep each pair in step.
--
--   org.unit.code       odo-service clean_code: 1-100 bytes, no
--                       whitespace.
--   asset.directory     odo-asset clean_path: relative, at most 200
--   .path               bytes, no whitespace, no empty, '.' or '..'
--                       segment. odo-asset joins it onto the storage
--                       root unchecked, so a leading '/' or a '..'
--                       would reach outside it.
--   auth.saml_idp_      odo-auth NORMALIZERS: NULL or a name
--   attribute           auth.normalize_saml_attr_value() understands.
--   .normalizer         That function passes an unknown name through
--                       as no normalization, which breaks location and
--                       role matching without an error.
--
-- Lengths are octet_length to match the API, which counts bytes.
--
-- A row already breaking a rule fails the deploy, naming it, rather than
-- leaving a constraint the table does not meet.

BEGIN;

DO $$
DECLARE
    offenders text;
BEGIN
    SELECT string_agg(format('%s %L', tbl, value), E'\n  ')
      INTO offenders
      FROM (
        SELECT 'org.unit code' AS tbl, code AS value FROM org.unit
         WHERE NOT (octet_length(code) BETWEEN 1 AND 100
                    AND code !~ '[[:space:]]')
        UNION ALL
        SELECT 'asset.directory path', path FROM asset.directory
         WHERE NOT (octet_length(path) BETWEEN 1 AND 200
                    AND path !~ '[[:space:]]'
                    AND ('/' || path || '/') !~ '/(\.\.?)?/')
        UNION ALL
        SELECT 'auth.saml_idp_attribute normalizer', normalizer
          FROM auth.saml_idp_attribute
         WHERE normalizer NOT IN ('split_slash_first', 'split_slash_last')
      ) bad;
    IF offenders IS NOT NULL THEN
        RAISE EXCEPTION E'Rows break the rules 018_data_checks adds; fix them first:\n  %', offenders;
    END IF;
END
$$;

ALTER TABLE org.unit
    ADD CONSTRAINT unit_code_format
    CHECK (octet_length(code) BETWEEN 1 AND 100 AND code !~ '[[:space:]]');

-- Wrapped in '/' so one pattern catches a leading or trailing '/' (an
-- empty first or last segment) along with '//', '/./' and '/../'.
ALTER TABLE asset.directory
    ADD CONSTRAINT directory_path_relative
    CHECK (octet_length(path) BETWEEN 1 AND 200
           AND path !~ '[[:space:]]'
           AND ('/' || path || '/') !~ '/(\.\.?)?/');

-- Add a name here and to odo-auth's NORMALIZERS together with its case
-- in auth.normalize_saml_attr_value().
ALTER TABLE auth.saml_idp_attribute
    ADD CONSTRAINT saml_idp_attribute_normalizer_known
    CHECK (normalizer IN ('split_slash_first', 'split_slash_last'));

COMMIT;
