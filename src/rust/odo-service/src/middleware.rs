use axum::Json;
use axum::body::Body;
use axum::extract::{Request, State};
use axum::http::StatusCode;
use axum::middleware::Next;
use axum::response::{IntoResponse, Response};
use http_body_util::BodyExt;
use std::sync::Arc;
use tracing::Instrument;
use uuid::Uuid;

use odo_client::auth::TokenManager;
use odo_client::context::RequestContext;

/// Add the in-process API call request_id and path info to the log span.
pub async fn request_tracing(request: Request, next: Next) -> Response {
    let request_id = request
        .headers()
        .get("x-request-id")
        .and_then(|v| v.to_str().ok())
        .map(|s| s.to_string())
        .unwrap_or_else(|| Uuid::new_v4().to_string());

    let client_ip = request
        .headers()
        .get("x-forwarded-for")
        .and_then(|v| v.to_str().ok())
        .map(|v| v.split(',').next().unwrap_or(v).trim().to_string())
        .or_else(|| {
            request
                .headers()
                .get("x-real-ip")
                .and_then(|v| v.to_str().ok())
                .map(|s| s.to_string())
        });

    let method = request.method().to_string();
    let path = request.uri().path().to_string();

    let span = tracing::info_span!(
        "request",
        request_id = %request_id,
        client_ip = client_ip.as_deref().unwrap_or("-"),
        method = %method,
        path = %path,
    );

    let ctx = RequestContext::new(&request_id).with_client_ip(client_ip);

    // Instrumented rather than entered: a guard from `span.enter()` held
    // across an await stays entered while the request is suspended, so
    // other requests' log lines on this thread land in this span.
    async move {
        let start = std::time::Instant::now();

        let mut response = ctx.scope(next.run(request)).await;

        // Propagate request ID on the response for caller correlation
        if let Ok(val) = axum::http::HeaderValue::from_str(&request_id) {
            response.headers_mut().insert("x-request-id", val);
        }

        let elapsed = start.elapsed();
        let status = response.status().as_u16();

        if status >= 400 {
            // Extract the full body of the response so we can log it for errors.
            let (parts, body) = response.into_parts();

            let bytes = body
                .collect()
                .await
                .map(|c| c.to_bytes())
                .unwrap_or_default();
            let body_str = String::from_utf8_lossy(&bytes);

            tracing::error!(
                status,
                elapsed_ms = elapsed.as_millis() as u64,
                body = %body_str,
                "API Request failed"
            );

            Response::from_parts(parts, Body::from(bytes))
        } else {
            tracing::info!(
                status,
                elapsed_ms = elapsed.as_millis() as u64,
                "API Request completed"
            );

            response
        }
    }
    .instrument(span)
    .await
}

/// Trait for app states that can provide a TokenManager for auth.
pub trait HasTokenManager {
    fn token_manager(&self) -> &TokenManager;
}

/// Extract the auth header, validates the JWT, and add JWT claims
/// to the current request context.
pub async fn require_auth<S: HasTokenManager + Send + Sync + 'static>(
    State(state): State<Arc<S>>,
    request: Request,
    next: Next,
) -> Response {
    let Some(header) = request
        .headers()
        .get("authorization")
        .and_then(|v| v.to_str().ok())
    else {
        return auth_error();
    };

    let Some(token) = header.strip_prefix("Bearer ") else {
        return auth_error();
    };

    let Ok(claims) = state.token_manager().verify(token) else {
        return auth_error();
    };

    let ctx = RequestContext::current()
        .unwrap_or_else(RequestContext::generate)
        .with_auth(token.to_string(), claims);

    ctx.scope(next.run(request)).await
}

fn auth_error() -> Response {
    let body = serde_json::json!({
        "code": "UNAUTHENTICATED",
        "message": "Missing or invalid authorization",
    });
    (StatusCode::UNAUTHORIZED, Json(body)).into_response()
}

