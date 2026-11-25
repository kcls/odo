use axum::Json;
use axum::extract::State;
use chrono::Utc;
use odo_client::context::RequestContext;
use odo_client::error::{ApiResult, LocalError};
use odo_entity::notification::{delivery, event, user_state};
use sea_orm::prelude::*;
use sea_orm::sea_query::Expr;
use sea_orm::{Condition, QueryOrder, QuerySelect, QueryTrait, Set};
use serde::{Deserialize, Serialize};
use std::cmp;
use std::sync::Arc;
use utoipa::ToSchema;

use crate::AppState;

const MAX_LIMIT: u64 = 100;
const DEFAULT_LIMIT: u64 = 50;

#[derive(Debug, Serialize, ToSchema)]
pub struct NotificationItem {
    pub delivery_id: i64,
    pub event_id: i64,
    pub template_code: Option<String>,
    pub title: String,
    pub body: Option<String>,
    pub action_url: Option<String>,
    pub source_service: Option<String>,
    pub source_entity_type: Option<String>,
    pub source_entity_id: Option<i64>,
    pub is_read: bool,
    pub created_at: chrono::DateTime<chrono::FixedOffset>,
}

#[derive(Debug, Serialize, ToSchema)]
pub struct ListResponse {
    pub notifications: Vec<NotificationItem>,
    pub total: i64,
    pub unread_count: i64,
}

#[derive(Debug, Serialize, ToSchema)]
pub struct SuccessResponse {
    pub success: bool,
}

#[derive(Deserialize, ToSchema)]
pub struct ListRequest {
    #[serde(default = "default_limit")]
    limit: u64,
    #[serde(default)]
    offset: u64,
    /// Only notifications enqueued with this `source_service` (an app's own
    /// inbox), in the list and both counts. Omit for every app's.
    #[serde(default)]
    source_service: Option<String>,
}

fn default_limit() -> u64 {
    DEFAULT_LIMIT
}

/// Optional body of `mark-all-read` and `dismiss-all`; the endpoints also
/// accept no body at all.
#[derive(Deserialize, ToSchema)]
pub struct InboxScopeRequest {
    /// Act only on notifications enqueued with this `source_service`, so one
    /// app's "mark all read" leaves other apps' notifications alone. Omit to
    /// act on every app's (the user-wide watermark).
    #[serde(default)]
    source_service: Option<String>,
}

/// A requested `source_service` scope: None means every app's. A blank
/// value is refused rather than read as "unscoped", which would quietly
/// act on every app's notifications.
fn source_scope(raw: Option<&str>) -> Result<Option<&str>, LocalError> {
    match raw.map(str::trim) {
        None => Ok(None),
        Some("") => Err(LocalError::invalid_input("source_service may not be blank")),
        Some(s) => Ok(Some(s)),
    }
}

/// Deliveries whose event was enqueued by `service`.
fn from_service(service: &str) -> sea_orm::sea_query::SimpleExpr {
    delivery::Column::EventId.in_subquery(
        event::Entity::find()
            .select_only()
            .column(event::Column::Id)
            .filter(event::Column::SourceService.eq(service))
            .into_query(),
    )
}

/// The user's visible in-app deliveries: not dismissed singly, newer than
/// the user-wide dismiss watermark, and from `service` when scoped.
fn inbox_condition(
    user_id: i32,
    dismiss_watermark: Option<&DateTimeWithTimeZone>,
    service: Option<&str>,
) -> Condition {
    let mut condition = Condition::all()
        .add(delivery::Column::Channel.eq("in_app"))
        .add(delivery::Column::RecipientUser.eq(user_id))
        .add(delivery::Column::DismissedAt.is_null());
    if let Some(dw) = dismiss_watermark {
        condition = condition.add(delivery::Column::CreatedAt.gt(*dw));
    }
    if let Some(service) = service {
        condition = condition.add(from_service(service));
    }
    condition
}

