import type { components } from "@/api/types/odo-org"
import type { UnitOperator, UnitPresence, UnitType } from "@/api/org"

type S = components["schemas"]

/** In the order the dialog offers them. */
export const PRESENCES: readonly UnitPresence[] = ["building", "device", "mobile", "online", "grouping"]
export const OPERATORS: readonly UnitOperator[] = ["library", "partner"]

export type UnitTypeForm = {
  label: string
  /** Null for no parent type. */
  parent: number | null
  presence: UnitPresence
  operator: UnitOperator
}

/** A new type starts as a library-run building, as the API's defaults have it. */
export function unitTypeForm(existing: UnitType | null): UnitTypeForm {
  return {
    label: existing?.label ?? "",
    parent: existing?.parent ?? null,
    presence: existing?.presence ?? "building",
    operator: existing?.operator ?? "library",
  }
}

export function createUnitTypeRequest(form: UnitTypeForm): S["CreateUnitTypeRequest"] {
  return { ...fields(form), parent: form.parent }
}

export function updateUnitTypeRequest(
  form: UnitTypeForm,
  existing: UnitType
): Omit<S["UpdateUnitTypeRequest"], "id"> {
  return {
    ...fields(form),
    // A null parent means "unchanged" to the API; removing one is its
    // own flag.
    ...(form.parent !== null ? { parent: form.parent } : { clear_parent: existing.parent != null }),
  }
}

function fields(form: UnitTypeForm) {
  return {
    label: form.label.trim(),
    presence: form.presence,
    operator: form.operator,
  }
}
