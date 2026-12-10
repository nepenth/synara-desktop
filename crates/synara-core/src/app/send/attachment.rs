//! Live room attachment send. Bytes stay method arguments, never Core JSON.

use std::time::Duration;

use matrix_sdk::attachment::{AttachmentConfig, AttachmentInfo, BaseAudioInfo};
use matrix_sdk::room::reply::{EnforceThread, Reply as AttachmentReply};
use matrix_sdk::ruma::events::room::message::{
    AddMentions, ReplyWithinThread, TextMessageEventContent,
};
use matrix_sdk::ruma::UInt;
use matrix_sdk::Client;
use mime::Mime;

use super::text::{
    parse_reply_event_id, parse_send_room_id, parse_thread_root_event_id, parse_transaction_id,
    validate_outbound_text_payload, validated_mentions,
};
use super::MatrixSendRoomAttachmentResult;

/// Same IPC cap as desktop composer attachments (`MAX_ATTACHMENT_IPC_BYTES`).
pub const MAX_ATTACHMENT_UPLOAD_BYTES: usize = 32 * 1024 * 1024;
/// Upper bound for MSC1767 waveform peak samples accepted from a shell.
pub const MAX_VOICE_WAVEFORM_SAMPLES: usize = 256;

/// Optional MSC3245 / MSC1767 voice-message metadata.
#[derive(Debug, Clone, Default)]
pub struct VoiceAttachmentInfo {
    pub duration_ms: Option<u64>,
    /// Normalized amplitudes in `0.0..=1.0`.
    pub waveform: Option<Vec<f32>>,
}

/// Complete native attachment-send intent after crossing a shell ABI boundary.
///
/// Keeping the fields together prevents internal forwarding layers from
/// accidentally reordering caption, relation, transaction, or mention data.
#[derive(Debug)]
pub struct SendRoomAttachmentRequest {
    pub room_id: String,
    pub filename: String,
    pub mime_type: String,
    pub payload: Vec<u8>,
    pub caption: Option<String>,
    pub formatted_caption: Option<String>,
    pub reply_to: Option<String>,
    pub thread_root: Option<String>,
    pub transaction_id: Option<String>,
    pub mention_user_ids: Option<Vec<String>>,
    pub mention_room: bool,
    pub voice: Option<VoiceAttachmentInfo>,
}

pub fn validate_attachment_filename(filename: &str) -> Result<&str, &'static str> {
    let filename = filename.trim();
    if filename.is_empty() || filename.chars().count() > 255 {
        return Err("v-send.1-attachment-invalid-filename");
    }
    if filename.contains('/') || filename.contains('\\') || filename.contains('\0') {
        return Err("v-send.1-attachment-invalid-filename");
    }
    Ok(filename)
}

pub fn validate_attachment_mime(mime_type: &str) -> Result<Mime, &'static str> {
    let mime_type = mime_type.trim();
    if mime_type.is_empty() || mime_type.len() > 255 {
        return Err("v-send.1-attachment-invalid-mime");
    }
    mime_type
        .parse::<Mime>()
        .map_err(|_| "v-send.1-attachment-invalid-mime")
}

#[allow(clippy::too_many_arguments)]
pub fn attachment_config(
    caption: Option<String>,
    formatted_caption: Option<String>,
    reply_to: Option<matrix_sdk::ruma::OwnedEventId>,
    thread_root: Option<matrix_sdk::ruma::OwnedEventId>,
    transaction_id: Option<matrix_sdk::ruma::OwnedTransactionId>,
    mention_user_ids: Option<Vec<String>>,
    mention_room: bool,
) -> Result<AttachmentConfig, &'static str> {
    let caption = attachment_caption(caption, formatted_caption)?;
    let reply = attachment_reply(reply_to, thread_root);
    let mentions = validated_mentions(mention_user_ids, mention_room)?;
    let config = AttachmentConfig::new()
        .caption(caption)
        .mentions(Some(mentions))
        .reply(reply);
    Ok(match transaction_id {
        Some(transaction_id) => config.txn_id(transaction_id),
        None => config,
    })
}

