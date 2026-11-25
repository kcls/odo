//! Admin CRUD for authz.saml_default_role: roles every user signing in
//! through SAML holds, alongside the attribute-to-role mappings
//! (saml_attr_admin). authz.sync_saml_auto_roles() grants them on each
//! SAML sign-in, at the user's SAML working locations; nothing here grants
//! or revokes anyone's roles directly. Like the mappings, reads require
//! `odo.auth.saml.read` and writes `odo.auth.saml.write`.

use axum::Json;
use axum::extract::State;
use odo_client::error::{ApiResult, LocalError};
use odo_entity::authz::{role, saml_default_role};
use odo_service::admin::{
    Page, Paginated, Sort, clean_required, contains_ci, map_unique_violation,
};
use sea_orm::prelude::*;
use sea_orm::{Condition, Order, QueryOrder, QuerySelect, Set};
use serde::{Deserialize, Serialize};
use std::collections::HashMap;
use std::sync::Arc;
use utoipa::ToSchema;

use crate::AppState;
use crate::authz_admin::require_perm;
use crate::saml_attr_admin::SamlAttrSuccessResponse;

const READ_PERM: &str = "odo.auth.saml.read";
const WRITE_PERM: &str = "odo.auth.saml.write";

// ===========================================================================
// Types
// ===========================================================================

#[derive(Debug, Serialize, ToSchema)]
pub struct DefaultRoleRow {
    pub id: i32,
    pub role: String,
    pub role_label: String,
    pub is_active: bool,
}

odo_service::page_type!(
    DefaultRolePage,
    DefaultRoleRow,
    "One page of SAML default roles."
);

#[derive(Deserialize, ToSchema)]
pub struct ListDefaultRolesRequest {
    /// Case-insensitive substring match on the role's code or label.
    #[serde(default)]
    search: Option<String>,
    /// Restrict to active (true) or inactive (false) default roles.
    #[serde(default)]
    is_active: Option<bool>,
    #[serde(flatten)]
    page: Page,
    #[serde(flatten)]
    sort: Sort,
}

#[derive(Deserialize, ToSchema)]
pub struct CreateDefaultRoleRequest {
    role: String,
    /// Defaults to true.
    #[serde(default)]
    is_active: Option<bool>,
}

#[derive(Deserialize, ToSchema)]
pub struct UpdateDefaultRoleRequest {
    id: i32,
    #[serde(default)]
    is_active: Option<bool>,
}

#[derive(Deserialize, ToSchema)]
pub struct DefaultRoleIdRequest {
    id: i32,
}

// ===========================================================================
// Handlers
// ===========================================================================

#[utoipa::path(
    post,
    path = "/api/v1/odo/auth/saml/admin/default-role/list",
    request_body = ListDefaultRolesRequest,
    responses((status = 200, body = DefaultRolePage, description = "Filtered SAML default roles")),
    security(("bearer" = [])),
    tag = "saml-admin"
)]
pub async fn list_default_roles(
    State(state): State<Arc<AppState>>,
    Json(params): Json<ListDefaultRolesRequest>,
) -> ApiResult<Json<DefaultRolePage>> {
    require_perm(&state, READ_PERM, None).await?;

    let mut condition = Condition::all();

    // The label lives on the role, so a search resolves the matching role
    // codes first. None matching means no rows.
    if let Some(needle) = params
        .search
        .as_deref()
        .map(str::trim)
        .filter(|s| !s.is_empty())
    {
        let codes: Vec<String> = role::Entity::find()
            .filter(
                Condition::any()
                    .add(contains_ci(role::Column::Code, needle))
                    .add(contains_ci(role::Column::Label, needle)),
            )
            .all(&state.db)
            .await?
            .into_iter()
            .map(|r| r.code)
            .collect();
        if codes.is_empty() {
            return Ok(Json(Paginated::new(vec![], 0).into()));
        }
        condition = condition.add(saml_default_role::Column::Role.is_in(codes));
    }
    if let Some(is_active) = params.is_active {
        condition = condition.add(saml_default_role::Column::IsActive.eq(is_active));
    }

    let total = saml_default_role::Entity::find()
        .filter(condition.clone())
        .count(&state.db)
        .await? as i64;

    // role_label is decorated post-query, so only the row's own columns sort.
    let (sort_col, sort_ord) = params.sort.resolve(
        &[
            ("role", saml_default_role::Column::Role),
            ("active", saml_default_role::Column::IsActive),
        ],
        (saml_default_role::Column::Role, Order::Asc),
    );

    let rows = saml_default_role::Entity::find()
        .filter(condition)
        .order_by(sort_col, sort_ord)
        .order_by_asc(saml_default_role::Column::Id)
        .limit(params.page.limit())
        .offset(params.page.offset())
        .all(&state.db)
        .await?;

    let rows = decorate(&state.db, rows).await?;
    Ok(Json(Paginated::new(rows, total).into()))
}

