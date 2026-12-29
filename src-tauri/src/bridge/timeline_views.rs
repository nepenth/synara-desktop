//! Desktop bridges for lightweight timeline view operations through typed
//! `Core` methods.

use synara_core::app::timeline::{
    NativeTimelineDirection, NativeTimelineEventReadback, NativeTimelineTimestampToEventReadback,
    TimelineViewMetadata, TimelineViewSnapshot,
};
use synara_core::transport::{MatrixIpcError, MatrixIpcErrorCategory};
use synara_core::Core;

use super::error::{invalid_request, no_session, unknown};
use crate::matrix::auth::product::MatrixAuthCommandError;

pub(crate) async fn timeline_close(
    core: &Core,
    stream_id: String,
) -> Result<bool, MatrixAuthCommandError> {
    core.timeline_close(synara_core::core_api::MatrixTimelineCloseRequest { stream_id })
        .await
        .map_err(|error| {
            if error.category == MatrixIpcErrorCategory::Forbidden {
                no_session("d0.3-timeline-requires-session")
            } else {
                unknown(
                    "The native Matrix timeline is unavailable.",
                    "d0.3-timeline-close-failed",
                )
            }
        })
}

pub(crate) async fn timeline_event_readback(
    core: &Core,
    room_id: String,
    event_id: String,
) -> Result<NativeTimelineEventReadback, MatrixAuthCommandError> {
    core.timeline_event_readback(synara_core::core_api::MatrixTimelineEventReadbackRequest {
        room_id,
        event_id,
    })
    .await
    .map_err(|error| {
        map_timeline_view_core_error(
            error,
            "d0.3-timeline-invalid-room-id",
            "v-crypto.6-event-open-failed",
        )
    })
}

pub(crate) async fn timeline_follow_live(
    core: &Core,
    stream_id: String,
    observed_live_tail_event_id: String,
) -> Result<TimelineViewSnapshot, MatrixAuthCommandError> {
    core.timeline_follow_live(synara_core::core_api::MatrixTimelineFollowLiveRequest {
        stream_id,
        observed_live_tail_event_id,
    })
    .await
    .map_err(|error| match error.category {
        MatrixIpcErrorCategory::Forbidden => no_session("d0.3-timeline-requires-session"),
        MatrixIpcErrorCategory::SdkInvariant => MatrixAuthCommandError::new(
            "InvalidRequest",
            "The native Matrix timeline request is invalid.",
            error
                .diagnostic_id
                .as_deref()
                .unwrap_or("v-timeline-follow-live-tail-not-loaded"),
        ),
        _ => unknown(
            "The native Matrix timeline is unavailable.",
            "v-timeline-view-follow-live-failed",
        ),
    })
}

pub(crate) async fn timeline_paginate(
    core: &Core,
    stream_id: String,
    direction: NativeTimelineDirection,
) -> Result<TimelineViewMetadata, MatrixAuthCommandError> {
    core.timeline_paginate(synara_core::core_api::MatrixTimelinePaginateRequest {
        stream_id,
        direction,
    })
    .await
    .map(Into::into)
    .map_err(|error| {
        map_timeline_view_core_error(
            error,
            "v-timeline-view-not-open",
            "v-timeline-view-paginate-backwards-failed",
        )
    })
}

pub(crate) async fn timeline_timestamp_to_event(
    core: &Core,
    room_id: String,
    timestamp_ms: u64,
) -> Result<NativeTimelineTimestampToEventReadback, MatrixAuthCommandError> {
    core.timeline_timestamp_to_event(
        synara_core::core_api::MatrixTimelineTimestampToEventRequest {
            room_id,
            timestamp_ms,
        },
    )
    .await
    .map_err(|error| {
        map_timeline_view_core_error(
            error,
            "d0.3-timeline-invalid-room-id",
            "p2-timeline-timestamp-to-event-failed",
        )
    })
}

fn map_timeline_view_core_error(
    error: MatrixIpcError,
    invalid_diagnostic_id: &'static str,
    fallback_diagnostic_id: &'static str,
) -> MatrixAuthCommandError {
    match error.category {
        MatrixIpcErrorCategory::Forbidden => no_session("d0.3-timeline-requires-session"),
        MatrixIpcErrorCategory::SdkInvariant => invalid_request(
            "The native Matrix timeline request is invalid.",
            invalid_diagnostic_id,
        ),
        _ => unknown(
            "The native Matrix timeline is unavailable.",
            fallback_diagnostic_id,
        ),
    }
}
