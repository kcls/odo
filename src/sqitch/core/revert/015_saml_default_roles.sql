-- Revert odo:015_saml_default_roles from pg

-- Restores authz.sync_saml_auto_roles() exactly as 001_odo_baseline
-- defines it, then drops the default roles. SAML-managed assignments that
-- only a default role called for stay until each user's next sign-in,
-- when the restored sync removes them.

BEGIN;

CREATE OR REPLACE FUNCTION authz.sync_saml_auto_roles(p_user_id integer) RETURNS void
    LANGUAGE plpgsql
    AS $$
BEGIN

    -- Add role assignments the user should have but doesn't yet.
    INSERT INTO authz.usr_role_org_map (usr, role, org_unit, is_managed_by_saml)
    SELECT DISTINCT p_user_id, arm.role, wl.org_unit, TRUE
    FROM auth.saml_usr_attr       sua
    JOIN authz.saml_attr_role_map arm ON arm.attr = sua.attr
                                     AND LOWER(arm.attr_value) = LOWER(sua.value)
                                     AND arm.is_active = TRUE
    JOIN auth.saml_usr_working_location wl ON wl.ident = sua.ident
    WHERE sua.ident = p_user_id
    ON CONFLICT (usr, role, org_unit, is_managed_by_saml) DO NOTHING;

    -- Remove stale SAML-managed assignments that no longer match
    -- any active mapping + working-location combination.
    DELETE FROM authz.usr_role_org_map m
    WHERE m.usr = p_user_id
      AND m.is_managed_by_saml = TRUE
      AND NOT EXISTS (
          SELECT 1
          FROM auth.saml_usr_attr       sua
          JOIN authz.saml_attr_role_map arm ON arm.attr = sua.attr
                                           AND LOWER(arm.attr_value) = LOWER(sua.value)
                                           AND arm.is_active = TRUE
          JOIN auth.saml_usr_working_location wl ON wl.ident = sua.ident
          WHERE sua.ident = p_user_id
            AND arm.role   = m.role
            AND wl.org_unit = m.org_unit
      );

END;
$$;

DROP TABLE authz.saml_default_role;

COMMIT;