#[utoipa::path(
    post,
    path = "/api/v1/odo/auth/saml/admin/default-role/create",
    request_body = CreateDefaultRoleRequest,
    responses((status = 200, body = DefaultRoleRow, description = "Newly-created SAML default role")),
    security(("bearer" = [])),
    tag = "saml-admin"
)]
pub async fn create_default_role(
    State(state): State<Arc<AppState>>,
    Json(params): Json<CreateDefaultRoleRequest>,
) -> ApiResult<Json<DefaultRoleRow>> {
    require_perm(&state, WRITE_PERM, None).await?;

    let role_code = clean_required(&params.role, "role")?;
    role::Entity::find_by_id(&role_code)
        .one(&state.db)
        .await?
        .ok_or_else(|| LocalError::not_found(format!("role {role_code}")))?;

    tracing::info!(role = %role_code, "CreateSamlDefaultRole");

    let mut model = saml_default_role::ActiveModel {
        role: Set(role_code),
        ..Default::default()
    };
    if let Some(is_active) = params.is_active {
        model.is_active = Set(is_active);
    }

    let inserted = model
        .insert(&state.db)
        .await
        .map_err(map_default_role_exists)?;

    let rows = decorate(&state.db, vec![inserted]).await?;
    Ok(Json(rows.into_iter().next().expect("row decorated")))
}

#[utoipa::path(
    post,
    path = "/api/v1/odo/auth/saml/admin/default-role/update",
    request_body = UpdateDefaultRoleRequest,
    responses((status = 200, body = DefaultRoleRow, description = "Updated SAML default role")),
    security(("bearer" = [])),
    tag = "saml-admin"
)]
pub async fn update_default_role(
    State(state): State<Arc<AppState>>,
    Json(params): Json<UpdateDefaultRoleRequest>,
) -> ApiResult<Json<DefaultRoleRow>> {
    require_perm(&state, WRITE_PERM, None).await?;

    let existing = saml_default_role::Entity::find_by_id(params.id)
        .one(&state.db)
        .await?
        .ok_or_else(|| LocalError::not_found(format!("SAML default role {}", params.id)))?;

    tracing::info!(id = params.id, is_active = ?params.is_active, "UpdateSamlDefaultRole");

    let mut model = saml_default_role::ActiveModel::from(existing);
    if let Some(is_active) = params.is_active {
        model.is_active = Set(is_active);
    }
    let updated = model.update(&state.db).await?;

    let rows = decorate(&state.db, vec![updated]).await?;
    Ok(Json(rows.into_iter().next().expect("row decorated")))
}

#[utoipa::path(
    post,
    path = "/api/v1/odo/auth/saml/admin/default-role/delete",
    request_body = DefaultRoleIdRequest,
    responses((status = 200, body = SamlAttrSuccessResponse, description = "SAML default role deleted")),
    security(("bearer" = [])),
    tag = "saml-admin"
)]
pub async fn delete_default_role(
    State(state): State<Arc<AppState>>,
    Json(params): Json<DefaultRoleIdRequest>,
) -> ApiResult<Json<SamlAttrSuccessResponse>> {
    require_perm(&state, WRITE_PERM, None).await?;

    tracing::info!(id = params.id, "DeleteSamlDefaultRole");

    let result = saml_default_role::Entity::delete_by_id(params.id)
        .exec(&state.db)
        .await?;
    if result.rows_affected == 0 {
        return Err(LocalError::not_found(format!("SAML default role {}", params.id)).into());
    }

    Ok(Json(SamlAttrSuccessResponse { success: true }))
}

// ===========================================================================
// Helpers
// ===========================================================================

/// Attach each role's label to raw rows.
async fn decorate(
    db: &DatabaseConnection,
    rows: Vec<saml_default_role::Model>,
) -> Result<Vec<DefaultRoleRow>, LocalError> {
    if rows.is_empty() {
        return Ok(vec![]);
    }
    let codes: Vec<String> = rows.iter().map(|r| r.role.clone()).collect();
    let labels: HashMap<String, String> = role::Entity::find()
        .filter(role::Column::Code.is_in(codes))
        .all(db)
        .await?
        .into_iter()
        .map(|r| (r.code, r.label))
        .collect();
    Ok(rows.into_iter().map(|r| to_row(r, &labels)).collect())
}

fn to_row(r: saml_default_role::Model, labels: &HashMap<String, String>) -> DefaultRoleRow {
    DefaultRoleRow {
        role_label: labels.get(&r.role).cloned().unwrap_or_default(),
        id: r.id,
        role: r.role,
        is_active: r.is_active,
    }
}

fn map_default_role_exists(e: DbErr) -> LocalError {
    map_unique_violation(
        e,
        "DEFAULT_ROLE_EXISTS",
        Some("role"),
        "This role is already a SAML default role.",
    )
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn rows_carry_the_role_label() {
        let labels = HashMap::from([("ideal-user".to_string(), "IdeaL User".to_string())]);
        let row = to_row(
            saml_default_role::Model {
                id: 7,
                role: "ideal-user".into(),
                is_active: true,
            },
            &labels,
        );
        assert_eq!(row.id, 7);
        assert_eq!(row.role, "ideal-user");
        assert_eq!(row.role_label, "IdeaL User");
        assert!(row.is_active);
    }

    #[test]
    fn a_role_without_a_label_gets_an_empty_one() {
        let row = to_row(
            saml_default_role::Model {
                id: 1,
                role: "gone".into(),
                is_active: false,
            },
            &HashMap::new(),
        );
        assert_eq!(row.role_label, "");
    }
}
