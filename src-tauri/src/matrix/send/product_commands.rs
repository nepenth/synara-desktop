use super::*;
#[cfg(test)]
#[cfg(test)]
use matrix_sdk::ruma::events::room::message::RoomMessageEventContent;

#[tauri::command]
#[allow(clippy::too_many_arguments)] // Stable Tauri IPC fields are intentionally explicit.
pub async fn matrix_send_text(
    core: State<'_, Arc<synara_core::Core>>,
    room_id: String,
    body: String,
    msg_type: Option<String>,
    formatted_body: Option<String>,
    mention_user_ids: Option<Vec<String>>,
    mention_room: Option<bool>,
    reply_to: Option<String>,
    // Thread root (`m.thread`). With reply_to → Thread::reply (is_falling_back false).
    thread_root: Option<String>,
    txn_id: Option<String>,
) -> Result<MatrixSendTextResult, MatrixAuthCommandError> {
    crate::bridge::send_text::send_text(
        core.inner().as_ref(),
        room_id,
        body,
        msg_type,
        formatted_body,
        mention_user_ids,
        mention_room,
        reply_to,
        thread_root,
        txn_id,
    )
    .await
}

/// Discard one unsent local echo by room id and SDK transaction id.
#[tauri::command]
pub async fn matrix_local_echo_discard(
    core: State<'_, Arc<synara_core::Core>>,
    room_id: String,
    transaction_id: String,
) -> Result<bool, MatrixAuthCommandError> {
    crate::bridge::send_text::discard_local_echo(core.inner().as_ref(), room_id, transaction_id)
        .await
}

/// Retry one failed or wedged local echo by room id and SDK transaction id.
#[tauri::command]
pub async fn matrix_local_echo_retry(
    core: State<'_, Arc<synara_core::Core>>,
    room_id: String,
    transaction_id: String,
) -> Result<(), MatrixAuthCommandError> {
    crate::bridge::send_text::retry_local_echo(core.inner().as_ref(), room_id, transaction_id).await
}

/// V-SEND.R-EDIT sole native message-edit owner.
///
/// Sends a replacement (`m.replace`) room message via the live matrix-sdk session.
/// The new content is built with standard Matrix `m.new_content` semantics
/// (fallback body `* {plain}`; real body/html/mentions live in `m.new_content`).
/// With `target_transaction_id`, a message still in the send queue is edited in
/// place instead (`Timeline::edit`); `event_id` may then be empty.
/// The JS `mx.sendMessage` edit path is only used when no native session is live;
/// when a native session is live this command is the sole owner and failures are
/// fail-closed (no silent fallthrough to `mx.sendMessage`).
#[tauri::command]
#[allow(clippy::too_many_arguments)] // Stable Tauri IPC fields are intentionally explicit.
pub async fn matrix_edit_message(
    core: State<'_, Arc<synara_core::Core>>,
    room_id: String,
    event_id: String,
    body: String,
    msg_type: Option<String>,
    formatted_body: Option<String>,
    mention_user_ids: Option<Vec<String>>,
    mention_room: Option<bool>,
    txn_id: Option<String>,
    target_transaction_id: Option<String>,
) -> Result<MatrixSendTextResult, MatrixAuthCommandError> {
    crate::bridge::send_text::edit_message(
        core.inner().as_ref(),
        room_id,
        event_id,
        body,
        msg_type,
        formatted_body,
        mention_user_ids,
        mention_room,
        txn_id,
        target_transaction_id,
    )
    .await
}

/// Composer attachment bytes waiting for `matrix_send_attachment`. They
/// arrive as one raw IPC body; a JSON number array cost about three bytes of
/// JSON and one JS number per byte on the UI thread.
struct StagedAttachment {
    bytes: Vec<u8>,
    staged_at: std::time::Instant,
}

