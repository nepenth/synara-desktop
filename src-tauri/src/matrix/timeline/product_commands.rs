use super::*;
use synara_core::app::agent_questions::AgentQuestionAnswer;
use synara_core::app::timeline::{
    NativeAgentApprovalDecisionResult, NativeAgentQuestionAnswerResult,
    NativeTimelineTimestampToEventReadback,
};

type TimelineViewChannelsState<'a> = State<'a, Arc<crate::matrix::timeline::TimelineViewChannels>>;

/// Opens one timeline view's delta channel (L20). The view subscribes before
/// it opens a stream and passes the id to `matrix_timeline_open` and
/// `matrix_timeline_jump_latest`. Delivery is the shell's, so this is not a
/// Core Matrix command.
#[tauri::command]
pub async fn desktop_timeline_subscribe(
    webview: tauri::Webview,
    auth: State<'_, MatrixAuthState>,
    channels: TimelineViewChannelsState<'_>,
    room_id: String,
    channel: tauri::ipc::Channel<tauri::ipc::InvokeResponseBody>,
) -> Result<u64, MatrixAuthCommandError> {
    if webview.label() != crate::desktop::MAIN_WINDOW_LABEL {
        return Err(MatrixAuthCommandError::new(
            "Forbidden",
            "The native Matrix timeline is unavailable.",
            "v-timeline-subscribe-window-rejected",
        ));
    }
    if room_id.parse::<OwnedRoomId>().is_err() {
        return Err(MatrixAuthCommandError::new(
            "InvalidRequest",
            "The native Matrix timeline request is invalid.",
            "v-timeline-subscribe-invalid-room",
        ));
    }
    let Some((session_generation, _)) = auth.active_session_binding().await else {
        return Err(MatrixAuthCommandError::new(
            "Forbidden",
            "No native Matrix session is active.",
            "d0.3-timeline-requires-session",
        ));
    };
    Ok(channels.subscribe(webview.label(), room_id, session_generation, channel))
}

/// Closes a view's delta channel on unmount.
#[tauri::command]
pub fn desktop_timeline_unsubscribe(
    webview: tauri::Webview,
    channels: TimelineViewChannelsState<'_>,
    subscription_id: u64,
) -> bool {
    channels.unsubscribe(webview.label(), subscription_id)
}

#[tauri::command]
pub async fn matrix_timeline_open(
    core: State<'_, Arc<synara_core::Core>>,
    channels: TimelineViewChannelsState<'_>,
    request: NativeTimelineOpenRequest,
    subscription_id: Option<u64>,
) -> Result<NativeTimelineOpenReadback, MatrixAuthCommandError> {
    let opened = crate::bridge::timeline_open::timeline_open(
        core.inner().as_ref(),
        request.room_id,
        request.position,
    )
    .await?;
    channels.claim_stream(subscription_id, &opened.stream_id);
    Ok(opened)
}

#[tauri::command]
pub async fn matrix_timeline_close(
    core: State<'_, Arc<synara_core::Core>>,
    channels: TimelineViewChannelsState<'_>,
    request: NativeTimelineCloseRequest,
) -> Result<bool, MatrixAuthCommandError> {
    channels.release_stream(&request.stream_id);
    crate::bridge::timeline_close::timeline_close(core.inner().as_ref(), request.stream_id).await
}

#[tauri::command]
pub async fn matrix_timeline_jump_latest(
    core: State<'_, Arc<synara_core::Core>>,
    channels: TimelineViewChannelsState<'_>,
    request: NativeTimelineJumpLatestRequest,
    subscription_id: Option<u64>,
) -> Result<NativeTimelineOpenReadback, MatrixAuthCommandError> {
    let opened = crate::bridge::timeline_open::timeline_jump_latest(
        core.inner().as_ref(),
        request.stream_id,
    )
    .await?;
    channels.claim_stream(subscription_id, &opened.stream_id);
    Ok(opened)
}