#[derive(Deserialize, ToSchema)]
pub struct DeliveryIdRequest {
    delivery_id: i64,
}

#[utoipa::path(
    post,
    path = "/api/v1/odo/notify/inbox/list",
    request_body = ListRequest,
    responses((status = 200, body = ListResponse, description = "User's in-app notifications")),
    security(("bearer" = [])),
    tag = "inbox"
)]
pub async fn list(
    State(state): State<Arc<AppState>>,
    Json(params): Json<ListRequest>,
) -> ApiResult<Json<ListResponse>> {
    let user_id = RequestContext::user_id().ok_or(LocalError::unauthenticated())? as i32;

    let limit = cmp::min(params.limit, MAX_LIMIT);
    let offset = params.offset;
    let service = source_scope(params.source_service.as_deref())?;

    let (read_watermark, dismiss_watermark) = get_user_watermarks(&state.db, user_id).await?;

    let deliveries = delivery::Entity::find()
        .filter(inbox_condition(
            user_id,
            dismiss_watermark.as_ref(),
            service,
        ))
        .order_by_desc(delivery::Column::CreatedAt)
        .order_by_desc(delivery::Column::Id)
        .offset(offset)
        .limit(limit)
        .all(&state.db)
        .await?;

    let event_ids: Vec<i64> = deliveries.iter().map(|d| d.event_id).collect();

    let events: Vec<event::Model> = if event_ids.is_empty() {
        vec![]
    } else {
        event::Entity::find()
            .filter(event::Column::Id.is_in(event_ids.clone()))
            .all(&state.db)
            .await?
    };

    let event_map: std::collections::HashMap<i64, &event::Model> =
        events.iter().map(|e| (e.id, e)).collect();

    let notifications: Vec<NotificationItem> = deliveries
        .iter()
        .map(|d| {
            let evt = event_map.get(&d.event_id);
            let is_read = d.read_at.is_some()
                || read_watermark
                    .as_ref()
                    .is_some_and(|rw| d.created_at <= *rw);

            NotificationItem {
                delivery_id: d.id,
                event_id: d.event_id,
                template_code: d.template_code.clone(),
                title: d.title_rendered.clone(),
                body: d.body_rendered.clone(),
                action_url: d.action_url.clone(),
                source_service: evt.and_then(|e| e.source_service.clone()),
                source_entity_type: evt.and_then(|e| e.source_entity_type.clone()),
                source_entity_id: evt.and_then(|e| e.source_entity_id),
                is_read,
                created_at: d.created_at,
            }
        })
        .collect();

    let total = count_visible(&state.db, user_id, dismiss_watermark.as_ref(), service).await?;
    let unread_count = count_unread(
        &state.db,
        user_id,
        dismiss_watermark.as_ref(),
        read_watermark.as_ref(),
        service,
    )
    .await?;

    Ok(Json(ListResponse {
        notifications,
        total,
        unread_count,
    }))
}

#[utoipa::path(
    post,
    path = "/api/v1/odo/notify/inbox/mark-read",
    request_body = DeliveryIdRequest,
    responses((status = 200, body = SuccessResponse, description = "Notification marked as read")),
    security(("bearer" = [])),
    tag = "inbox"
)]
pub async fn mark_read(
    State(state): State<Arc<AppState>>,
    Json(params): Json<DeliveryIdRequest>,
) -> ApiResult<Json<SuccessResponse>> {
    let user_id = RequestContext::user_id().ok_or(LocalError::unauthenticated())? as i32;

    let result = delivery::Entity::update_many()
        .col_expr(delivery::Column::ReadAt, Expr::value(Utc::now()))
        .filter(delivery::Column::Id.eq(params.delivery_id))
        .filter(delivery::Column::RecipientUser.eq(user_id))
        .filter(delivery::Column::Channel.eq("in_app"))
        .exec(&state.db)
        .await?;

    if result.rows_affected == 0 {
        return Err(LocalError::not_found("notification").into());
    }

    Ok(Json(SuccessResponse { success: true }))
}

