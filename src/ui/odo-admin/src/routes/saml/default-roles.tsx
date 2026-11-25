import { useEffect, useState, type FormEvent } from "react"
import { useTranslation } from "react-i18next"
import { toast } from "sonner"

import { authzApi, type RoleRow } from "@/api/authz"
import { ApiRequestError } from "@/api/client"
import { describeError } from "@/api/errors"
import { samlApi, type DefaultRoleRow } from "@/api/saml"
import { Combobox } from "@/components/combobox"
import { FacetSection, type FacetEditing } from "@/components/facet-section"
import { StatusBadge } from "@/components/status-badge"
import { Button } from "@/components/ui/button"
import { Checkbox } from "@/components/ui/checkbox"
import {
  DialogClose,
  DialogFooter,
  DialogHeader,
  DialogTitle,
} from "@/components/ui/dialog"
import {
  Field,
  FieldDescription,
  FieldError,
  FieldGroup,
  FieldLabel,
} from "@/components/ui/field"
import { defaultRoleOptions } from "./default-role-options"

/**
 * Roles every SAML sign-in grants, whatever the user's attributes. Not
 * tied to an IdP, so they sit on the SAML overview rather than an IdP's
 * page.
 */
export function DefaultRoles({
  defaults,
  canWrite,
  onChanged,
}: {
  defaults: DefaultRoleRow[]
  canWrite: boolean
  onChanged: () => void
}) {
  const { t } = useTranslation("saml")
  return (
    <FacetSection
      title={t("defaultRoles.title")}
      description={t("defaultRoles.description")}
      newLabel={t("defaultRoles.new")}
      empty={t("defaultRoles.none")}
      rows={defaults}
      canWrite={canWrite}
      rowName="default role"
      columns={[
        {
          id: "role",
          header: t("defaultRoles.columns.role"),
          cell: (d) => (
            <div className="flex flex-col">
              <span>{d.role_label}</span>
              <span className="font-mono text-xs text-muted-foreground">
                {d.role}
              </span>
            </div>
          ),
        },
        {
          id: "status",
          header: t("defaultRoles.columns.status"),
          cell: (d) =>
            d.is_active ? (
              <StatusBadge tone="success">{t("active")}</StatusBadge>
            ) : (
              <StatusBadge tone="neutral">{t("inactive")}</StatusBadge>
            ),
        },
      ]}
      editLabel={(d) =>
        t("defaultRoles.editLabel", { role: d.role_label || d.role })
      }
      deleteLabel={(d) =>
        t("defaultRoles.deleteLabel", { role: d.role_label || d.role })
      }
      deleteTitle={t("defaultRoles.deleteTitle")}
      deleteBody={(d) =>
        t("defaultRoles.deleteBody", { role: d.role_label || d.role })
      }
      deletedMessage={(d) =>
        t("defaultRoles.deleted", { role: d.role_label || d.role })
      }
      onDelete={(d) => samlApi.deleteDefaultRole(d.id)}
      onChanged={onChanged}
      renderForm={(editing, done) => (
        <DefaultRoleForm editing={editing} defaults={defaults} onDone={done} />
      )}
    />
  )
}

function DefaultRoleForm({
  editing,
  defaults,
  onDone,
}: {
  editing: FacetEditing<DefaultRoleRow>
  defaults: DefaultRoleRow[]
  onDone: () => void
}) {
  const { t } = useTranslation(["saml", "common"])
  const existing = editing.mode === "edit" ? editing.row : null
  const [role, setRole] = useState(existing?.role ?? "")
  const [isActive, setIsActive] = useState(existing?.is_active ?? true)
  // Only a new default role picks one; an existing one keeps its role.
  const [roles, setRoles] = useState<RoleRow[] | "failed" | null>(null)
  const [roleError, setRoleError] = useState<string | null>(null)
  const [error, setError] = useState<string | null>(null)
  const [pending, setPending] = useState(false)

  useEffect(() => {
    if (existing) return
    let cancelled = false
    authzApi.listAllRoles().then(
      (rows) => !cancelled && setRoles(rows),
      (err) => {
        console.error("Failed to load roles", err)
        if (!cancelled) setRoles("failed")
      }
    )
    return () => {
      cancelled = true
    }
  }, [existing])

  const submit = async (e: FormEvent) => {
    e.preventDefault()
    setPending(true)
    setRoleError(null)
    setError(null)
    try {
      const saved = existing
        ? await samlApi.updateDefaultRole(existing.id, { is_active: isActive })
        : await samlApi.createDefaultRole({ role, is_active: isActive })
      toast.success(
        t("defaultRoles.saved", { role: saved.role_label || saved.role })
      )
      onDone()
    } catch (err) {
      if (
        err instanceof ApiRequestError &&
        err.code === "DEFAULT_ROLE_EXISTS"
      ) {
        setRoleError(t("common:errors.codes.DEFAULT_ROLE_EXISTS"))
      } else {
        setError(describeError(err))
      }
      setPending(false)
    }
  }

  return (
    <form onSubmit={submit} className="contents">
      <DialogHeader>
        <DialogTitle>
          {existing
            ? t("defaultRoles.editTitle")
            : t("defaultRoles.createTitle")}
        </DialogTitle>
      </DialogHeader>
      <FieldGroup>
        {existing ? (
          <Field>
            <FieldLabel>{t("defaultRoles.role")}</FieldLabel>
            <div className="flex flex-col">
              <span>{existing.role_label}</span>
              <span className="font-mono text-xs text-muted-foreground">
                {existing.role}
              </span>
            </div>
          </Field>
        ) : (
          <Field data-invalid={roleError !== null}>
            <FieldLabel htmlFor="default-role-role">
              {t("defaultRoles.role")}
            </FieldLabel>
            <Combobox
              id="default-role-role"
              options={
                Array.isArray(roles) ? defaultRoleOptions(roles, defaults) : []
              }
              value={role}
              onValueChange={setRole}
              disabled={!Array.isArray(roles)}
              placeholder={t("defaultRoles.rolePlaceholder")}
              searchPlaceholder={t("defaultRoles.roleSearch")}
            />
            {roles === "failed" && (
              <FieldError>{t("defaultRoles.rolesFailed")}</FieldError>
            )}
            {roleError && <FieldError>{roleError}</FieldError>}
          </Field>
        )}
        <Field orientation="horizontal">
          <Checkbox
            id="default-role-active"
            checked={isActive}
            onCheckedChange={(v) => setIsActive(v === true)}
          />
          <FieldLabel htmlFor="default-role-active" className="font-normal">
            {t("defaultRoles.isActive")}
          </FieldLabel>
        </Field>
        <FieldDescription>{t("defaultRoles.isActiveHint")}</FieldDescription>
        {error && <FieldError>{error}</FieldError>}
      </FieldGroup>
      <DialogFooter>
        <DialogClose asChild>
          <Button type="button" variant="outline">
            {t("common:actions.cancel")}
          </Button>
        </DialogClose>
        <Button type="submit" disabled={pending || !role}>
          {t("common:actions.save")}
        </Button>
      </DialogFooter>
    </form>
  )
}
