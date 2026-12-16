import { useState, type FormEvent } from "react"
import { useTranslation } from "react-i18next"
import { toast } from "sonner"

import { ApiRequestError } from "@/api/client"
import { describeError } from "@/api/errors"
import { orgAdminApi, type UnitOperator, type UnitPresence, type UnitType } from "@/api/org"
import { Button } from "@/components/ui/button"
import {
  Dialog,
  DialogClose,
  DialogContent,
  DialogFooter,
  DialogHeader,
  DialogTitle,
} from "@/components/ui/dialog"
import { Field, FieldDescription, FieldError, FieldGroup, FieldLabel } from "@/components/ui/field"
import { Input } from "@/components/ui/input"
import { Select, SelectContent, SelectItem, SelectTrigger, SelectValue } from "@/components/ui/select"
import {
  OPERATORS,
  PRESENCES,
  createUnitTypeRequest,
  unitTypeForm,
  updateUnitTypeRequest,
  type UnitTypeForm as Form,
} from "./unit-type-request"

export type Editing = { mode: "create" } | { mode: "edit"; unitType: UnitType }

/** Select can't hold an empty value, so "no parent" gets a sentinel. */
const NO_PARENT = "none"

export function UnitTypeDialog({
  editing,
  unitTypes,
  library,
  onOpenChange,
  onSaved,
}: {
  editing: Editing | null
  unitTypes: UnitType[]
  /** The root unit's label, naming the library as an operator. */
  library: string
  onOpenChange: (open: boolean) => void
  onSaved: () => void
}) {
  return (
    <Dialog open={editing !== null} onOpenChange={onOpenChange}>
      <DialogContent className="sm:max-w-lg">
        {editing && (
          <UnitTypeForm
            editing={editing}
            unitTypes={unitTypes}
            library={library}
            onDone={() => {
              onOpenChange(false)
              onSaved()
            }}
          />
        )}
      </DialogContent>
    </Dialog>
  )
}

function UnitTypeForm({
  editing,
  unitTypes,
  library,
  onDone,
}: {
  editing: Editing
  unitTypes: UnitType[]
  library: string
  onDone: () => void
}) {
  const { t } = useTranslation(["unitTypes", "common"])
  const existing = editing.mode === "edit" ? editing.unitType : null
  const [form, setForm] = useState<Form>(() => unitTypeForm(existing))
  const set = <K extends keyof Form>(key: K) => (value: Form[K]) => setForm((f) => ({ ...f, [key]: value }))
  const [labelError, setLabelError] = useState<string | null>(null)
  const [error, setError] = useState<string | null>(null)
  const [pending, setPending] = useState(false)

  // A type can't be its own parent; deeper cycles are refused server-side.
  const parentOptions = unitTypes.filter((u) => u.id !== existing?.id)

  const submit = async (e: FormEvent) => {
    e.preventDefault()
    setPending(true)
    setLabelError(null)
    setError(null)
    try {
      const saved = existing
        ? await orgAdminApi.updateUnitType(existing.id, updateUnitTypeRequest(form, existing))
        : await orgAdminApi.createUnitType(createUnitTypeRequest(form))
      toast.success(t(existing ? "dialog.updated" : "dialog.created", { label: saved.label }))
      onDone()
    } catch (err) {
      if (err instanceof ApiRequestError && err.code === "TYPE_LABEL_TAKEN") {
        setLabelError(t("common:errors.codes.TYPE_LABEL_TAKEN"))
      } else {
        setError(describeError(err))
      }
      setPending(false)
    }
  }

  return (
    <form onSubmit={submit} className="contents">
      <DialogHeader>
        <DialogTitle>{existing ? t("dialog.editTitle") : t("dialog.createTitle")}</DialogTitle>
      </DialogHeader>
      <FieldGroup>
        <Field data-invalid={labelError !== null}>
          <FieldLabel htmlFor="unit-type-label">{t("dialog.label")}</FieldLabel>
          <Input
            id="unit-type-label"
            required
            autoFocus
            value={form.label}
            aria-invalid={labelError !== null}
            onChange={(e) => set("label")(e.target.value)}
          />
          {labelError && <FieldError>{labelError}</FieldError>}
        </Field>
        <Field>
          <FieldLabel htmlFor="unit-type-parent">{t("dialog.parent")}</FieldLabel>
          <Select
            value={form.parent === null ? NO_PARENT : String(form.parent)}
            onValueChange={(v) => set("parent")(v === NO_PARENT ? null : Number(v))}
          >
            <SelectTrigger id="unit-type-parent" className="w-full" aria-describedby="unit-type-parent-hint">
              <SelectValue />
            </SelectTrigger>
            <SelectContent>
              <SelectItem value={NO_PARENT}>{t("dialog.noParent")}</SelectItem>
              {parentOptions.map((u) => (
                <SelectItem key={u.id} value={String(u.id)}>
                  {u.label}
                </SelectItem>
              ))}
            </SelectContent>
          </Select>
          <FieldDescription id="unit-type-parent-hint">{t("dialog.parentHint")}</FieldDescription>
        </Field>
        <Field>
          <FieldLabel htmlFor="unit-type-presence">{t("dialog.presence")}</FieldLabel>
          <Select value={form.presence} onValueChange={(v) => set("presence")(v as UnitPresence)}>
            <SelectTrigger id="unit-type-presence" className="w-full" aria-describedby="unit-type-presence-hint">
              <SelectValue />
            </SelectTrigger>
            <SelectContent>
              {PRESENCES.map((p) => (
                <SelectItem key={p} value={p}>
                  {t(`presence.${p}`)}
                </SelectItem>
              ))}
            </SelectContent>
          </Select>
          <FieldDescription id="unit-type-presence-hint">{t(`presenceHint.${form.presence}`)}</FieldDescription>
        </Field>
        <Field>
          <FieldLabel htmlFor="unit-type-operator">{t("dialog.operator")}</FieldLabel>
          <Select value={form.operator} onValueChange={(v) => set("operator")(v as UnitOperator)}>
            <SelectTrigger id="unit-type-operator" className="w-full" aria-describedby="unit-type-operator-hint">
              <SelectValue />
            </SelectTrigger>
            <SelectContent>
              {OPERATORS.map((o) => (
                <SelectItem key={o} value={o}>
                  {t(`operator.${o}`, { library })}
                </SelectItem>
              ))}
            </SelectContent>
          </Select>
          <FieldDescription id="unit-type-operator-hint">{t("dialog.operatorHint")}</FieldDescription>
        </Field>
        {error && <FieldError>{error}</FieldError>}
      </FieldGroup>
      <DialogFooter>
        <DialogClose asChild>
          <Button type="button" variant="outline">
            {t("common:actions.cancel")}
          </Button>
        </DialogClose>
        <Button type="submit" disabled={pending || !form.label.trim()}>
          {t("common:actions.save")}
        </Button>
      </DialogFooter>
    </form>
  )
}