#[tauri::command]
pub async fn matrix_timeline_follow_live(
    core: State<'_, Arc<synara_core::Core>>,
    stream_id: String,
    observed_live_tail_event_id: String,
) -> Result<crate::matrix::timeline::TimelineViewSnapshot, MatrixAuthCommandError> {
    crate::bridge::timeline_follow_live::timeline_follow_live(
        core.inner().as_ref(),
        stream_id,
        observed_live_tail_event_id,
    )
    .await
}

#[tauri::command]
pub async fn matrix_timeline_event_readback(
    core: State<'_, Arc<synara_core::Core>>,
    room_id: String,
    event_id: String,
) -> Result<NativeTimelineEventReadback, MatrixAuthCommandError> {
    crate::bridge::timeline_event_readback::timeline_event_readback(
        core.inner().as_ref(),
        room_id,
        event_id,
    )
    .await
}

#[tauri::command]
pub async fn matrix_timeline_timestamp_to_event(
    core: State<'_, Arc<synara_core::Core>>,
    room_id: String,
    timestamp_ms: u64,
) -> Result<NativeTimelineTimestampToEventReadback, MatrixAuthCommandError> {
    crate::bridge::timeline_timestamp_to_event::timeline_timestamp_to_event(
        core.inner().as_ref(),
        room_id,
        timestamp_ms,
    )
    .await
}

#[tauri::command]
pub async fn matrix_timeline_paginate(
    core: State<'_, Arc<synara_core::Core>>,
    request: NativeTimelineViewPaginationRequest,
) -> Result<synara_core::app::timeline::TimelineViewMetadata, MatrixAuthCommandError> {
    crate::bridge::timeline_paginate::timeline_paginate(
        core.inner().as_ref(),
        request.stream_id,
        request.direction,
    )
    .await
}

#[tauri::command]
pub async fn matrix_timeline_retry_decryption(
    core: State<'_, Arc<synara_core::Core>>,
    stream_id: String,
) -> Result<bool, MatrixAuthCommandError> {
    crate::bridge::timeline_snapshot::timeline_retry_decryption(core.inner().as_ref(), stream_id)
        .await
}

/// `knownRevision` turns the read into a cheap probe: `{ revision }` while
/// the stream is still at that revision, else the full snapshot.
#[tauri::command]
pub async fn matrix_timeline_snapshot(
    core: State<'_, Arc<synara_core::Core>>,
    stream_id: String,
    known_revision: Option<u64>,
) -> Result<crate::bridge::timeline_snapshot::TimelineSnapshotReply, MatrixAuthCommandError> {
    crate::bridge::timeline_snapshot::timeline_snapshot(
        core.inner().as_ref(),
        stream_id,
        known_revision,
    )
    .await
}

#[tauri::command]
pub async fn matrix_timeline_set_read_state(
    core: State<'_, Arc<synara_core::Core>>,
    request: NativeTimelineReadStateRequest,
) -> Result<crate::bridge::timeline_set_read_state::TimelineReadStateAck, MatrixAuthCommandError> {
    crate::bridge::timeline_set_read_state::timeline_set_read_state(
        core.inner().as_ref(),
        request.stream_id,
        request.action,
        request.intent,
        request.observed_live_tail_event_id,
        request.public_receipt,
    )
    .await
}

#[tauri::command]
pub async fn matrix_timeline_reaction_toggle(
    core: State<'_, Arc<synara_core::Core>>,
    room_id: String,
    event_id: String,
    key: String,
) -> Result<NativeReactionMutationResult, MatrixAuthCommandError> {
    let outcome = crate::bridge::timeline_reactions::reaction_toggle(
        core.inner().as_ref(),
        room_id,
        event_id,
        key,
    )
    .await;
    if let Ok(result) = &outcome {
        crate::desktop_notifications::dismiss_approval_reaction_if_tracked(
            &result.target_event_id,
            &result.key,
            result.mutation,
        )
        .await;
    }
    outcome
}