/// Returns true if HTTP request body content should be logged.
///
/// NOTE Logs potentially sensitive data.  Use with caution
fn log_request_body() -> bool {
    static VAL: std::sync::OnceLock<bool> = std::sync::OnceLock::new();
    *VAL.get_or_init(|| {
        std::env::var("ODO_LOG_HTTP_REQUEST_BODY")
            .map(|v| v.eq_ignore_ascii_case("true"))
            .unwrap_or(false)
    })
}

/// Logs each incoming request with the caller's user ID when available.
/// Layer this inside `require_auth` so the RequestContext is populated.
pub async fn log_access(request: Request, next: Next) -> Response {
    if log_request_body() {
        let (parts, body) = request.into_parts();

        let bytes = body
            .collect()
            .await
            .map(|c| c.to_bytes())
            .unwrap_or_default();

        let body_str = String::from_utf8_lossy(&bytes);

        match RequestContext::user_id() {
            Some(id) => tracing::info!(user_id = id, body = %body_str, "API Request"),
            None => tracing::info!(body = %body_str, "API Request (unauthenticated)"),
        }

        let request = Request::from_parts(parts, Body::from(bytes));
        next.run(request).await
    } else {
        match RequestContext::user_id() {
            Some(id) => tracing::info!(user_id = id, "API Request"),
            None => tracing::info!("API Request (unauthenticated)"),
        }
        next.run(request).await
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::logging::tests::{capture_lines, k8s_format};
    use axum::Router;
    use axum::routing::get;
    use std::sync::Mutex;
    use tokio::sync::oneshot;
    use tower::ServiceExt;

    /// A value a handler takes once.
    type Slot<T> = Arc<Mutex<Option<T>>>;

    fn slot<T>(value: T) -> Slot<T> {
        Arc::new(Mutex::new(Some(value)))
    }

    fn take<T>(slot: &Slot<T>) -> T {
        slot.lock().unwrap().take().expect("each handler runs once")
    }

    fn get_with_id(path: &str, request_id: &str) -> Request {
        Request::builder()
            .uri(path)
            .header("x-request-id", request_id)
            .body(Body::empty())
            .unwrap()
    }

    /// Two requests on one thread, the first suspended while the second
    /// runs and finishing while the second is still in flight: each logs
    /// its completion in its own span.
    #[test]
    fn interleaved_requests_log_in_their_own_spans() {
        let (a_started, a_has_started) = oneshot::channel::<()>();
        let (release_a, a_released) = oneshot::channel::<()>();
        let (finish_b, b_finished) = oneshot::channel::<()>();
        let (a_started, a_released) = (slot(a_started), slot(a_released));
        let (release_a, b_finished) = (slot(release_a), slot(b_finished));

        let app = Router::new()
            .route(
                "/a",
                get(move || {
                    let (started, released) = (take(&a_started), take(&a_released));
                    async move {
                        started.send(()).unwrap();
                        released.await.unwrap();
                    }
                }),
            )
            .route(
                "/b",
                get(move || {
                    let (release, finished) = (take(&release_a), take(&b_finished));
                    async move {
                        release.send(()).unwrap();
                        finished.await.unwrap();
                    }
                }),
            )
            .layer(axum::middleware::from_fn(request_tracing));

        let runtime = tokio::runtime::Builder::new_current_thread()
            .build()
            .unwrap();
        let lines = capture_lines(k8s_format(), || {
            runtime.block_on(async {
                let a = async {
                    let response = app.clone().oneshot(get_with_id("/a", "req-a")).await;
                    finish_b.send(()).unwrap();
                    response.unwrap()
                };
                let b = async {
                    a_has_started.await.unwrap();
                    app.clone()
                        .oneshot(get_with_id("/b", "req-b"))
                        .await
                        .unwrap()
                };
                let (a, b) = tokio::join!(a, b);
                assert_eq!((a.status(), b.status()), (StatusCode::OK, StatusCode::OK));
            })
        });

        let mut completed: Vec<_> = lines
            .iter()
            .filter(|line| line["message"] == "API Request completed")
            .map(|line| line["span"]["request_id"].as_str().unwrap_or("-"))
            .collect();
        completed.sort_unstable();
        assert_eq!(completed, ["req-a", "req-b"], "{lines:#?}");
    }
}