#[utoipa::path(
    post,
    path = "/api/v1/odo/notify/inbox/mark-all-read",
    request_body = Option<InboxScopeRequest>,
    responses((status = 200, body = SuccessResponse, description = "All notifications marked as read: every app's, or with `source_service` only that app's")),
    security(("bearer" = [])),
    tag = "inbox"
)]
pub async fn mark_all_read(
    State(state): State<Arc<AppState>>,
    body: Option<Json<InboxScopeRequest>>,
) -> ApiResult<Json<SuccessResponse>> {
    let user_id = RequestContext::user_id().ok_or(LocalError::unauthenticated())? as i32;
    let scope = body.and_then(|Json(b)| b.source_service);

    match source_scope(scope.as_deref())? {
        None => upsert_watermark(&state.db, user_id, Watermark::Read).await?,
        // Scoped: stamp the app's unread rows instead of moving the
        // user-wide watermark, which would mark every app's as read.
        Some(service) => {
            delivery::Entity::update_many()
                .col_expr(delivery::Column::ReadAt, Expr::value(Utc::now()))
                .filter(inbox_condition(user_id, None, Some(service)))
                .filter(delivery::Column::ReadAt.is_null())
                .exec(&state.db)
                .await?;
        }
    }

    Ok(Json(SuccessResponse { success: true }))
}

#[utoipa::path(
    post,
    path = "/api/v1/odo/notify/inbox/dismiss",
    request_body = DeliveryIdRequest,
    responses((status = 200, body = SuccessResponse, description = "Notification dismissed")),
    security(("bearer" = [])),
    tag = "inbox"
)]
pub async fn dismiss(
    State(state): State<Arc<AppState>>,
    Json(params): Json<DeliveryIdRequest>,
) -> ApiResult<Json<SuccessResponse>> {
    let user_id = RequestContext::user_id().ok_or(LocalError::unauthenticated())? as i32;

    let result = delivery::Entity::update_many()
        .col_expr(delivery::Column::DismissedAt, Expr::value(Utc::now()))
        .filter(delivery::Column::Id.eq(params.delivery_id))
        .filter(delivery::Column::RecipientUser.eq(user_id))
        .filter(delivery::Column::Channel.eq("in_app"))
        .exec(&state.db)
        .await?;

    if result.rows_affected == 0 {
        return Err(LocalError::not_found("notification").into());
    }

    Ok(Json(SuccessResponse { success: true }))
}

#[utoipa::path(
    post,
    path = "/api/v1/odo/notify/inbox/dismiss-all",
    request_body = Option<InboxScopeRequest>,
    responses((status = 200, body = SuccessResponse, description = "All notifications dismissed: every app's, or with `source_service` only that app's")),
    security(("bearer" = [])),
    tag = "inbox"
)]
pub async fn dismiss_all(
    State(state): State<Arc<AppState>>,
    body: Option<Json<InboxScopeRequest>>,
) -> ApiResult<Json<SuccessResponse>> {
    let user_id = RequestContext::user_id().ok_or(LocalError::unauthenticated())? as i32;
    let scope = body.and_then(|Json(b)| b.source_service);

    match source_scope(scope.as_deref())? {
        None => upsert_watermark(&state.db, user_id, Watermark::Dismiss).await?,
        // Scoped: dismiss the app's rows one by one (see mark_all_read).
        Some(service) => {
            delivery::Entity::update_many()
                .col_expr(delivery::Column::DismissedAt, Expr::value(Utc::now()))
                .filter(inbox_condition(user_id, None, Some(service)))
                .exec(&state.db)
                .await?;
        }
    }

    Ok(Json(SuccessResponse { success: true }))
}

type Watermarks = (Option<DateTimeWithTimeZone>, Option<DateTimeWithTimeZone>);