/// The composer sends files one at a time; a few slots cover overlap.
const MAX_STAGED_ATTACHMENTS: usize = 4;
/// Unclaimed bytes (a renderer that failed between the two calls) expire.
const STAGED_ATTACHMENT_TTL: std::time::Duration = std::time::Duration::from_secs(120);

type StagedAttachments = std::sync::Mutex<std::collections::HashMap<String, StagedAttachment>>;

fn staged_attachments() -> &'static StagedAttachments {
    static STAGED: std::sync::OnceLock<StagedAttachments> = std::sync::OnceLock::new();
    STAGED.get_or_init(Default::default)
}

/// The bytes of a stage request: the raw body, or (from Tauri's
/// `postMessage` fallback IPC, which cannot carry raw bodies) a JSON array.
fn attachment_stage_bytes(
    body: &tauri::ipc::InvokeBody,
) -> Result<Vec<u8>, MatrixAuthCommandError> {
    let bytes = match body {
        tauri::ipc::InvokeBody::Raw(bytes) => bytes.clone(),
        tauri::ipc::InvokeBody::Json(value) => serde_json::from_value::<Vec<u8>>(value.clone())
            .map_err(|_| map_attachment_error("v-send.1-attachment-empty"))?,
    };
    if bytes.is_empty() {
        return Err(map_attachment_error("v-send.1-attachment-empty"));
    }
    if bytes.len() > MAX_ATTACHMENT_IPC_BYTES {
        return Err(map_attachment_error("v-send.1-attachment-too-large"));
    }
    Ok(bytes)
}

fn stage_attachment(bytes: Vec<u8>) -> Result<String, MatrixAuthCommandError> {
    let mut staged = staged_attachments()
        .lock()
        .map_err(|_| map_attachment_error("p7.4-active-attachment-cap"))?;
    let now = std::time::Instant::now();
    staged.retain(|_, entry| now.duration_since(entry.staged_at) <= STAGED_ATTACHMENT_TTL);
    if staged.len() >= MAX_STAGED_ATTACHMENTS {
        return Err(map_attachment_error("p7.4-active-attachment-cap"));
    }
    let id = crate::desktop_file_transfer::new_file_transfer_id("attachment");
    staged.insert(
        id.clone(),
        StagedAttachment {
            bytes,
            staged_at: now,
        },
    );
    Ok(id)
}

/// Take staged bytes once; an unknown or expired id reads as an empty file.
fn take_staged_attachment(staged_id: &str) -> Result<Vec<u8>, MatrixAuthCommandError> {
    let entry = staged_attachments()
        .lock()
        .map_err(|_| map_attachment_error("p7.4-active-attachment-cap"))?
        .remove(staged_id);
    entry
        .filter(|entry| entry.staged_at.elapsed() <= STAGED_ATTACHMENT_TTL)
        .map(|entry| entry.bytes)
        .ok_or_else(|| map_attachment_error("v-send.1-attachment-empty"))
}

/// Stage one composer attachment from a raw binary IPC body
/// (`invoke('matrix_attachment_stage', uint8Array)`). Returns the id that
/// `matrix_send_attachment` takes as `staged_id`.
#[tauri::command]
pub async fn matrix_attachment_stage(
    request: tauri::ipc::Request<'_>,
) -> Result<String, MatrixAuthCommandError> {
    stage_attachment(attachment_stage_bytes(request.body())?)
}

