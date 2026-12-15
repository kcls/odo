import { describe, expect, it } from "vitest"

import type { UnitType } from "@/api/org"
import { createUnitTypeRequest, unitTypeForm, updateUnitTypeRequest } from "./unit-type-request"

const locker: UnitType = {
  id: 4,
  label: "Locker",
  parent: 3,
  parent_label: "Branch",
  presence: "device",
  operator: "library",
  unit_count: 7,
}

describe("unitTypeForm", () => {
  it("starts a new type as a library-run building", () => {
    expect(unitTypeForm(null)).toEqual({ label: "", parent: null, presence: "building", operator: "library" })
  })

  it("starts from an existing type's values", () => {
    expect(unitTypeForm(locker)).toEqual({ label: "Locker", parent: 3, presence: "device", operator: "library" })
  })
})

describe("createUnitTypeRequest", () => {
  it("sends the trimmed label, the parent, presence and operator", () => {
    expect(createUnitTypeRequest({ ...unitTypeForm(null), label: " Partner site ", operator: "partner" })).toEqual({
      label: "Partner site",
      parent: null,
      presence: "building",
      operator: "partner",
    })
  })
})

describe("updateUnitTypeRequest", () => {
  it("keeps a parent", () => {
    expect(updateUnitTypeRequest({ ...unitTypeForm(locker), operator: "partner" }, locker)).toEqual({
      label: "Locker",
      parent: 3,
      presence: "device",
      operator: "partner",
    })
  })

  it("clears a parent only when the type had one", () => {
    expect(updateUnitTypeRequest({ ...unitTypeForm(locker), parent: null }, locker)).toMatchObject({
      clear_parent: true,
    })
    const root = { ...locker, parent: null, parent_label: null }
    expect(updateUnitTypeRequest(unitTypeForm(root), root)).toMatchObject({ clear_parent: false })
  })
})