async fn get_user_watermarks(db: &DatabaseConnection, user_id: i32) -> ApiResult<Watermarks> {
    let row = user_state::Entity::find_by_id(user_id).one(db).await?;

    Ok(match row {
        Some(s) => (s.read_watermark_at, s.dismiss_watermark_at),
        None => (None, None),
    })
}

enum Watermark {
    Read,
    Dismiss,
}

async fn upsert_watermark(
    db: &DatabaseConnection,
    user_id: i32,
    watermark: Watermark,
) -> ApiResult<()> {
    let now: DateTimeWithTimeZone = Utc::now().into();
    let existing = user_state::Entity::find_by_id(user_id).one(db).await?;

    if let Some(row) = existing {
        let mut model: user_state::ActiveModel = row.into();
        model.updated_at = Set(now);
        match watermark {
            Watermark::Read => model.read_watermark_at = Set(Some(now)),
            Watermark::Dismiss => model.dismiss_watermark_at = Set(Some(now)),
        }
        model.update(db).await?;
    } else {
        let mut model = user_state::ActiveModel {
            user_id: Set(user_id),
            updated_at: Set(now),
            ..Default::default()
        };
        match watermark {
            Watermark::Read => model.read_watermark_at = Set(Some(now)),
            Watermark::Dismiss => model.dismiss_watermark_at = Set(Some(now)),
        }
        user_state::Entity::insert(model).exec(db).await?;
    }

    Ok(())
}

async fn count_visible(
    db: &DatabaseConnection,
    user_id: i32,
    dismiss_watermark: Option<&DateTimeWithTimeZone>,
    service: Option<&str>,
) -> ApiResult<i64> {
    let condition = inbox_condition(user_id, dismiss_watermark, service);
    let count = delivery::Entity::find().filter(condition).count(db).await?;

    Ok(count as i64)
}

async fn count_unread(
    db: &DatabaseConnection,
    user_id: i32,
    dismiss_watermark: Option<&DateTimeWithTimeZone>,
    read_watermark: Option<&DateTimeWithTimeZone>,
    service: Option<&str>,
) -> ApiResult<i64> {
    let mut condition = inbox_condition(user_id, dismiss_watermark, service)
        .add(delivery::Column::ReadAt.is_null());

    if let Some(rw) = read_watermark {
        condition = condition.add(delivery::Column::CreatedAt.gt(*rw));
    }

    let count = delivery::Entity::find().filter(condition).count(db).await?;

    Ok(count as i64)
}

#[cfg(test)]
mod tests {
    use super::*;
    use sea_orm::DbBackend;

    fn inbox_sql(service: Option<&str>) -> String {
        delivery::Entity::find()
            .filter(inbox_condition(7, None, service))
            .build(DbBackend::Postgres)
            .to_string()
    }

    #[test]
    fn unscoped_inbox_has_no_service_filter() {
        let sql = inbox_sql(None);
        assert!(sql.contains(r#""recipient_user" = 7"#), "{sql}");
        assert!(!sql.contains("source_service"), "{sql}");
    }

    #[test]
    fn scoped_inbox_filters_by_the_event_source_service() {
        let sql = inbox_sql(Some("ideal"));
        assert!(sql.contains(r#""recipient_user" = 7"#), "{sql}");
        assert!(
            sql.contains(r#""event_id" IN (SELECT "event"."id" FROM "notification"."event""#),
            "{sql}"
        );
        assert!(sql.contains(r#""source_service" = 'ideal'"#), "{sql}");
    }

    #[test]
    fn source_scope_trims_and_refuses_blank() {
        assert_eq!(source_scope(None).unwrap(), None);
        assert_eq!(source_scope(Some(" ideal ")).unwrap(), Some("ideal"));
        assert!(source_scope(Some("")).is_err());
        assert!(source_scope(Some("   ")).is_err());
    }
}