/// V-SEND.1 sole composer attachment upload+send owner. The bytes were
/// staged by `matrix_attachment_stage` (raw IPC body); encrypted rooms are
/// encrypted by the managed SDK (no JS dual-encrypt).
/// V-SEND.5 extends the same command with optional `thread_root` so native
/// sessions can start / continue threads without JS relation ownership.
#[tauri::command]
#[allow(clippy::too_many_arguments)] // Stable Tauri IPC fields remain explicit for compatibility.
pub async fn matrix_send_attachment(
    state: State<'_, MatrixAuthState>,
    room_id: String,
    filename: String,
    mime_type: String,
    staged_id: String,
    caption: Option<String>,
    formatted_caption: Option<String>,
    reply_to: Option<String>,
    thread_root: Option<String>,
    transaction_id: Option<String>,
    mention_user_ids: Option<Vec<String>>,
    mention_room: Option<bool>,
    is_voice: Option<bool>,
    voice_duration_ms: Option<u64>,
    voice_waveform: Option<Vec<f32>>,
) -> Result<MatrixSendAttachmentResult, MatrixAuthCommandError> {
    let room_id = synara_core::app::send::parse_send_room_id(&room_id).map_err(map_send_error)?;
    let reply_to =
        synara_core::app::send::parse_reply_event_id(reply_to).map_err(map_send_error)?;
    let thread_root =
        synara_core::app::send::parse_thread_root_event_id(thread_root).map_err(map_send_error)?;
    let transaction_id =
        synara_core::app::send::parse_transaction_id(transaction_id).map_err(map_send_error)?;
    crate::matrix::send::attachment_caption(caption.clone(), formatted_caption.clone())
        .map_err(map_attachment_error)?;
    synara_core::app::send::validated_mentions(
        mention_user_ids.clone(),
        mention_room.unwrap_or(false),
    )
    .map_err(map_attachment_error)?;
    let filename = validate_attachment_filename(&filename)?;
    let mime_type = validate_attachment_mime(&mime_type)?;
    let bytes = take_staged_attachment(&staged_id)?;
    if bytes.is_empty() {
        return Err(map_attachment_error("v-send.1-attachment-empty"));
    }
    if bytes.len() > MAX_ATTACHMENT_IPC_BYTES {
        return Err(map_attachment_error("v-send.1-attachment-too-large"));
    }
    let size_bytes = bytes.len() as u64;
    let kind = attachment_kind_for_mime(&mime_type);
    let media_handle_id = format!("native-staged:{filename}");
    let enqueue = AttachmentEnqueue {
        room_id: room_id.to_string(),
        kind,
        media_handle_id,
        file_name: Some(filename.clone()),
        caption: caption.clone(),
        mime_type: Some(mime_type.to_string()),
        size_bytes: Some(size_bytes),
    };

    let (room, session_generation) = {
        let mut session = state.session.lock().await;
        let active = require_send_session_mut(session.as_mut())?;
        let room = active.client.get_room(&room_id).ok_or_else(|| {
            MatrixAuthCommandError::new(
                "NotFound",
                "The native Matrix room is not available.",
                "v-send.1-attachment-room-not-found",
            )
        })?;
        if active.attachments.active_count() >= synara_core::app::send::MAX_ACTIVE_ATTACHMENTS {
            return Err(map_attachment_error("p7.4-active-attachment-cap"));
        }
        (room, active.attachments.session_generation())
    };

    let config = match synara_core::app::send::attachment_config(
        caption,
        formatted_caption,
        reply_to,
        thread_root,
        transaction_id,
        mention_user_ids,
        mention_room.unwrap_or(false),
    ) {
        Ok(config) => {
            let voice =
                is_voice
                    .unwrap_or(false)
                    .then_some(synara_core::app::send::VoiceAttachmentInfo {
                        duration_ms: voice_duration_ms,
                        waveform: voice_waveform,
                    });
            synara_core::app::send::with_voice_info(config, size_bytes, voice)
        }
        Err(diagnostic) => {
            return Err(map_attachment_error(diagnostic));
        }
    };

    let mut queued = match synara_core::app::send::enqueue_attachment_via_room_queue(
        &room,
        &filename,
        mime_type.clone(),
        bytes,
        config,
    )
    .await
    {
        Ok(session) => session,
        Err(error) => {
            return Err(map_attachment_error(error.diagnostic_id));
        }
    };
    let local_txn_id = queued.transaction_id.clone();
    {
        let mut session = state.session.lock().await;
        if let Some(active) = session.as_mut() {
            if active.attachments.session_generation() == session_generation {
                let _ = active
                    .attachments
                    .enqueue_with_txn(enqueue, local_txn_id.clone());
            }
        }
    }

    let send_result = synara_core::app::send::wait_for_queued_send(&mut queued).await;

    let mut session = state.session.lock().await;
    if let Some(active) = session.as_mut() {
        if active.attachments.session_generation() == session_generation {
            match &send_result {
                Ok(_) => {
                    let _ = active.attachments.mark_sent(&local_txn_id);
                }
                Err(error) if error.wedged => {
                    let _ = active
                        .attachments
                        .mark_wedged(&local_txn_id, error.diagnostic_id);
                }
                Err(error) if error.cancelled => {
                    let _ = active.attachments.cancel(&local_txn_id);
                }
                // Still in the SDK's persisted queue: it stays Sending and the
                // timeline row shows the SDK send state (with Discard).
                Err(error) if error.still_queued => {}
                Err(error) => {
                    let _ = active
                        .attachments
                        .mark_failed(&local_txn_id, error.diagnostic_id);
                }
            }
        }
    }
    drop(session);

    // A still-queued upload keeps going in the SDK. Reporting it as a
    // failure made the user attach the file again and post a duplicate.
    let outcome = synara_core::app::send::queued_send_outcome(send_result).map_err(|error| {
        let mapped = map_attachment_error(error.diagnostic_id);
        // The wedged request stays in the timeline under this id; the cause
        // is in the diagnostic (`d0.4-send-queue-wedged-too-large`, …).
        if error.wedged {
            mapped.with_transaction_id(local_txn_id.clone())
        } else {
            mapped
        }
    })?;
    Ok(MatrixSendAttachmentResult {
        room_id: room_id.to_string(),
        event_id: outcome.event_id(),
        local_txn_id,
        status: outcome.send_status(),
    })
}