/// Normalize caller-supplied voice waveform samples into bounded `0.0..=1.0` values.
pub fn normalize_voice_waveform(samples: Vec<f32>) -> Option<Vec<f32>> {
    let normalized: Vec<f32> = samples
        .into_iter()
        .take(MAX_VOICE_WAVEFORM_SAMPLES)
        .map(|value| {
            if value.is_finite() {
                value.clamp(0.0, 1.0)
            } else {
                0.0
            }
        })
        .collect();
    (!normalized.is_empty()).then_some(normalized)
}

/// Attach MSC3245 voice-message metadata (`org.matrix.msc3245.voice` +
/// `org.matrix.msc1767.audio`) onto an `AttachmentConfig`.
pub fn with_voice_info(
    config: AttachmentConfig,
    size_bytes: u64,
    voice: Option<VoiceAttachmentInfo>,
) -> AttachmentConfig {
    let Some(voice) = voice else {
        return config;
    };
    let info = BaseAudioInfo {
        duration: voice.duration_ms.map(Duration::from_millis),
        size: UInt::try_from(size_bytes).ok(),
        waveform: voice.waveform.and_then(normalize_voice_waveform),
    };
    config.info(AttachmentInfo::Voice(info))
}

pub fn attachment_caption(
    caption: Option<String>,
    formatted_caption: Option<String>,
) -> Result<Option<TextMessageEventContent>, &'static str> {
    let caption = caption.filter(|value| !value.trim().is_empty());
    let formatted_caption = formatted_caption.filter(|value| !value.trim().is_empty());
    if caption.is_none() && formatted_caption.is_some() {
        return Err("v-send.1-attachment-formatted-caption-without-caption");
    }
    validate_outbound_text_payload(
        caption.as_deref().unwrap_or_default(),
        formatted_caption.as_deref(),
    )?;
    match (caption, formatted_caption) {
        (Some(body), Some(html)) => Ok(Some(TextMessageEventContent::html(body, html))),
        (Some(body), None) => Ok(Some(TextMessageEventContent::plain(body))),
        (None, Some(_)) => unreachable!("orphan formatted caption rejected above"),
        (None, None) => Ok(None),
    }
}

pub fn attachment_reply(
    reply_to: Option<matrix_sdk::ruma::OwnedEventId>,
    thread_root: Option<matrix_sdk::ruma::OwnedEventId>,
) -> Option<AttachmentReply> {
    match (thread_root, reply_to) {
        // The SDK derives the authoritative thread root from the selected
        // event. ReplyWithinThread::Yes preserves that selected event as
        // m.in_reply_to instead of degrading this into a root-only thread send.
        (Some(_root), Some(reply)) => Some(AttachmentReply {
            event_id: reply,
            enforce_thread: EnforceThread::Threaded(ReplyWithinThread::Yes),
            add_mentions: AddMentions::Yes,
        }),
        (Some(root), None) => Some(AttachmentReply {
            event_id: root,
            enforce_thread: EnforceThread::Threaded(ReplyWithinThread::No),
            add_mentions: AddMentions::No,
        }),
        (None, Some(reply)) => Some(AttachmentReply {
            event_id: reply,
            enforce_thread: EnforceThread::MaybeThreaded,
            add_mentions: AddMentions::Yes,
        }),
        (None, None) => None,
    }
}

fn replace_webm_extension_with_ogg(filename: &str) -> String {
    let trimmed = filename.trim();
    if let Some((stem, ext)) = trimmed.rsplit_once('.') {
        if !stem.is_empty() && ext.eq_ignore_ascii_case("webm") {
            return format!("{stem}.ogg");
        }
    }
    if trimmed
        .rsplit_once('.')
        .is_some_and(|(stem, ext)| !stem.is_empty() && ext.eq_ignore_ascii_case("ogg"))
    {
        trimmed.to_owned()
    } else {
        format!("{trimmed}.ogg")
    }
}

