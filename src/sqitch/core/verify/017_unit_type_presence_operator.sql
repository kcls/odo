-- Verify odo:017_unit_type_presence_operator on pg
--
-- Structure only. The seeded types are skipped where an installation
-- already has a type of the same name, and an operator can change any
-- type's values in odo-admin, so neither is a property of every install.

BEGIN;

SELECT presence, operator FROM org.unit_type WHERE FALSE;

-- The flags these replace are gone.
SELECT 1/(CASE WHEN COUNT(*) = 0 THEN 1 ELSE 0 END)
  FROM information_schema.columns
 WHERE table_schema = 'org'
   AND table_name = 'unit_type'
   AND column_name IN ('can_have_staff', 'can_have_patrons');

ROLLBACK;