/// Replace the attachment of an own message (or attach media to a text message)
/// through the SDK `RoomSendQueue::edit_with_attachment` path.
#[tauri::command]
#[allow(clippy::too_many_arguments)]
pub async fn matrix_edit_attachment(
    state: State<'_, MatrixAuthState>,
    room_id: String,
    event_id: String,
    filename: String,
    mime_type: String,
    staged_id: String,
    caption: Option<String>,
    formatted_caption: Option<String>,
    transaction_id: Option<String>,
    mention_user_ids: Option<Vec<String>>,
    mention_room: Option<bool>,
    is_voice: Option<bool>,
    voice_duration_ms: Option<u64>,
    voice_waveform: Option<Vec<f32>>,
) -> Result<MatrixSendAttachmentResult, MatrixAuthCommandError> {
    let room_id = synara_core::app::send::parse_send_room_id(&room_id).map_err(map_send_error)?;
    let edited_event_id =
        synara_core::app::send::parse_edit_event_id(&event_id).map_err(map_attachment_error)?;
    let transaction_id =
        synara_core::app::send::parse_transaction_id(transaction_id).map_err(map_send_error)?;
    crate::matrix::send::attachment_caption(caption.clone(), formatted_caption.clone())
        .map_err(map_attachment_error)?;
    synara_core::app::send::validated_mentions(
        mention_user_ids.clone(),
        mention_room.unwrap_or(false),
    )
    .map_err(map_attachment_error)?;
    let filename = validate_attachment_filename(&filename)?;
    let mime_type = validate_attachment_mime(&mime_type)?;
    let bytes = take_staged_attachment(&staged_id)?;
    if bytes.is_empty() {
        return Err(map_attachment_error("v-send.1-attachment-empty"));
    }
    if bytes.len() > MAX_ATTACHMENT_IPC_BYTES {
        return Err(map_attachment_error("v-send.1-attachment-too-large"));
    }
    let size_bytes = bytes.len() as u64;
    let kind = attachment_kind_for_mime(&mime_type);
    let media_handle_id = format!("native-staged:{filename}");
    let enqueue = AttachmentEnqueue {
        room_id: room_id.to_string(),
        kind,
        media_handle_id,
        file_name: Some(filename.clone()),
        caption: caption.clone(),
        mime_type: Some(mime_type.to_string()),
        size_bytes: Some(size_bytes),
    };

    let (room, session_generation) = {
        let mut session = state.session.lock().await;
        let active = require_send_session_mut(session.as_mut())?;
        let room = active.client.get_room(&room_id).ok_or_else(|| {
            MatrixAuthCommandError::new(
                "NotFound",
                "The native Matrix room is not available.",
                "v-send.1-attachment-room-not-found",
            )
        })?;
        if active.attachments.active_count() >= synara_core::app::send::MAX_ACTIVE_ATTACHMENTS {
            return Err(map_attachment_error("p7.4-active-attachment-cap"));
        }
        (room, active.attachments.session_generation())
    };

    let config = match synara_core::app::send::attachment_config(
        caption,
        formatted_caption,
        None,
        None,
        transaction_id,
        mention_user_ids,
        mention_room.unwrap_or(false),
    ) {
        Ok(config) => {
            let voice =
                is_voice
                    .unwrap_or(false)
                    .then_some(synara_core::app::send::VoiceAttachmentInfo {
                        duration_ms: voice_duration_ms,
                        waveform: voice_waveform,
                    });
            synara_core::app::send::with_voice_info(config, size_bytes, voice)
        }
        Err(diagnostic) => {
            return Err(map_attachment_error(diagnostic));
        }
    };

    let mut queued = match synara_core::app::send::enqueue_edit_attachment_via_room_queue(
        &room,
        &edited_event_id,
        &filename,
        mime_type.clone(),
        bytes,
        config,
    )
    .await
    {
        Ok(session) => session,
        Err(error) => {
            return Err(map_attachment_error(error.diagnostic_id));
        }
    };
    let local_txn_id = queued.transaction_id.clone();
    {
        let mut session = state.session.lock().await;
        if let Some(active) = session.as_mut() {
            if active.attachments.session_generation() == session_generation {
                let _ = active
                    .attachments
                    .enqueue_with_txn(enqueue, local_txn_id.clone());
            }
        }
    }

    let send_result = synara_core::app::send::wait_for_queued_send(&mut queued).await;

    let mut session = state.session.lock().await;
    if let Some(active) = session.as_mut() {
        if active.attachments.session_generation() == session_generation {
            match &send_result {
                Ok(_) => {
                    let _ = active.attachments.mark_sent(&local_txn_id);
                }
                Err(error) if error.wedged => {
                    let _ = active
                        .attachments
                        .mark_wedged(&local_txn_id, error.diagnostic_id);
                }
                Err(error) if error.cancelled => {
                    let _ = active.attachments.cancel(&local_txn_id);
                }
                Err(error) if error.still_queued => {}
                Err(error) => {
                    let _ = active
                        .attachments
                        .mark_failed(&local_txn_id, error.diagnostic_id);
                }
            }
        }
    }
    drop(session);

    let outcome = synara_core::app::send::queued_send_outcome(send_result).map_err(|error| {
        let mapped = map_attachment_error(error.diagnostic_id);
        if error.wedged {
            mapped.with_transaction_id(local_txn_id.clone())
        } else {
            mapped
        }
    })?;
    Ok(MatrixSendAttachmentResult {
        room_id: room_id.to_string(),
        event_id: outcome.event_id(),
        local_txn_id,
        status: outcome.send_status(),
    })
}