/// Losslessly remux WebM/Opus voice recordings (produced by browser
/// `MediaRecorder` fallbacks) into standard Matrix MSC3245 RFC 7845 Ogg/Opus
/// before upload so STT backends and other Matrix clients receive a canonical
/// `audio/ogg` voice message. Non-voice attachments and non-Opus WebM payloads
/// pass through untouched; corrupt Opus WebM payloads fail closed rather than
/// uploading undecodable voice notes.
pub(crate) fn normalize_voice_attachment_container(
    filename: &str,
    mime_type: Mime,
    payload: Vec<u8>,
    is_voice: bool,
) -> Result<(String, Mime, Vec<u8>), &'static str> {
    if is_voice && crate::app::audio_container::is_webm_container(&payload) {
        match crate::app::audio_container::webm_opus_to_ogg(&payload) {
            Ok(ogg) => {
                let ogg_mime = "audio/ogg"
                    .parse::<Mime>()
                    .expect("static audio/ogg MIME type is valid");
                return Ok((replace_webm_extension_with_ogg(filename), ogg_mime, ogg));
            }
            Err("audio-remux-webm-not-opus") => {
                // Non-Opus WebM (e.g. Vorbis): leave unmodified.
            }
            Err(_) => {
                return Err("v-send.1-voice-remux-failed");
            }
        }
    }
    Ok((filename.to_owned(), mime_type, payload))
}

pub async fn send_room_attachment(
    client: &Client,
    request: SendRoomAttachmentRequest,
) -> Result<MatrixSendRoomAttachmentResult, &'static str> {
    let parsed_room =
        parse_send_room_id(&request.room_id).map_err(|_| "v-send.1-attachment-invalid-room")?;
    let reply_to =
        parse_reply_event_id(request.reply_to).map_err(|_| "v-send.1-attachment-invalid-reply")?;
    let thread_root = parse_thread_root_event_id(request.thread_root)
        .map_err(|_| "v-send.1-attachment-invalid-thread-root")?;
    let transaction_id = parse_transaction_id(request.transaction_id)
        .map_err(|_| "v-send.1-attachment-invalid-transaction-id")?;
    let filename = validate_attachment_filename(&request.filename)?;
    let mime_type = validate_attachment_mime(&request.mime_type)?;
    if request.payload.is_empty() {
        return Err("v-send.1-attachment-empty");
    }
    if request.payload.len() > MAX_ATTACHMENT_UPLOAD_BYTES {
        return Err("v-send.1-attachment-too-large");
    }
    let room = client
        .get_room(&parsed_room)
        .ok_or("v-send.1-attachment-room-not-found")?;
    let (filename, mime_type, payload) = normalize_voice_attachment_container(
        filename,
        mime_type,
        request.payload,
        request.voice.is_some(),
    )?;
    let size_bytes = payload.len() as u64;
    let config = with_voice_info(
        attachment_config(
            request.caption,
            request.formatted_caption,
            reply_to,
            thread_root,
            transaction_id,
            request.mention_user_ids,
            request.mention_room,
        )?,
        size_bytes,
        request.voice,
    );
    let outcome = super::queued_send_outcome(
        super::send_attachment_via_room_queue(&room, &filename, mime_type, payload, config).await,
    )
    .map_err(|error| {
        if error.wedged {
            // Cause-specific: `d0.4-send-queue-wedged-too-large`, …
            error.diagnostic_id
        } else {
            "v-send.1-attachment-sdk-failed"
        }
    })?;
    // A still-queued upload keeps going in the SDK; reporting it as failed
    // made the user attach it again and post a duplicate.
    Ok(MatrixSendRoomAttachmentResult {
        event_id: outcome.event_id(),
        local_txn_id: outcome.transaction_id(),
        status: outcome.send_status(),
    })
}

#[cfg(test)]
mod tests {
    use matrix_sdk::room::reply::EnforceThread;
    use matrix_sdk::ruma::{
        event_id,
        events::room::message::{AddMentions, ReplyWithinThread},
    };

    use super::{
        super::MAX_OUTBOUND_TEXT_PAYLOAD_BYTES, attachment_caption, attachment_config,
        attachment_reply, normalize_voice_attachment_container, normalize_voice_waveform,
        with_voice_info, VoiceAttachmentInfo, MAX_VOICE_WAVEFORM_SAMPLES,
    };

    #[test]
    fn attachment_caption_preserves_plain_and_formatted_content() {
        let plain = attachment_caption(Some("plain".to_owned()), None)
            .expect("plain caption")
            .expect("caption content");
        assert_eq!(plain.body, "plain");
        assert!(plain.formatted.is_none());

        let html = attachment_caption(
            Some("plain".to_owned()),
            Some("<strong>plain</strong>".to_owned()),
        )
        .expect("formatted caption")
        .expect("caption content");
        assert_eq!(html.body, "plain");
        assert_eq!(
            html.formatted
                .as_ref()
                .map(|formatted| formatted.body.as_str()),
            Some("<strong>plain</strong>")
        );
    }

