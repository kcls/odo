import type { ComboboxOption } from "@/components/combobox"

/**
 * The roles a new default role can be: every role not already one (the
 * server allows a role at most once), by label.
 */
export function defaultRoleOptions(
  roles: readonly { code: string; label: string }[],
  defaults: readonly { role: string }[]
): ComboboxOption[] {
  const taken = new Set(defaults.map((d) => d.role))
  return roles
    .filter((r) => !taken.has(r.code))
    .map((r) => ({ value: r.code, label: r.label, detail: r.code }))
    .sort(
      (a, b) => a.label.localeCompare(b.label) || a.value.localeCompare(b.value)
    )
}