/// V-SEND.3 sole poll-start owner (composer board + `/poll` command).
#[tauri::command]
pub async fn matrix_send_poll(
    core: State<'_, Arc<synara_core::Core>>,
    room_id: String,
    question: String,
    answers: Vec<String>,
    max_selections: u32,
    // Thread root (`m.thread`). With reply_to → Thread::reply (is_falling_back false).
    thread_root: Option<String>,
    reply_to: Option<String>,
) -> Result<MatrixSendPollResult, MatrixAuthCommandError> {
    crate::bridge::send_poll::send_poll(
        core.inner().as_ref(),
        room_id,
        question,
        answers,
        max_selections,
        thread_root,
        reply_to,
    )
    .await
}

/// V-SEND.3 sole poll-response (vote) owner.
#[tauri::command]
pub async fn matrix_poll_respond(
    core: State<'_, Arc<synara_core::Core>>,
    room_id: String,
    poll_event_id: String,
    answer_ids: Vec<String>,
) -> Result<MatrixPollRespondResult, MatrixAuthCommandError> {
    crate::bridge::send_poll::poll_respond(
        core.inner().as_ref(),
        room_id,
        poll_event_id,
        answer_ids,
    )
    .await
}

#[cfg(test)]
pub(super) fn parse_thread_root_event_id(
    thread_root: Option<String>,
) -> Result<Option<OwnedEventId>, MatrixAuthCommandError> {
    synara_core::app::send::parse_thread_root_event_id(thread_root).map_err(map_send_error)
}

