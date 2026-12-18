-- Verify odo:018_data_checks on pg
--
-- Structure only: the three constraints exist.

BEGIN;

SELECT 1 / (count(*) = 3)::int
  FROM pg_constraint
 WHERE (conrelid, conname) IN (
        ('org.unit'::regclass, 'unit_code_format'),
        ('asset.directory'::regclass, 'directory_path_relative'),
        ('auth.saml_idp_attribute'::regclass, 'saml_idp_attribute_normalizer_known'));

ROLLBACK;