#[tauri::command]
pub async fn matrix_reaction_ensure(
    core: State<'_, Arc<synara_core::Core>>,
    room_id: String,
    event_id: String,
    key: String,
) -> Result<NativeReactionMutationResult, MatrixAuthCommandError> {
    let outcome = crate::bridge::timeline_reactions::reaction_ensure(
        core.inner().as_ref(),
        room_id,
        event_id,
        key,
    )
    .await;
    if let Ok(result) = &outcome {
        crate::desktop_notifications::dismiss_approval_reaction_if_tracked(
            &result.target_event_id,
            &result.key,
            result.mutation,
        )
        .await;
    }
    outcome
}

#[tauri::command]
pub async fn matrix_agent_approvals_list(
    discovery_active: Option<bool>,
    core: State<'_, Arc<synara_core::Core>>,
) -> Result<synara_core::app::timeline::NativeAgentApprovalInboxSnapshot, MatrixAuthCommandError> {
    crate::bridge::timeline_reactions::agent_approvals_list(
        core.inner().as_ref(),
        discovery_active.unwrap_or(false),
    )
    .await
}

#[tauri::command]
pub async fn matrix_agent_approval_decide(
    app: tauri::AppHandle,
    core: State<'_, Arc<synara_core::Core>>,
    room_id: String,
    event_id: String,
    action_id: String,
    notification_session_generation: Option<u64>,
) -> Result<NativeAgentApprovalDecisionResult, MatrixAuthCommandError> {
    let target_event_id = event_id.clone();
    let outcome = if let Some(generation) = notification_session_generation {
        let core = core.inner().clone();
        // This task owns the admission gate through the SDK mutation even if
        // the renderer drops its response waiter. Desktop and Core generation
        // counters are distinct; never substitute this into the Core envelope.
        tauri::async_runtime::spawn(async move {
            use tauri::Manager;
            let auth = app.state::<crate::matrix::auth::MatrixAuthState>();
            auth.with_session_generation(generation, || {
                crate::bridge::timeline_reactions::agent_approval_decide(
                    core.as_ref(),
                    room_id,
                    event_id,
                    action_id,
                )
            })
            .await
            .unwrap_or_else(|| {
                Err(MatrixAuthCommandError::new(
                    "Forbidden",
                    "This notification belongs to an inactive session.",
                    "agent-approval-stale-notification-session",
                ))
            })
        })
        .await
        .map_err(|_| {
            MatrixAuthCommandError::new(
                "Forbidden",
                "The native approval action was interrupted.",
                "agent-approval-notification-task-failed",
            )
        })?
    } else {
        crate::bridge::timeline_reactions::agent_approval_decide(
            core.inner().as_ref(),
            room_id,
            event_id,
            action_id,
        )
        .await
    };
    match &outcome {
        Ok(result) => {
            crate::desktop_notifications::dismiss_approval_event(&result.event_id).await;
        }
        Err(error)
            if crate::desktop_notifications::should_dismiss_approval_decision_error(
                &error.diagnostic_id,
            ) =>
        {
            crate::desktop_notifications::dismiss_approval_event(&target_event_id).await;
        }
        Err(_) => {}
    }
    outcome
}

/// Answer a Hermes clarifying question (question card). Core resolves the
/// exact card and chooses the keycap/skip reaction or reply message route.
#[tauri::command]
pub async fn matrix_agent_question_answer(
    core: State<'_, Arc<synara_core::Core>>,
    room_id: String,
    event_id: String,
    answer: AgentQuestionAnswer,
) -> Result<NativeAgentQuestionAnswerResult, MatrixAuthCommandError> {
    crate::bridge::timeline_reactions::agent_question_answer(
        core.inner().as_ref(),
        room_id,
        event_id,
        answer,
    )
    .await
}