#[cfg(test)]
pub(super) fn parse_transaction_id(
    txn_id: Option<String>,
) -> Result<Option<OwnedTransactionId>, MatrixAuthCommandError> {
    synara_core::app::send::parse_transaction_id(txn_id).map_err(map_send_error)
}

pub(super) fn map_attachment_error(diagnostic_id: &'static str) -> MatrixAuthCommandError {
    match diagnostic_id {
        "v-send.1-attachment-empty"
        | "v-send.1-attachment-invalid-filename"
        | "v-send.1-attachment-invalid-mime"
        | "d0.4-send-text-payload-too-large"
        | "v-send.4-invalid-mention-user-id"
        | "v-send.4-mention-user-id-too-long"
        | "v-send.4-too-many-mentions"
        | "p7.4-invalid-room-id"
        | "p7.4-empty-media-handle"
        | "p7.4-file-name-cap"
        | "p7.4-file-too-large"
        | "p7.4-forbidden-handle-scheme"
        | "p7.4-forbidden-handle" => MatrixAuthCommandError::new(
            "InvalidRequest",
            "The native Matrix attachment request is invalid.",
            diagnostic_id,
        ),
        "v-send.1-attachment-too-large" | "p7.4-active-attachment-cap" => {
            MatrixAuthCommandError::new(
                "InvalidRequest",
                "The native Matrix attachment exceeds the allowed size or concurrency.",
                diagnostic_id,
            )
        }
        wedged if synara_core::app::send::is_wedged_send_diagnostic(wedged) => {
            MatrixAuthCommandError::new(
                "Unknown",
                "The native Matrix send queue is wedged in this room.",
                wedged,
            )
        }
        _ => MatrixAuthCommandError::new(
            "Unknown",
            "The native Matrix attachment could not be sent.",
            diagnostic_id,
        ),
    }
}

pub(super) fn validate_attachment_filename(
    filename: &str,
) -> Result<String, MatrixAuthCommandError> {
    let filename = filename.trim();
    if filename.is_empty() || filename.chars().count() > 255 {
        return Err(map_attachment_error("v-send.1-attachment-invalid-filename"));
    }
    if filename.contains('/') || filename.contains('\\') || filename.contains('\0') {
        return Err(map_attachment_error("v-send.1-attachment-invalid-filename"));
    }
    Ok(filename.to_owned())
}

pub(super) fn validate_attachment_mime(mime_type: &str) -> Result<Mime, MatrixAuthCommandError> {
    let mime_type = mime_type.trim();
    if mime_type.is_empty() || mime_type.len() > 255 {
        return Err(map_attachment_error("v-send.1-attachment-invalid-mime"));
    }
    mime_type
        .parse::<Mime>()
        .map_err(|_| map_attachment_error("v-send.1-attachment-invalid-mime"))
}