    #[test]
    fn attachment_caption_rejects_orphan_formatted_body() {
        assert!(matches!(
            attachment_caption(None, Some("<b>orphan</b>".to_owned())),
            Err("v-send.1-attachment-formatted-caption-without-caption")
        ));
    }

    #[test]
    fn attachment_caption_uses_shared_combined_utf8_payload_budget() {
        let plain_at_limit = "🙂".repeat(MAX_OUTBOUND_TEXT_PAYLOAD_BYTES / "🙂".len());
        assert_eq!(plain_at_limit.len(), MAX_OUTBOUND_TEXT_PAYLOAD_BYTES);
        assert!(attachment_caption(Some(plain_at_limit), None).is_ok());

        let plain_over_limit = format!(
            "{}x",
            "🙂".repeat(MAX_OUTBOUND_TEXT_PAYLOAD_BYTES / "🙂".len())
        );
        assert_eq!(plain_over_limit.len(), MAX_OUTBOUND_TEXT_PAYLOAD_BYTES + 1);
        assert_eq!(
            attachment_caption(Some(plain_over_limit), None)
                .expect_err("oversized plain attachment caption must be rejected"),
            "d0.4-send-text-payload-too-large"
        );

        let body = "caption";
        let formatted_at_limit = "x".repeat(MAX_OUTBOUND_TEXT_PAYLOAD_BYTES - body.len());
        assert!(attachment_caption(Some(body.to_owned()), Some(formatted_at_limit)).is_ok());

        let formatted_over_limit = "x".repeat(MAX_OUTBOUND_TEXT_PAYLOAD_BYTES - body.len() + 1);
        assert_eq!(
            attachment_caption(Some(body.to_owned()), Some(formatted_over_limit))
                .expect_err("oversized combined attachment caption must be rejected"),
            "d0.4-send-text-payload-too-large"
        );
    }

    #[test]
    fn attachment_reply_encodes_reply_and_thread_cases() {
        let root = event_id!("$root:example.org").to_owned();
        let reply = event_id!("$reply:example.org").to_owned();

        let thread = attachment_reply(None, Some(root.clone())).expect("thread relation");
        assert_eq!(thread.event_id, root);
        assert_eq!(
            thread.enforce_thread,
            EnforceThread::Threaded(ReplyWithinThread::No)
        );

        let thread_reply = attachment_reply(
            Some(reply.clone()),
            Some(event_id!("$root:example.org").to_owned()),
        )
        .expect("thread reply relation");
        assert_eq!(thread_reply.event_id, reply);
        assert_eq!(
            thread_reply.enforce_thread,
            EnforceThread::Threaded(ReplyWithinThread::Yes)
        );
        assert_eq!(thread_reply.add_mentions, AddMentions::Yes);

        let reply = attachment_reply(Some(event_id!("$reply:example.org").to_owned()), None)
            .expect("reply relation");
        assert_eq!(reply.enforce_thread, EnforceThread::MaybeThreaded);
    }

    #[test]
    fn attachment_config_preserves_transaction_and_validated_mentions() {
        let config = attachment_config(
            Some("caption".to_owned()),
            Some("<b>caption</b>".to_owned()),
            None,
            None,
            Some("stable-client-transaction".into()),
            Some(vec!["@alice:example.org".to_owned()]),
            true,
        )
        .expect("valid attachment config");
        assert_eq!(
            config.txn_id.as_deref().map(|value| value.as_str()),
            Some("stable-client-transaction")
        );
        let mentions = config.mentions.expect("mentions");
        assert!(mentions.room);
        assert!(mentions
            .user_ids
            .iter()
            .any(|user_id| user_id.as_str() == "@alice:example.org"));
        assert!(attachment_config(
            None,
            None,
            None,
            None,
            None,
            Some(vec!["invalid".into()]),
            false,
        )
        .is_err());
    }

