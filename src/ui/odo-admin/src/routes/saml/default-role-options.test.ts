import { describe, expect, it } from "vitest"

import { defaultRoleOptions } from "./default-role-options"

const roles = [
  { code: "ideal-user", label: "IdeaL User" },
  { code: "attendance-user", label: "Attendance User" },
  { code: "incident-staff", label: "Incident Staff" },
]

describe("defaultRoleOptions", () => {
  it("offers every role, by label, when none is a default yet", () => {
    expect(defaultRoleOptions(roles, []).map((o) => o.value)).toEqual([
      "attendance-user",
      "ideal-user",
      "incident-staff",
    ])
  })

  it("leaves out roles that are already defaults, active or not", () => {
    const options = defaultRoleOptions(roles, [
      { role: "ideal-user" },
      { role: "incident-staff" },
    ])
    expect(options).toEqual([
      {
        value: "attendance-user",
        label: "Attendance User",
        detail: "attendance-user",
      },
    ])
  })

  it("orders roles with the same label by code", () => {
    const options = defaultRoleOptions(
      [
        { code: "b", label: "Same" },
        { code: "a", label: "Same" },
      ],
      []
    )
    expect(options.map((o) => o.value)).toEqual(["a", "b"])
  })
})
