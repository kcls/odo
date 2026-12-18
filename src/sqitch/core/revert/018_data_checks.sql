-- Revert odo:018_data_checks from pg

BEGIN;

ALTER TABLE auth.saml_idp_attribute
    DROP CONSTRAINT saml_idp_attribute_normalizer_known;
ALTER TABLE asset.directory DROP CONSTRAINT directory_path_relative;
ALTER TABLE org.unit DROP CONSTRAINT unit_code_format;

COMMIT;