pub(super) fn attachment_kind_for_mime(mime: &Mime) -> AttachmentKind {
    match mime.type_() {
        mime::IMAGE => AttachmentKind::Image,
        mime::VIDEO => AttachmentKind::Video,
        mime::AUDIO => AttachmentKind::Audio,
        _ => AttachmentKind::File,
    }
}

#[cfg(test)]
/// Build validated `m.replace` replacement content for the native edit owner.
///
/// The new content is built via `message_content` (msg_type / formatted_body /
/// mentions), then wrapped with `make_replacement` so the real body/html/mentions
/// live in `m.new_content` and the fallback body is `* {plain}`. The
/// `make_replacement` helper strips any reply/thread relation and sets
/// `m.relates_to.rel_type == m.replace` with the target `event_id`.
pub(crate) fn edit_message_content(
    body: String,
    msg_type: Option<String>,
    formatted_body: Option<String>,
    mention_user_ids: Option<Vec<String>>,
    mention_room: bool,
    event_id: OwnedEventId,
) -> Result<RoomMessageEventContent, MatrixAuthCommandError> {
    synara_core::app::send::edit_message_content(
        body,
        msg_type,
        formatted_body,
        mention_user_ids,
        mention_room,
        event_id,
    )
    .map_err(|diagnostic| match diagnostic {
        "v-send.4-invalid-message-type" => MatrixAuthCommandError::new(
            "InvalidRequest",
            "The native Matrix message type is invalid.",
            diagnostic,
        ),
        "v-send.4-invalid-mention-user-id" => MatrixAuthCommandError::new(
            "InvalidRequest",
            "A native Matrix mention user ID is invalid.",
            diagnostic,
        ),
        _ => map_send_error(diagnostic),
    })
}
#[cfg(test)]
pub(super) fn parse_edit_event_id(
    event_id: String,
) -> Result<OwnedEventId, MatrixAuthCommandError> {
    synara_core::app::send::parse_edit_event_id(&event_id).map_err(map_send_error)
}
#[cfg(test)]
/// Build validated room-message content for the native composer owner.
///
/// Relation rules (V-SEND.4 + V-SEND.5):
/// - `thread_root` + `reply_to` → `m.thread` with genuine in-thread reply
///   (`is_falling_back: false`); root and reply ids may be equal when starting
///   a thread from the root event.
/// - `thread_root` only → `m.thread` without in-reply fallback.
/// - `reply_to` only → classic `m.in_reply_to` reply (no thread).
pub(crate) fn message_content(
    body: String,
    msg_type: Option<String>,
    formatted_body: Option<String>,
    mention_user_ids: Option<Vec<String>>,
    mention_room: bool,
    reply_to: Option<OwnedEventId>,
    thread_root: Option<OwnedEventId>,
) -> Result<RoomMessageEventContent, MatrixAuthCommandError> {
    synara_core::app::send::message_content(
        body,
        msg_type,
        formatted_body,
        mention_user_ids,
        mention_room,
        reply_to,
        thread_root,
    )
    .map_err(|diagnostic| match diagnostic {
        "v-send.4-invalid-message-type" => MatrixAuthCommandError::new(
            "InvalidRequest",
            "The native Matrix message type is invalid.",
            diagnostic,
        ),
        "v-send.4-invalid-mention-user-id" => MatrixAuthCommandError::new(
            "InvalidRequest",
            "A native Matrix mention user ID is invalid.",
            diagnostic,
        ),
        _ => map_send_error(diagnostic),
    })
}

#[cfg(test)]
mod attachment_staging_tests {
    use super::*;