#[tauri::command]
pub async fn matrix_reaction_redact(
    core: State<'_, Arc<synara_core::Core>>,
    room_id: String,
    target_event_id: String,
    reaction_event_id: String,
    key: String,
) -> Result<NativeReactionMutationResult, MatrixAuthCommandError> {
    crate::bridge::timeline_reactions::reaction_redact(
        core.inner().as_ref(),
        room_id,
        target_event_id,
        reaction_event_id,
        key,
    )
    .await
}

#[tauri::command]
pub async fn matrix_composer_set_reply_draft(
    core: State<'_, Arc<synara_core::Core>>,
    request: NativeComposerSetReplyDraftRequest,
) -> Result<NativeComposerReplyDraftReadback, MatrixAuthCommandError> {
    crate::bridge::timeline_composer::composer_set_reply_draft(
        core.inner().as_ref(),
        request.room_id,
        request.event_id,
        request.start_thread,
    )
    .await
}

#[tauri::command]
pub async fn matrix_composer_clear_reply_draft(
    core: State<'_, Arc<synara_core::Core>>,
    request: NativeComposerClearReplyDraftRequest,
) -> Result<NativeComposerReplyDraftReadback, MatrixAuthCommandError> {
    crate::bridge::timeline_composer::composer_clear_reply_draft(
        core.inner().as_ref(),
        request.room_id,
        request.expected_draft_revision,
        request.thread_root_event_id,
    )
    .await
}

#[tauri::command]
pub async fn matrix_composer_get_reply_draft(
    core: State<'_, Arc<synara_core::Core>>,
    request: NativeComposerReplyDraftRoomRequest,
) -> Result<NativeComposerReplyDraftReadback, MatrixAuthCommandError> {
    crate::bridge::timeline_composer::composer_get_reply_draft(
        core.inner().as_ref(),
        request.room_id,
        request.thread_root_event_id,
    )
    .await
}

#[tauri::command]
pub async fn matrix_thread_list(
    core: State<'_, Arc<synara_core::Core>>,
    request: synara_core::app::threads::NativeThreadListRequest,
) -> Result<synara_core::app::threads::NativeThreadListSnapshot, MatrixAuthCommandError> {
    crate::bridge::thread_list::thread_list(core.inner().as_ref(), request.room_id, request.action)
        .await
}

#[tauri::command]
pub async fn matrix_timeline_edit_text(
    core: State<'_, Arc<synara_core::Core>>,
    request: NativeTimelineEditTextRequest,
) -> Result<NativeTimelineActionReadback, MatrixAuthCommandError> {
    crate::bridge::timeline_actions::timeline_edit_text(
        core.inner().as_ref(),
        request.room_id,
        request.event_id,
        request.body,
        request.formatted_body,
    )
    .await
}

#[tauri::command]
pub async fn matrix_timeline_redact(
    core: State<'_, Arc<synara_core::Core>>,
    request: NativeTimelineRedactRequest,
) -> Result<NativeTimelineActionReadback, MatrixAuthCommandError> {
    crate::bridge::timeline_actions::timeline_redact(
        core.inner().as_ref(),
        request.room_id,
        request.event_id,
        request.reason,
    )
    .await
}

#[tauri::command]
pub async fn matrix_timeline_forward_text(
    core: State<'_, Arc<synara_core::Core>>,
    request: NativeTimelineForwardTextRequest,
) -> Result<NativeTimelineActionReadback, MatrixAuthCommandError> {
    crate::bridge::timeline_actions::timeline_forward_text(
        core.inner().as_ref(),
        request.source_room_id,
        request.event_id,
        request.target_room_id,
        request.as_quote,
        request.confirmed_encryption_downgrade,
    )
    .await
}

#[tauri::command]
pub async fn matrix_timeline_forward_media(
    core: State<'_, Arc<synara_core::Core>>,
    request: NativeTimelineForwardMediaRequest,
) -> Result<NativeTimelineActionReadback, MatrixAuthCommandError> {
    crate::bridge::timeline_actions::timeline_forward_media(
        core.inner().as_ref(),
        request.source_room_id,
        request.event_id,
        request.target_room_id,
        request.confirmed_encryption_downgrade,
    )
    .await
}