    #[test]
    fn normalize_voice_waveform_clamps_sanitizes_and_bounds() {
        assert_eq!(normalize_voice_waveform(vec![]), None);
        assert_eq!(
            normalize_voice_waveform(vec![-0.5, 0.25, 1.5, f32::NAN, f32::INFINITY]),
            Some(vec![0.0, 0.25, 1.0, 0.0, 0.0])
        );
        let oversized = vec![0.5; MAX_VOICE_WAVEFORM_SAMPLES + 32];
        let capped = normalize_voice_waveform(oversized).expect("capped waveform");
        assert_eq!(capped.len(), MAX_VOICE_WAVEFORM_SAMPLES);
    }

    #[test]
    fn with_voice_info_attaches_msc3245_voice_metadata() {
        let base = attachment_config(None, None, None, None, None, None, false)
            .expect("base attachment config");
        let configured = with_voice_info(
            base,
            4096,
            Some(VoiceAttachmentInfo {
                duration_ms: Some(3_500),
                waveform: Some(vec![0.1, 0.8, 0.4]),
            }),
        );
        match configured.info {
            Some(matrix_sdk::attachment::AttachmentInfo::Voice(info)) => {
                assert_eq!(info.duration, Some(std::time::Duration::from_millis(3_500)));
                assert_eq!(info.size.map(u64::from), Some(4096));
                assert_eq!(info.waveform, Some(vec![0.1, 0.8, 0.4]));
            }
            other => panic!("expected AttachmentInfo::Voice, got {other:?}"),
        }
    }

    #[test]
    fn normalize_voice_attachment_container_remuxes_webm_opus_voice_only() {
        fn elem(id: &[u8], payload: &[u8]) -> Vec<u8> {
            let mut out = Vec::from(id);
            out.push((payload.len() as u8) | 0x80);
            out.extend_from_slice(payload);
            out
        }
        let mut opus_head = Vec::from(&b"OpusHead"[..]);
        opus_head.extend_from_slice(&[1, 1, 0x38, 0x01, 0x80, 0xBB, 0x00, 0x00, 0, 0, 0]);
        let mut track_entry = Vec::new();
        track_entry.extend_from_slice(&elem(&[0xD7], &[1]));
        track_entry.extend_from_slice(&elem(&[0x83], &[2]));
        track_entry.extend_from_slice(&elem(&[0x86], b"A_OPUS"));
        track_entry.extend_from_slice(&elem(&[0x63, 0xA2], &opus_head));
        let tracks = elem(&[0x16, 0x54, 0xAE, 0x6B], &elem(&[0xAE], &track_entry));
        let block = elem(&[0xA3], &[0x81, 0x00, 0x00, 0x80, 0x98, 0x01, 0x02, 0x03]);
        let cluster = elem(&[0x1F, 0x43, 0xB6, 0x75], &block);
        let mut seg_body = Vec::new();
        seg_body.extend_from_slice(&tracks);
        seg_body.extend_from_slice(&cluster);
        let mut webm = elem(&[0x1A, 0x45, 0xDF, 0xA3], &elem(&[0x42, 0x82], b"webm"));
        webm.extend_from_slice(&elem(&[0x18, 0x53, 0x80, 0x67], &seg_body));

        let webm_mime: mime::Mime = "audio/webm".parse().unwrap();

        // Voice attachment: losslessly remuxed to Ogg/Opus.
        let (name, mime, bytes) = normalize_voice_attachment_container(
            "voice-message.webm",
            webm_mime.clone(),
            webm.clone(),
            true,
        )
        .expect("valid webm/opus voice remux");
        assert_eq!(name, "voice-message.ogg");
        assert_eq!(mime.essence_str(), "audio/ogg");
        assert!(crate::app::audio_container::is_ogg_container(&bytes));

        // Non-voice WebM attachment: untouched.
        let (plain_name, plain_mime, plain_bytes) = normalize_voice_attachment_container(
            "clip.webm",
            webm_mime.clone(),
            webm.clone(),
            false,
        )
        .expect("non-voice webm passes through");
        assert_eq!(plain_name, "clip.webm");
        assert_eq!(plain_mime.essence_str(), "audio/webm");
        assert_eq!(plain_bytes, webm);

        // Corrupt WebM voice payload: fails closed rather than uploading broken WebM.
        let malformed = vec![0x1A, 0x45, 0xDF, 0xA3, 0x00, 0x01];
        assert_eq!(
            normalize_voice_attachment_container("voice-message.webm", webm_mime, malformed, true,),
            Err("v-send.1-voice-remux-failed")
        );
    }
}