    #[test]
    fn attachment_bytes_arrive_as_a_raw_body_and_are_taken_once() {
        let body = tauri::ipc::InvokeBody::Raw(vec![0x89, b'P', b'N', b'G']);
        let id =
            stage_attachment(attachment_stage_bytes(&body).expect("raw body")).expect("staged");
        assert!(id.starts_with("attachment-"));
        assert_eq!(
            take_staged_attachment(&id).expect("staged bytes"),
            vec![0x89, b'P', b'N', b'G']
        );
        // A second send with the same id finds nothing.
        assert_eq!(
            take_staged_attachment(&id)
                .expect_err("taken once")
                .diagnostic_id,
            "v-send.1-attachment-empty"
        );
    }

    #[test]
    fn attachment_stage_accepts_the_json_fallback_and_rejects_bad_bodies() {
        // Tauri's postMessage IPC fallback cannot carry raw bodies.
        let json = tauri::ipc::InvokeBody::Json(serde_json::json!([1, 2, 3]));
        assert_eq!(
            attachment_stage_bytes(&json).expect("json bytes"),
            vec![1, 2, 3]
        );
        let empty = tauri::ipc::InvokeBody::Raw(Vec::new());
        assert_eq!(
            attachment_stage_bytes(&empty)
                .expect_err("empty")
                .diagnostic_id,
            "v-send.1-attachment-empty"
        );
        let object = tauri::ipc::InvokeBody::Json(serde_json::json!({ "bytes": [1] }));
        assert!(attachment_stage_bytes(&object).is_err());
        let too_large = tauri::ipc::InvokeBody::Raw(vec![0; MAX_ATTACHMENT_IPC_BYTES + 1]);
        assert_eq!(
            attachment_stage_bytes(&too_large)
                .expect_err("too large")
                .diagnostic_id,
            "v-send.1-attachment-too-large"
        );
    }

    #[test]
    fn send_attachment_takes_a_staged_id_not_a_byte_array() {
        let source = include_str!("product_commands.rs");
        let send = source
            .split("pub async fn matrix_send_attachment(")
            .nth(1)
            .and_then(|rest| rest.split(") -> Result").next())
            .expect("matrix_send_attachment arguments");
        assert!(send.contains("staged_id: String"));
        assert!(!send.contains("Vec<u8>"));
    }
}

/// Slash commands the user may use in this room whose name or alias starts
/// with `prefix`, from the shared composer core.
#[tauri::command]
pub async fn matrix_composer_command_suggestions(
    core: State<'_, Arc<synara_core::Core>>,
    room_id: String,
    prefix: String,
) -> Result<Vec<synara_core::app::composer::CommandSuggestion>, MatrixAuthCommandError> {
    crate::bridge::composer::command_suggestions(core.inner().as_ref(), room_id, prefix).await
}

/// Run what the composer holds (`/kick @a:b`, `/me waves`, …). Message
/// commands come back for the composer to send with its reply and thread.
#[tauri::command]
pub async fn matrix_composer_run_command(
    core: State<'_, Arc<synara_core::Core>>,
    room_id: String,
    text: String,
    confirmed: Option<bool>,
) -> Result<synara_core::app::composer::ComposerRunResponse, MatrixAuthCommandError> {
    crate::bridge::composer::run_command(
        core.inner().as_ref(),
        room_id,
        text,
        confirmed.unwrap_or(false),
    )
    .await
}

/// Mentions typed out as "@Name" that name exactly one of `members`.
#[tauri::command]
pub async fn matrix_composer_resolve_mentions(
    core: State<'_, Arc<synara_core::Core>>,
    text: String,
    members: Vec<synara_core::app::composer::MentionCandidate>,
    own_user_id: String,
) -> Result<Vec<synara_core::app::composer::TypedMention>, MatrixAuthCommandError> {
    Ok(crate::bridge::composer::resolve_mentions(
        core.inner().as_ref(),
        text,
        members,
        own_user_id,
    ))
}