#[tauri::command]
pub async fn matrix_timeline_report(
    core: State<'_, Arc<synara_core::Core>>,
    request: NativeTimelineReportRequest,
) -> Result<NativeTimelineActionReadback, MatrixAuthCommandError> {
    crate::bridge::timeline_actions::timeline_report(
        core.inner().as_ref(),
        request.room_id,
        request.event_id,
        request.reason,
    )
    .await
}

#[tauri::command]
pub async fn matrix_timeline_pin(
    core: State<'_, Arc<synara_core::Core>>,
    request: NativeTimelinePinRequest,
) -> Result<NativeTimelineActionReadback, MatrixAuthCommandError> {
    crate::bridge::timeline_actions::timeline_pin(
        core.inner().as_ref(),
        request.room_id,
        request.event_id,
    )
    .await
}

#[tauri::command]
pub async fn matrix_pinned_events(
    core: State<'_, Arc<synara_core::Core>>,
    request: NativePinnedEventsRequest,
) -> Result<PinnedEventsSnapshot, MatrixAuthCommandError> {
    crate::bridge::timeline_actions::pinned_events(core.inner().as_ref(), request.room_id).await
}

#[tauri::command]
pub async fn matrix_timeline_unpin(
    core: State<'_, Arc<synara_core::Core>>,
    request: NativeTimelinePinRequest,
) -> Result<NativeTimelineActionReadback, MatrixAuthCommandError> {
    crate::bridge::timeline_actions::timeline_unpin(
        core.inner().as_ref(),
        request.room_id,
        request.event_id,
    )
    .await
}

#[tauri::command]
pub async fn matrix_timeline_poll_vote(
    core: State<'_, Arc<synara_core::Core>>,
    request: NativeTimelinePollVoteRequest,
) -> Result<NativeTimelineActionReadback, MatrixAuthCommandError> {
    crate::bridge::timeline_actions::timeline_poll_vote(
        core.inner().as_ref(),
        request.room_id,
        request.event_id,
        request.answer_ids,
    )
    .await
}

#[tauri::command]
pub async fn matrix_timeline_call_decline(
    core: State<'_, Arc<synara_core::Core>>,
    request: NativeTimelineCallDeclineRequest,
) -> Result<NativeTimelineActionReadback, MatrixAuthCommandError> {
    crate::bridge::timeline_actions::timeline_call_decline(
        core.inner().as_ref(),
        request.room_id,
        request.event_id,
    )
    .await
}

pub(super) fn require_send_session_mut(
    session: Option<&mut ManagedMatrixSession>,
) -> Result<&mut ManagedMatrixSession, MatrixAuthCommandError> {
    session.ok_or_else(|| {
        MatrixAuthCommandError::new(
            "Forbidden",
            "No native Matrix session is active.",
            "d0.4-send-requires-session",
        )
    })
}

pub(super) fn map_send_error(diagnostic_id: &'static str) -> MatrixAuthCommandError {
    MatrixAuthCommandError::new(
        "InvalidRequest",
        "The native Matrix send request is invalid.",
        diagnostic_id,
    )
}

pub(super) fn parse_send_room_id(room_id: &str) -> Result<OwnedRoomId, MatrixAuthCommandError> {
    room_id
        .parse()
        .map_err(|_| map_send_error("d0.4-send-invalid-room-id"))
}

pub(super) fn parse_reply_event_id(
    reply_to: Option<String>,
) -> Result<Option<OwnedEventId>, MatrixAuthCommandError> {
    reply_to
        .map(|event_id| {
            event_id
                .parse()
                .map_err(|_| map_send_error("d0.4-send-invalid-reply-event-id"))
        })
        .transpose()
}
