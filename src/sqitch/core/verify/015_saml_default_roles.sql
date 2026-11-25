-- Verify odo:015_saml_default_roles on pg

-- Structure only: the table, and a sync function that reads it.

BEGIN;

SELECT id, role, is_active
  FROM authz.saml_default_role
 WHERE FALSE;

SELECT 1 / (position('authz.saml_default_role' IN
                     pg_get_functiondef('authz.sync_saml_auto_roles(integer)'::regprocedure)) > 0)::integer;

ROLLBACK;
