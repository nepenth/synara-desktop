//! Shared policy for time-bounded agent approval actions.
//!
//! Presentation belongs to each client. Classification, expiry, allowed
//! background actions, and terminal-decision semantics live here so an OS
//! notification cannot bypass the in-app approval contract.

use serde::{Deserialize, Serialize};

pub const AGENT_APPROVAL_TTL_MS: u64 = 5 * 60 * 1000;
pub const AGENT_APPROVAL_MIN_TTL_MS: u64 = 5_000;
pub const AGENT_APPROVAL_MAX_TTL_MS: u64 = 24 * 60 * 60 * 1000;
pub const AGENT_APPROVAL_MAX_BODY_CHARS: usize = 100_000;
pub const AGENT_APPROVAL_ACTION_APPROVE_ONCE: &str = "agent-approval.approve-once";
pub const AGENT_APPROVAL_ACTION_APPROVE_SESSION: &str = "agent-approval.approve-session";
pub const AGENT_APPROVAL_ACTION_APPROVE_ALWAYS: &str = "agent-approval.approve-always";
pub const AGENT_APPROVAL_ACTION_DENY: &str = "agent-approval.deny";
pub const AGENT_APPROVAL_REACTION_APPROVE_ONCE: &str = "✅";
pub const AGENT_APPROVAL_REACTION_APPROVE_SESSION: &str = "🌀";
pub const AGENT_APPROVAL_REACTION_APPROVE_ALWAYS: &str = "♾️";
pub const AGENT_APPROVAL_REACTION_APPROVE_ALWAYS_TEXT: &str = "♾";
pub const AGENT_APPROVAL_REACTION_DENY: &str = "❌";
pub const AGENT_APPROVAL_REACTION_DENY_ALTERNATE: &str = "❎";
pub const AGENT_APPROVAL_TERMINAL_REACTIONS: [&str; 6] = [
    AGENT_APPROVAL_REACTION_APPROVE_ONCE,
    AGENT_APPROVAL_REACTION_APPROVE_SESSION,
    AGENT_APPROVAL_REACTION_APPROVE_ALWAYS,
    AGENT_APPROVAL_REACTION_APPROVE_ALWAYS_TEXT,
    AGENT_APPROVAL_REACTION_DENY,
    AGENT_APPROVAL_REACTION_DENY_ALTERNATE,
];

const APPROVAL_HEADINGS: [&str; 9] = [
    "approval required: dangerous command",
    "dangerous command requires approval",
    "hermes wants to run a command that needs your ok",
    "hermes wants to schedule a job",
    "hermes wants to schedule these jobs",
    "hermes wants to change a scheduled job",
    "hermes wants to start a paid video",
    "smart deny — owner override for one operation",
    "smart deny - owner override for one operation",
];

fn normalized_approval_heading(body: &str) -> Option<String> {
    let first_line = body.lines().find(|line| !line.trim().is_empty())?;
    let normalized = first_line
        .split_whitespace()
        .collect::<Vec<_>>()
        .join(" ")
        .to_lowercase();
    let normalized = normalized
        .trim_start_matches(['⚠', '️', ' ', '*'])
        .trim_end_matches([' ', '*', ':'])
        .trim();
    Some(normalized.to_owned())
}

pub fn is_agent_approval_prompt(body: &str) -> bool {
    if body.chars().count() > AGENT_APPROVAL_MAX_BODY_CHARS {
        return false;
    }
    normalized_approval_heading(body)
        .is_some_and(|heading| APPROVAL_HEADINGS.contains(&heading.as_str()))
}

fn contains_smart_deny_outside_fence(body: &str) -> bool {
    let mut in_fence = false;
    for line in body.lines() {
        let trimmed = line.trim_start();
        if trimmed.starts_with("```") {
            in_fence = !in_fence;
            continue;
        }
        if !in_fence && trimmed.to_ascii_lowercase().contains("smart deny") {
            return true;
        }
    }
    false
}

pub fn agent_approval_prompt_title(body: &str) -> &'static str {
    match normalized_approval_heading(body).as_deref() {
        Some("hermes wants to schedule a job") => "Approval Required: Scheduled Job",
        Some("hermes wants to schedule these jobs") => "Approval Required: Scheduled Jobs",
        Some("hermes wants to change a scheduled job") => "Approval Required: Schedule Change",
        Some("hermes wants to start a paid video") => "Approval Required: Paid Video",
        Some("smart deny — owner override for one operation")
        | Some("smart deny - owner override for one operation") => {
            "Approval Required: Smart DENY Override"
        }
        _ if contains_smart_deny_outside_fence(body) => "Approval Required: Smart DENY Override",
        _ => "Approval Required: Dangerous Command",
    }
}

fn is_reason_terminator(line: &str) -> bool {
    strip_reason_prefix(line).is_some()
}

fn strip_reason_prefix(line: &str) -> Option<&str> {
    for prefix in ["why it was flagged:", "reason:"] {
        if line.len() >= prefix.len()
            && line.is_char_boundary(prefix.len())
            && line[..prefix.len()].eq_ignore_ascii_case(prefix)
        {
            return Some(&line[prefix.len()..]);
        }
    }
    None
}

/// Parse the approval timeout window advertised by upstream Hermes in the
/// prompt's deadline line (e.g. `"If you don't answer within 15 minutes it
/// will NOT run."`). Falls back to `AGENT_APPROVAL_TTL_MS` (5 minutes).
pub fn parse_agent_approval_ttl_ms(body: &str) -> u64 {
    let mut in_fence = false;
    for line in body.lines() {
        let trimmed = line.trim_start();
        if trimmed.starts_with("```") {
            in_fence = !in_fence;
            continue;
        }
        if in_fence {
            continue;
        }
        let lower = trimmed.to_ascii_lowercase();
        let mentions_deadline = lower.contains("if you don't answer within ")
            || lower.contains("if you don\u{2019}t answer within ");
        if !mentions_deadline {
            continue;
        }
        let mut search = lower.as_str();
        while let Some(pos) = search.find("within ") {
            let after = search[pos + "within ".len()..].trim_start();
            let mut parts = after.split_whitespace();
            if let (Some(raw_num), Some(raw_unit)) = (parts.next(), parts.next()) {
                let unit = raw_unit.trim_end_matches(|ch: char| !ch.is_ascii_alphabetic());
                if let Ok(amount) = raw_num.parse::<u64>() {
                    if amount > 0 {
                        let factor = match unit {
                            "second" | "seconds" | "sec" | "secs" => Some(1_000_u64),
                            "minute" | "minutes" | "min" | "mins" => Some(60_000_u64),
                            "hour" | "hours" | "hr" | "hrs" => Some(3_600_000_u64),
                            _ => None,
                        };
                        if let Some(ms_per_unit) = factor {
                            return amount
                                .saturating_mul(ms_per_unit)
                                .clamp(AGENT_APPROVAL_MIN_TTL_MS, AGENT_APPROVAL_MAX_TTL_MS);
                        }
                    }
                }
            }
            search = &search[pos + "within ".len()..];
        }
    }
    AGENT_APPROVAL_TTL_MS
}

/// Determine which actions Hermes actually offered on a prompt card so
/// presenters never show Approve buttons on Deny-only or Smart DENY cards,
/// and Core rejects actions the card did not offer.
pub fn offered_agent_approval_actions(body: &str) -> Vec<&'static str> {
    let lower = body.to_lowercase();
    if lower.contains("only deny is offered") {
        return vec![AGENT_APPROVAL_ACTION_DENY];
    }
    let is_smart_deny = lower.contains("smart deny");

    let mut has_once = false;
    let mut has_session = false;
    let mut has_always = false;
    let mut has_deny = false;
    let mut saw_legend = false;

    for line in body.lines() {
        let trimmed = line.trim();
        let line_lower = trimmed.to_lowercase();
        let is_legend_line = trimmed.starts_with("✅ =")
            || trimmed.starts_with("🌀 =")
            || trimmed.starts_with("♾️ =")
            || trimmed.starts_with("♾ =")
            || trimmed.starts_with("❌ =")
            || trimmed.starts_with("❎ =")
            || line_lower.starts_with("reactions:");
        if !is_legend_line {
            continue;
        }
        saw_legend = true;
        if trimmed.contains('✅') {
            has_once = true;
        }
        if trimmed.contains('🌀') {
            has_session = true;
        }
        if trimmed.contains('♾') {
            has_always = true;
        }
        if trimmed.contains('❌') || trimmed.contains('❎') {
            has_deny = true;
        }
    }

    if saw_legend {
        let mut actions = Vec::with_capacity(4);
        if has_once {
            actions.push(AGENT_APPROVAL_ACTION_APPROVE_ONCE);
        }
        if has_session && !is_smart_deny {
            actions.push(AGENT_APPROVAL_ACTION_APPROVE_SESSION);
        }
        if has_always && !is_smart_deny {
            actions.push(AGENT_APPROVAL_ACTION_APPROVE_ALWAYS);
        }
        if has_deny {
            actions.push(AGENT_APPROVAL_ACTION_DENY);
        }
        if !actions.is_empty() {
            return actions;
        }
    }

    if is_smart_deny {
        return vec![
            AGENT_APPROVAL_ACTION_APPROVE_ONCE,
            AGENT_APPROVAL_ACTION_DENY,
        ];
    }

    let has_reply_line = lower.lines().any(|line| {
        let trimmed = line.trim();
        trimmed.starts_with("reply ")
            && (trimmed.contains("!approve")
                || trimmed.contains("/approve")
                || trimmed.contains("!deny")
                || trimmed.contains("/deny"))
    });
    if has_reply_line {
        let mut actions = Vec::with_capacity(4);
        if lower.contains("!approve") || lower.contains("/approve") {
            actions.push(AGENT_APPROVAL_ACTION_APPROVE_ONCE);
        }
        if lower.contains("approve session") {
            actions.push(AGENT_APPROVAL_ACTION_APPROVE_SESSION);
        }
        if lower.contains("approve always") {
            actions.push(AGENT_APPROVAL_ACTION_APPROVE_ALWAYS);
        }
        actions.push(AGENT_APPROVAL_ACTION_DENY);
        return actions;
    }

    vec![
        AGENT_APPROVAL_ACTION_APPROVE_ONCE,
        AGENT_APPROVAL_ACTION_APPROVE_ALWAYS,
        AGENT_APPROVAL_ACTION_DENY,
    ]
}

/// Classify a prompt only when it came from another Matrix account.
///
/// Hermes does not currently attach a signed, machine-readable approval marker
/// or bot identity to the event. This is therefore the strongest client-side
/// eligibility rule available from the Matrix event itself: exact prompt
/// structure, a remote event resolved by the Core owner, and a sender distinct
/// from the account that will make the decision. Hermes remains the authority
/// that binds a reaction to a live pending command and rejects unauthorized or
/// spoofed events.
pub fn is_eligible_agent_approval_prompt(
    body: &str,
    prompt_sender_id: &str,
    current_user_id: &str,
) -> bool {
    !prompt_sender_id.is_empty()
        && !current_user_id.is_empty()
        && prompt_sender_id != current_user_id
        && is_agent_approval_prompt(body)
}

#[cfg_attr(feature = "ts-export", derive(ts_rs::TS), ts(export))]
#[derive(Debug, Clone, Copy, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "snake_case")]
pub enum AgentApprovalDecisionStatus {
    Applied,
    AlreadyDecided,
}

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub struct AgentApprovalPlan<'a> {
    pub status: AgentApprovalDecisionStatus,
    pub reaction: Option<&'a str>,
}

/// Shared classification for inbox presentation and authoritative submission.
/// Expired history can remain visible; the planner rejects it before sending.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub struct AgentApprovalClassification {
    pub expires_at: u64,
    pub expired: bool,
    pub decided: bool,
}

pub fn classify_agent_approval<'a>(
    body: &str,
    prompt_sender_id: &str,
    current_user_id: &str,
    origin_server_ts: u64,
    now_ms: u64,
    existing_reactions: impl IntoIterator<Item = (&'a str, bool)>,
) -> Result<AgentApprovalClassification, &'static str> {
    if !is_eligible_agent_approval_prompt(body, prompt_sender_id, current_user_id) {
        return Err("agent-approval-prompt-invalid");
    }
    if origin_server_ts == 0 || origin_server_ts > now_ms.saturating_add(60_000) {
        return Err("agent-approval-timestamp-invalid");
    }
    let ttl_ms = parse_agent_approval_ttl_ms(body);
    Ok(AgentApprovalClassification {
        expires_at: origin_server_ts.saturating_add(ttl_ms),
        expired: now_ms.saturating_sub(origin_server_ts) >= ttl_ms,
        decided: existing_reactions
            .into_iter()
            .any(|(key, own)| own && AGENT_APPROVAL_TERMINAL_REACTIONS.contains(&key)),
    })
}

/// Validate an approval action against authoritative event state.
///
/// `existing_reactions` identifies whether each aggregate belongs to the
/// current account. Hermes seeds all three choices as bot-owned reactions, so
/// counts from other senders are not decisions. Once this account has decided on any
/// client, another notification action must not add a contradictory decision.
/// Platforms must keep approve-always off OS notification surfaces; Core accepts
/// it here only because confirmed in-app decisions use this same owner route.
pub fn plan_agent_approval<'a, 'b>(
    action_id: &'a str,
    body: &str,
    prompt_sender_id: &str,
    current_user_id: &str,
    origin_server_ts: u64,
    now_ms: u64,
    existing_reactions: impl IntoIterator<Item = (&'b str, bool)>,
) -> Result<AgentApprovalPlan<'a>, &'static str> {
    let reaction = match action_id {
        AGENT_APPROVAL_ACTION_APPROVE_ONCE => AGENT_APPROVAL_REACTION_APPROVE_ONCE,
        AGENT_APPROVAL_ACTION_APPROVE_SESSION => AGENT_APPROVAL_REACTION_APPROVE_SESSION,
        AGENT_APPROVAL_ACTION_APPROVE_ALWAYS => AGENT_APPROVAL_REACTION_APPROVE_ALWAYS,
        AGENT_APPROVAL_ACTION_DENY => AGENT_APPROVAL_REACTION_DENY,
        _ => return Err("agent-approval-action-unsupported"),
    };
    let classification = classify_agent_approval(
        body,
        prompt_sender_id,
        current_user_id,
        origin_server_ts,
        now_ms,
        existing_reactions,
    )?;
    if classification.expired {
        return Err("agent-approval-expired");
    }
    if classification.decided {
        return Ok(AgentApprovalPlan {
            status: AgentApprovalDecisionStatus::AlreadyDecided,
            reaction: None,
        });
    }
    if !offered_agent_approval_actions(body).contains(&action_id) {
        return Err("agent-approval-action-not-offered");
    }
    Ok(AgentApprovalPlan {
        status: AgentApprovalDecisionStatus::Applied,
        reaction: Some(reaction),
    })
}

pub const AGENT_APPROVAL_HISTORY_SUMMARY_MAX_CHARS: usize = 240;

fn collapse_whitespace(value: &str) -> String {
    value.split_whitespace().collect::<Vec<_>>().join(" ")
}

fn is_disallowed_summary_char(ch: char) -> bool {
    ch.is_control()
        || matches!(
            ch,
            '\u{00AD}'
                | '\u{061C}'
                | '\u{180E}'
                | '\u{200B}'..='\u{200F}'
                | '\u{202A}'..='\u{202E}'
                | '\u{2066}'..='\u{2069}'
                | '\u{FEFF}'
        )
}

fn first_display_line(value: &str) -> &str {
    value
        .split(['\u{000B}', '\u{000C}', '\u{2028}', '\u{2029}'])
        .next()
        .unwrap_or(value)
}

fn is_path_arg(token: &str) -> bool {
    if token.starts_with('/')
        || token.starts_with("~/")
        || token.starts_with("./")
        || token.starts_with("../")
        || token.starts_with("file:")
        || token.starts_with("\\\\")
    {
        return true;
    }
    if token.contains('/') || token.contains('\\') {
        return !token.starts_with('-');
    }
    let bytes = token.as_bytes();
    bytes.len() >= 3
        && bytes[0].is_ascii_alphabetic()
        && bytes[1] == b':'
        && matches!(bytes[2], b'\\' | b'/')
}

fn looks_like_secret_name(name: &str) -> bool {
    let n = name.trim_start_matches(['-', '_']).to_ascii_lowercase();
    n == "auth"
        || n.ends_with("_auth")
        || n.ends_with("-auth")
        || n.ends_with("token")
        || n.ends_with("secret")
        || n.ends_with("password")
        || n.ends_with("passwd")
        || n.ends_with("authorization")
        || n.ends_with("credential")
        || n.ends_with("api_key")
        || n.ends_with("apikey")
        || n.ends_with("api-key")
        || n.ends_with("access_key")
        || n.ends_with("bearer")
}

fn is_secret_flag(token: &str) -> bool {
    looks_like_secret_name(token) && token.starts_with('-') && !token.contains('=')
}

fn is_known_secret_literal(token: &str) -> bool {
    let lower = token.to_ascii_lowercase();
    lower == "bearer"
        || lower.starts_with("sk-")
        || lower.starts_with("ghp_")
        || lower.starts_with("github_pat_")
        || lower.starts_with("xox")
}

fn redact_assignment(token: &str, redact_paths: bool) -> Option<String> {
    let (name, value) = token.split_once('=')?;
    if name.is_empty() || value.is_empty() {
        return None;
    }
    if looks_like_secret_name(name) {
        return Some(format!("{name}=<redacted>"));
    }
    if redact_paths && is_path_arg(value) {
        return Some(format!("{name}=<path>"));
    }
    None
}

fn redact_agent_approval_history_preview(value: &str) -> String {
    redact_agent_approval_preview(value, true)
}

/// Secret-like values are always redacted. Paths are replaced only for
/// server-readable account data; on-device notifications keep them.
fn redact_agent_approval_preview(value: &str, redact_paths: bool) -> String {
    let tokens: Vec<&str> = value.split_whitespace().collect();
    if tokens.is_empty() {
        return String::new();
    }
    let mut out = Vec::with_capacity(tokens.len());
    let mut redact_next = false;
    for token in tokens {
        if redact_next {
            out.push(if redact_paths && is_path_arg(token) {
                "<path>".to_owned()
            } else {
                "<redacted>".to_owned()
            });
            redact_next = false;
            continue;
        }
        if let Some(redacted) = redact_assignment(token, redact_paths) {
            out.push(redacted);
            continue;
        }
        if is_secret_flag(token) {
            out.push(token.to_owned());
            redact_next = true;
            continue;
        }
        if is_known_secret_literal(token) {
            out.push("<redacted>".to_owned());
            continue;
        }
        if redact_paths && is_path_arg(token) {
            out.push("<path>".to_owned());
            continue;
        }
        out.push(token.to_owned());
    }
    out.join(" ")
}

/// Single visible preview line: no extra fence lines, bidi/overrides, or
/// control characters. Account data is server-readable plaintext, so path-like
/// args and secret-like assignments are replaced with placeholders.
pub(crate) fn sanitize_agent_approval_history_summary(value: &str) -> String {
    redact_agent_approval_history_preview(&clean_display_line(value))
        .chars()
        .take(AGENT_APPROVAL_HISTORY_SUMMARY_MAX_CHARS)
        .collect()
}

/// First display line with bidi/override/control characters removed and
/// whitespace collapsed.
fn clean_display_line(value: &str) -> String {
    let cleaned: String = first_display_line(value)
        .chars()
        .filter(|ch| !is_disallowed_summary_char(*ch))
        .collect();
    collapse_whitespace(&cleaned)
}

fn preview_from_line(value: &str) -> Option<String> {
    let preview = sanitize_agent_approval_history_summary(value);
    if preview.is_empty() {
        None
    } else {
        Some(preview)
    }
}

fn first_useful_command_line(block: &str) -> Option<String> {
    block.lines().find_map(|line| {
        let display = first_display_line(line.trim());
        if display.is_empty() {
            return None;
        }
        let lowered = display.to_ascii_lowercase();
        if lowered == "code" || lowered == "copy" {
            return None;
        }
        preview_from_line(display)
    })
}

fn fenced_command_block(body: &str) -> Option<&str> {
    let start = body.find("```")?;
    let after_ticks = body.get(start + 3..)?;
    let after_info = after_ticks.split_once('\n')?.1;
    Some(after_info.split("```").next().unwrap_or(after_info))
}

fn extract_fenced_command_preview(body: &str) -> Option<String> {
    first_useful_command_line(fenced_command_block(body)?)
}

fn extract_labeled_command_preview(body: &str) -> Option<String> {
    preview_from_line(first_display_line(extract_labeled_command_line(body)?))
}

fn extract_labeled_command_line(body: &str) -> Option<&str> {
    let mut lines = body.lines().peekable();
    while let Some(line) = lines.next() {
        let lowered = line.trim().to_ascii_lowercase();
        if lowered != "code" && lowered != "copy" {
            continue;
        }
        for candidate in lines.by_ref() {
            let trimmed = candidate.trim();
            if trimmed.is_empty() {
                continue;
            }
            let lowered = trimmed.to_ascii_lowercase();
            if lowered == "code" || lowered == "copy" {
                continue;
            }
            if is_reason_terminator(trimmed) || trimmed.to_ascii_lowercase().starts_with("reply ") {
                break;
            }
            return Some(trimmed);
        }
        break;
    }
    None
}

fn extract_reason_preview(body: &str) -> Option<String> {
    for line in body.lines() {
        let trimmed = line.trim();
        let Some(rest) = strip_reason_prefix(trimmed) else {
            continue;
        };
        return preview_from_line(first_display_line(rest));
    }
    None
}

fn extract_fallback_preview(body: &str) -> Option<String> {
    body.lines().find_map(|line| {
        let display = first_display_line(line.trim());
        if display.is_empty() {
            return None;
        }
        let lowered = display.to_ascii_lowercase();
        if APPROVAL_HEADINGS
            .iter()
            .any(|heading| lowered.contains(heading))
            || lowered.starts_with("reply ")
            || lowered == "code"
            || lowered == "copy"
        {
            return None;
        }
        preview_from_line(display)
    })
}

/// Bounded account-data summary: command preview line, else Reason, else a
/// non-heading line. Never the full command body.
pub fn agent_approval_history_summary(body: &str) -> String {
    extract_fenced_command_preview(body)
        .or_else(|| extract_labeled_command_preview(body))
        .or_else(|| extract_reason_preview(body))
        .or_else(|| extract_fallback_preview(body))
        .unwrap_or_default()
}

pub const AGENT_APPROVAL_NOTIFICATION_REASON_MAX_CHARS: usize = 120;
pub const AGENT_APPROVAL_NOTIFICATION_COMMAND_MAX_CHARS: usize = 240;
const AGENT_APPROVAL_NOTIFICATION_LINE_SEPARATOR: &str = " ↵ ";

/// What an OS notification may say about a prompt: the Reason line and the
/// requested command. Both are display-safe and bounded; secret-like values
/// are redacted, but paths stay because the text never leaves the device.
#[cfg_attr(feature = "ts-export", derive(ts_rs::TS), ts(export))]
#[derive(Debug, Clone, Default, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct AgentApprovalNotificationSummary {
    pub reason: Option<String>,
    pub command: Option<String>,
}

fn truncate_with_ellipsis(value: &str, max_chars: usize) -> String {
    if value.chars().count() <= max_chars {
        return value.to_owned();
    }
    let mut out: String = value.chars().take(max_chars.saturating_sub(1)).collect();
    out.truncate(out.trim_end().len());
    out.push('…');
    out
}

fn notification_text(value: &str, max_chars: usize) -> Option<String> {
    let redacted = redact_agent_approval_preview(value, false);
    if redacted.is_empty() {
        None
    } else {
        Some(truncate_with_ellipsis(&redacted, max_chars))
    }
}

fn is_env_assignment(token: &str) -> bool {
    let Some((name, _)) = token.split_once('=') else {
        return false;
    };
    let mut chars = name.chars();
    chars
        .next()
        .is_some_and(|first| first.is_ascii_alphabetic() || first == '_')
        && chars.all(|ch| ch.is_ascii_alphanumeric() || ch == '_')
}

/// Leading `NAME=value` assignments are environment setup, not the command.
fn strip_env_prefix(line: &str) -> &str {
    let mut rest = line;
    loop {
        let Some((token, tail)) = rest.split_once(' ') else {
            return rest;
        };
        if !is_env_assignment(token) {
            return rest;
        }
        rest = tail.trim_start();
    }
}

fn notification_command(body: &str) -> Option<String> {
    let lines: Vec<String> = match fenced_command_block(body) {
        Some(block) => block
            .lines()
            .map(clean_display_line)
            .filter(|line| !line.is_empty())
            .collect(),
        None => extract_labeled_command_line(body)
            .map(|line| vec![clean_display_line(line)])
            .unwrap_or_default(),
    };
    let joined = lines
        .iter()
        .map(|line| strip_env_prefix(line))
        .filter(|line| !line.is_empty())
        .collect::<Vec<_>>()
        .join(AGENT_APPROVAL_NOTIFICATION_LINE_SEPARATOR);
    notification_text(&joined, AGENT_APPROVAL_NOTIFICATION_COMMAND_MAX_CHARS)
}

fn notification_reason(body: &str) -> Option<String> {
    body.lines().find_map(|line| {
        let trimmed = line.trim();
        let rest = strip_reason_prefix(trimmed)?;
        notification_text(
            &clean_display_line(rest),
            AGENT_APPROVAL_NOTIFICATION_REASON_MAX_CHARS,
        )
    })
}

/// Callers must classify the prompt first; this only extracts display text.
pub fn agent_approval_notification_summary(body: &str) -> AgentApprovalNotificationSummary {
    if body.chars().count() > AGENT_APPROVAL_MAX_BODY_CHARS {
        return AgentApprovalNotificationSummary::default();
    }
    AgentApprovalNotificationSummary {
        reason: notification_reason(body),
        command: notification_command(body),
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    const PROMPT: &str = "Approval Required: Dangerous Command\nCode\nrm file\nReason: test";
    const HERMES_MATRIX_PROMPT: &str = "⚠️ **Dangerous command requires approval**\n```\nrm -rf /tmp/test\n```\nReason: dangerous\n\nReply `!approve` to execute, `!approve session` to approve this pattern for the session, `!approve always` to approve permanently, or `!deny` to cancel.\n\nYou can also react to this prompt:\n✅ = approve once\n♾️ = approve always\n❌ = deny";
    const HERMES: &str = "@hermes:example.org";
    const CURRENT_USER: &str = "@alice:example.org";

    #[test]
    fn classifier_accepts_both_contract_headings() {
        assert!(is_agent_approval_prompt(PROMPT));
        assert!(is_agent_approval_prompt(HERMES_MATRIX_PROMPT));
        assert!(is_agent_approval_prompt(
            "⚠️ Dangerous command requires approval"
        ));
        assert!(is_agent_approval_prompt(
            "⚠️ **Hermes wants to run a command that needs your OK**\n```\nrm -rf /tmp/test\n```"
        ));
        assert!(!is_agent_approval_prompt(
            "A quoted dangerous command requires approval later in this message"
        ));
        assert!(!is_agent_approval_prompt(
            "Dangerous command\nrequires approval"
        ));
        assert!(!is_agent_approval_prompt(
            "Please approve this ordinary request"
        ));
        assert!(!is_agent_approval_prompt(
            "> ⚠️ **Dangerous command requires approval**\n> quoted prompt"
        ));
    }

    #[test]
    fn planner_allows_only_contract_reaction_actions() {
        let plan = plan_agent_approval(
            AGENT_APPROVAL_ACTION_APPROVE_ONCE,
            PROMPT,
            HERMES,
            CURRENT_USER,
            1_000,
            1_001,
            [],
        )
        .unwrap();
        assert_eq!(plan.status, AgentApprovalDecisionStatus::Applied);
        assert_eq!(plan.reaction, Some(AGENT_APPROVAL_REACTION_APPROVE_ONCE));
        assert_eq!(
            plan_agent_approval(
                AGENT_APPROVAL_ACTION_APPROVE_ALWAYS,
                PROMPT,
                HERMES,
                CURRENT_USER,
                1_000,
                1_001,
                [],
            )
            .unwrap()
            .reaction,
            Some(AGENT_APPROVAL_REACTION_APPROVE_ALWAYS)
        );
        assert_eq!(
            plan_agent_approval(
                "agent-approval.approve-session",
                PROMPT,
                HERMES,
                CURRENT_USER,
                1_000,
                1_001,
                [],
            ),
            Err("agent-approval-action-not-offered")
        );
        assert_eq!(
            plan_agent_approval(
                AGENT_APPROVAL_ACTION_APPROVE_SESSION,
                HERMES_FORGE_PROMPT,
                HERMES,
                CURRENT_USER,
                1_000,
                1_001,
                [],
            )
            .unwrap()
            .reaction,
            Some(AGENT_APPROVAL_REACTION_APPROVE_SESSION)
        );
        assert_eq!(
            plan_agent_approval(
                "agent-approval.bogus",
                PROMPT,
                HERMES,
                CURRENT_USER,
                1_000,
                1_001,
                [],
            ),
            Err("agent-approval-action-unsupported")
        );
    }

    #[test]
    fn planner_rejects_own_account_and_non_prompt_senders() {
        assert_eq!(
            plan_agent_approval(
                AGENT_APPROVAL_ACTION_DENY,
                PROMPT,
                CURRENT_USER,
                CURRENT_USER,
                1_000,
                1_001,
                [],
            ),
            Err("agent-approval-prompt-invalid")
        );
        assert_eq!(
            plan_agent_approval(
                AGENT_APPROVAL_ACTION_DENY,
                "ordinary message",
                HERMES,
                CURRENT_USER,
                1_000,
                1_001,
                [],
            ),
            Err("agent-approval-prompt-invalid")
        );
    }

    #[test]
    fn planner_rejects_expired_or_future_events() {
        assert_eq!(
            plan_agent_approval(
                AGENT_APPROVAL_ACTION_DENY,
                PROMPT,
                HERMES,
                CURRENT_USER,
                1_000,
                1_000 + AGENT_APPROVAL_TTL_MS,
                [],
            ),
            Err("agent-approval-expired")
        );
        assert_eq!(
            plan_agent_approval(
                AGENT_APPROVAL_ACTION_DENY,
                PROMPT,
                HERMES,
                CURRENT_USER,
                70_001,
                10_000,
                [],
            ),
            Err("agent-approval-timestamp-invalid")
        );
    }

    #[test]
    fn any_current_account_terminal_reaction_makes_the_event_decided() {
        for existing in AGENT_APPROVAL_TERMINAL_REACTIONS {
            let plan = plan_agent_approval(
                AGENT_APPROVAL_ACTION_DENY,
                PROMPT,
                HERMES,
                CURRENT_USER,
                1_000,
                1_001,
                [(existing, true)],
            )
            .unwrap();
            assert_eq!(plan.status, AgentApprovalDecisionStatus::AlreadyDecided);
            assert_eq!(plan.reaction, None);
        }
    }

    #[test]
    fn hermes_seed_reactions_are_not_user_decisions() {
        let plan = plan_agent_approval(
            AGENT_APPROVAL_ACTION_APPROVE_ONCE,
            PROMPT,
            HERMES,
            CURRENT_USER,
            1_000,
            1_001,
            AGENT_APPROVAL_TERMINAL_REACTIONS.map(|key| (key, false)),
        )
        .unwrap();
        assert_eq!(plan.status, AgentApprovalDecisionStatus::Applied);
    }

    #[test]
    fn history_summary_prefers_fenced_command_preview_line() {
        assert_eq!(
            agent_approval_history_summary(HERMES_MATRIX_PROMPT),
            "rm -rf <path>"
        );
        assert_eq!(
            agent_approval_history_summary(
                "Approval Required: Dangerous Command\nCode\nrm file\nReason: do not store this whole body"
            ),
            "rm file"
        );
        assert_eq!(
            agent_approval_history_summary(
                "Approval Required: Dangerous Command\nReason: rotate the token\nReply !approve to execute"
            ),
            "rotate the token"
        );
        let long = format!("```\n{}\n```", "x".repeat(300));
        assert_eq!(
            agent_approval_history_summary(&format!(
                "Approval Required: Dangerous Command\n{long}"
            ))
            .chars()
            .count(),
            AGENT_APPROVAL_HISTORY_SUMMARY_MAX_CHARS
        );
        assert_eq!(
            agent_approval_history_summary(
                "Approval Required: Dangerous Command\n```\necho visible\nexport TOKEN=secret\n```"
            ),
            "echo visible"
        );
        assert_eq!(
            agent_approval_history_summary(
                "Approval Required: Dangerous Command\n```\nls\u{2028}cat /secrets\n```"
            ),
            "ls"
        );
        let spoofed = agent_approval_history_summary(
            "Approval Required: Dangerous Command\n```\nrm \u{202E}elif\u{200B}secret\n```",
        );
        assert_eq!(spoofed, "rm elifsecret");
        assert!(!spoofed.contains('\u{202E}'));
        assert!(!spoofed.contains('\u{200B}'));
        assert!(agent_approval_history_summary(
            "Approval Required: Dangerous Command\n```\n\u{0000}token\n```"
        )
        .chars()
        .all(|ch| !ch.is_control()));
        assert_eq!(
            agent_approval_history_summary(
                "Approval Required: Dangerous Command\n```\nexport TOKEN=secret\n```"
            ),
            "export TOKEN=<redacted>"
        );
        assert_eq!(
            agent_approval_history_summary(
                "Approval Required: Dangerous Command\n```\ncurl --token abcdef\n```"
            ),
            "curl --token <redacted>"
        );
        assert_eq!(
            agent_approval_history_summary(
                "Approval Required: Dangerous Command\n```\nrm file\n```"
            ),
            "rm file"
        );
    }

    const HERMES_FORGE_PROMPT: &str = "⚠️ **Dangerous command requires approval**\nReason: find -delete\n\n```\nHOME=/home/nepenthe HERMES_HOME=/home/nepenthe/.hermes/profiles/forge /home/nepenthe/.hermes/hermes-agent/venv/bin/python -m hermes_cli.main approvals test -- find /tmp/forge-approval-test-dir -delete; echo EXIT:$?\n```\n\nReply `!approve session` for this session, `!approve always` permanently. `!approve` once · `!deny` cancel.\n\nReactions: ✅ once · 🌀 session · ♾️ always · ❌ deny";

    #[test]
    fn notification_summary_shows_reason_and_command_with_paths() {
        assert!(is_agent_approval_prompt(HERMES_FORGE_PROMPT));
        let summary = agent_approval_notification_summary(HERMES_FORGE_PROMPT);
        assert_eq!(summary.reason.as_deref(), Some("find -delete"));
        assert_eq!(
            summary.command.as_deref(),
            Some(
                "/home/nepenthe/.hermes/hermes-agent/venv/bin/python -m hermes_cli.main approvals test -- find /tmp/forge-approval-test-dir -delete; echo EXIT:$?"
            )
        );
        assert_eq!(
            agent_approval_notification_summary(HERMES_MATRIX_PROMPT),
            AgentApprovalNotificationSummary {
                reason: Some("dangerous".to_owned()),
                command: Some("rm -rf /tmp/test".to_owned()),
            }
        );
    }

    #[test]
    fn notification_summary_joins_lines_and_redacts_secrets() {
        let summary = agent_approval_notification_summary(
            "Approval Required: Dangerous Command\n```bash\nexport TOKEN=secret\ncurl --token abcdef https://x.test\n\u{202E}rm -rf ./build\n```",
        );
        assert_eq!(
            summary.command.as_deref(),
            Some(
                "export TOKEN=<redacted> ↵ curl --token <redacted> https://x.test ↵ rm -rf ./build"
            )
        );
        assert_eq!(summary.reason, None);

        let labeled = agent_approval_notification_summary(
            "Approval Required: Dangerous Command\nCode\nAPI_KEY=sk-1 rm file\nReason: clean up",
        );
        assert_eq!(labeled.command.as_deref(), Some("rm file"));
        assert_eq!(labeled.reason.as_deref(), Some("clean up"));

        let long = agent_approval_notification_summary(&format!(
            "Approval Required: Dangerous Command\n```\n{}\n```",
            "x ".repeat(400)
        ));
        let command = long.command.unwrap();
        assert!(command.chars().count() <= AGENT_APPROVAL_NOTIFICATION_COMMAND_MAX_CHARS);
        assert!(command.ends_with('…'));

        assert_eq!(
            agent_approval_notification_summary(&"x".repeat(AGENT_APPROVAL_MAX_BODY_CHARS + 1)),
            AgentApprovalNotificationSummary::default()
        );
    }

    #[test]
    fn hermes_terminal_aliases_are_current_account_decisions() {
        for key in [
            AGENT_APPROVAL_REACTION_APPROVE_ALWAYS_TEXT,
            AGENT_APPROVAL_REACTION_DENY_ALTERNATE,
        ] {
            let plan = plan_agent_approval(
                AGENT_APPROVAL_ACTION_APPROVE_ONCE,
                PROMPT,
                HERMES,
                CURRENT_USER,
                1_000,
                1_001,
                [(key, true)],
            )
            .unwrap();
            assert_eq!(plan.status, AgentApprovalDecisionStatus::AlreadyDecided);
        }
    }

    #[test]
    fn upstream_hermes_headings_reason_ttl_and_offered_choices() {
        let schedule = "⚠️ **Hermes wants to schedule a job**\n```\nname: daily\n```\n\nIf you don't answer within 15 minutes the job will NOT be created.\n\nReply `!approve session` to allow new jobs for the rest of this chat, `!approve always` to always allow new jobs, `!approve` to create it, or `!deny` to cancel.\n\nYou can also click the reaction to approve:\n✅ = approve once\n🌀 = approve for this session\n♾️ = approve always\n❎ = deny";
        assert!(is_agent_approval_prompt(schedule));
        assert_eq!(
            agent_approval_prompt_title(schedule),
            "Approval Required: Scheduled Job"
        );
        assert_eq!(parse_agent_approval_ttl_ms(schedule), 15 * 60 * 1000);
        assert_eq!(
            offered_agent_approval_actions(schedule),
            vec![
                AGENT_APPROVAL_ACTION_APPROVE_ONCE,
                AGENT_APPROVAL_ACTION_APPROVE_SESSION,
                AGENT_APPROVAL_ACTION_APPROVE_ALWAYS,
                AGENT_APPROVAL_ACTION_DENY,
            ]
        );
        assert!(is_agent_approval_prompt(
            "⚠️ **Hermes wants to schedule these jobs**\n```\njobs\n```"
        ));
        assert_eq!(
            agent_approval_prompt_title("⚠️ **Hermes wants to schedule these jobs**"),
            "Approval Required: Scheduled Jobs"
        );
        assert!(is_agent_approval_prompt(
            "⚠️ **Hermes wants to change a scheduled job**\n```\nedit\n```"
        ));
        assert_eq!(
            agent_approval_prompt_title("⚠️ **Hermes wants to change a scheduled job**"),
            "Approval Required: Schedule Change"
        );

        let flagged = "⚠️ **Hermes wants to run a command that needs your OK**\n```\nrm -rf /tmp/x\n```\nWhy it was flagged: recursive delete\n\nIf you don't answer within 90 seconds it will NOT run.";
        assert_eq!(agent_approval_history_summary(flagged), "rm -rf <path>");
        assert_eq!(
            agent_approval_notification_summary(flagged)
                .reason
                .as_deref(),
            Some("recursive delete")
        );
        assert_eq!(parse_agent_approval_ttl_ms(flagged), 90_000);
        assert_eq!(
            parse_agent_approval_ttl_ms("If you don't answer within 1 hour it will NOT run."),
            3_600_000
        );
        assert_eq!(
            parse_agent_approval_ttl_ms("If you don't answer within 1 second it will NOT run."),
            AGENT_APPROVAL_MIN_TTL_MS
        );
        assert_eq!(
            parse_agent_approval_ttl_ms("If you don't answer within 100 hours it will NOT run."),
            AGENT_APPROVAL_MAX_TTL_MS
        );
        assert_eq!(
            parse_agent_approval_ttl_ms("Approval Required: Dangerous Command\nrm file"),
            AGENT_APPROVAL_TTL_MS
        );
        let flagged_no_fence = "⚠️ **Hermes wants to run a command that needs your OK**\nWhy it was flagged: destructive flag";
        assert_eq!(
            agent_approval_history_summary(flagged_no_fence),
            "destructive flag"
        );

        let deny_only = "⚠️ **Hermes wants to run a command that needs your OK**\n```\necho truncated...\n```\nWhy it was flagged: dangerous\n\nPreview shortened (25000 characters) and the full command could not be shown here, so only Deny is offered. Review it in the CLI or Desktop app.\n\nYou can also click the reaction to approve:\n❎ = deny";
        assert_eq!(
            offered_agent_approval_actions(deny_only),
            vec![AGENT_APPROVAL_ACTION_DENY]
        );
        assert_eq!(
            plan_agent_approval(
                AGENT_APPROVAL_ACTION_APPROVE_ONCE,
                deny_only,
                HERMES,
                CURRENT_USER,
                1_000,
                1_001,
                [],
            ),
            Err("agent-approval-action-not-offered")
        );
        assert_eq!(
            plan_agent_approval(
                AGENT_APPROVAL_ACTION_DENY,
                deny_only,
                HERMES,
                CURRENT_USER,
                1_000,
                1_001,
                [],
            )
            .unwrap()
            .reaction,
            Some(AGENT_APPROVAL_REACTION_DENY)
        );

        let smart_deny = "⚠️ **Smart DENY — owner override for one operation:**\n```\nrm -rf /var/tmp/x\n```\nWhy it was flagged: smart deny\n\nYou can also click the reaction to approve:\n✅ = approve once\n🌀 = approve for this session\n♾️ = approve always\n❎ = deny";
        assert!(is_agent_approval_prompt(smart_deny));
        assert_eq!(
            agent_approval_prompt_title(smart_deny),
            "Approval Required: Smart DENY Override"
        );
        assert_eq!(
            offered_agent_approval_actions(smart_deny),
            vec![
                AGENT_APPROVAL_ACTION_APPROVE_ONCE,
                AGENT_APPROVAL_ACTION_DENY,
            ]
        );
        assert_eq!(
            plan_agent_approval(
                AGENT_APPROVAL_ACTION_APPROVE_ALWAYS,
                smart_deny,
                HERMES,
                CURRENT_USER,
                1_000,
                1_001,
                [],
            ),
            Err("agent-approval-action-not-offered")
        );
        assert_eq!(
            plan_agent_approval(
                AGENT_APPROVAL_ACTION_APPROVE_SESSION,
                smart_deny,
                HERMES,
                CURRENT_USER,
                1_000,
                1_001,
                [],
            ),
            Err("agent-approval-action-not-offered")
        );
        assert_eq!(
            plan_agent_approval(
                AGENT_APPROVAL_ACTION_APPROVE_ONCE,
                smart_deny,
                HERMES,
                CURRENT_USER,
                1_000,
                1_001,
                [],
            )
            .unwrap()
            .reaction,
            Some(AGENT_APPROVAL_REACTION_APPROVE_ONCE)
        );

        // Session reaction (🌀) marks a prompt already decided.
        let already = plan_agent_approval(
            AGENT_APPROVAL_ACTION_DENY,
            schedule,
            HERMES,
            CURRENT_USER,
            1_000,
            1_001,
            [(AGENT_APPROVAL_REACTION_APPROVE_SESSION, true)],
        )
        .unwrap();
        assert_eq!(already.status, AgentApprovalDecisionStatus::AlreadyDecided);

        // Paid-video spend approval heading and title.
        let paid_video =
            "⚠️ **Hermes wants to start a paid video**\n```\nmodel: veo\n```\nIf you don't answer within 10 minutes it will NOT run.";
        assert!(is_agent_approval_prompt(paid_video));
        assert_eq!(
            agent_approval_prompt_title(paid_video),
            "Approval Required: Paid Video"
        );
        assert_eq!(parse_agent_approval_ttl_ms(paid_video), 10 * 60 * 1000);

        // Matrix Smart DENY keeps the command heading and puts Smart DENY in the body.
        let matrix_smart_deny = "⚠️ **Hermes wants to run a command that needs your OK**\n```\necho hi\n```\nSmart DENY: owner override applies to this one operation only.";
        assert_eq!(
            agent_approval_prompt_title(matrix_smart_deny),
            "Approval Required: Smart DENY Override"
        );

        // Fenced command text containing "will not finish within 2 hours" must not spoof TTL.
        let spoofed_ttl = "⚠️ **Hermes wants to run a command that needs your OK**\n```\necho 'will not finish within 2 hours'\n```\nWhy it was flagged: long job";
        assert_eq!(
            parse_agent_approval_ttl_ms(spoofed_ttl),
            AGENT_APPROVAL_TTL_MS
        );
        let spoofed_with_real =
            format!("{spoofed_ttl}\n\nIf you don't answer within 90 seconds it will NOT run.");
        assert_eq!(parse_agent_approval_ttl_ms(&spoofed_with_real), 90_000);
    }

    /// iOS's NSE mirrors this rule in Swift (`SynaraAgentApprovalFreshness`)
    /// and its XCTest reads the same vectors, so the two cannot drift.
    #[test]
    fn approval_freshness_matches_shared_vectors() {
        let vectors: serde_json::Value = serde_json::from_str(include_str!(
            "../../tests/support/notification-policy-vectors.json"
        ))
        .unwrap();
        let freshness = &vectors["agentApprovalFreshness"];
        assert_eq!(freshness["ttlMs"].as_u64(), Some(AGENT_APPROVAL_TTL_MS));
        assert_eq!(freshness["futureToleranceMs"].as_u64(), Some(60_000));
        let now_ms = freshness["nowMs"].as_u64().unwrap();
        let cases = freshness["cases"].as_array().unwrap();
        assert!(!cases.is_empty());
        for case in cases {
            let name = case["name"].as_str().unwrap();
            let origin = case["originServerTs"].as_u64().unwrap();
            let fresh = classify_agent_approval(PROMPT, HERMES, CURRENT_USER, origin, now_ms, [])
                .is_ok_and(|classification| !classification.expired);
            assert_eq!(fresh, case["fresh"].as_bool().unwrap(), "{name}");
        }
    }
}

#[cfg(feature = "full-app")]
pub mod prompt_extract {
    //! Structured dangerous-command approval prompt extraction shared with iOS.
    //! Gated behind `full-app` so `synara-nse-core` never compiles it.

    use std::sync::OnceLock;

    use regex::Regex;

    const MAX_PROMPT_BODY_CHARS: usize = 100_000;
    const MAX_PROMPT_COMMAND_PREVIEW_CHARS: usize = 180;
    const MAX_PROMPT_COMMAND_CHARS: usize = 8_000;
    const MAX_PROMPT_SOURCE_CONTEXT_CHARS: usize = 4_000;
    const MAX_PROMPT_REPLY_INSTRUCTIONS_CHARS: usize = 600;
    const MAX_PROMPT_REASON_CHARS: usize = 220;

    #[derive(Debug, Clone, PartialEq, Eq)]
    #[cfg_attr(feature = "full-uniffi", derive(uniffi::Record))]
    pub struct AgentApprovalPromptExtractDto {
        pub title: String,
        pub reason: Option<String>,
        pub command: Option<String>,
        pub command_preview: Option<String>,
        pub source_context: Option<String>,
        pub reply_instructions: Option<String>,
        pub ttl_ms: u64,
        pub offered_actions: Vec<String>,
    }

    pub fn extract_agent_approval_prompt_inner(
        candidates: &[String],
    ) -> Option<AgentApprovalPromptExtractDto> {
        let mut best: Option<(usize, AgentApprovalPromptExtractDto)> = None;
        let mut prev: Option<&str> = None;

        for candidate in candidates {
            if prev == Some(candidate.as_str()) {
                continue;
            }
            prev = Some(candidate.as_str());
            let Some(prompt) = detect_single(candidate) else {
                continue;
            };
            let s = score(&prompt);
            if best.as_ref().is_none_or(|(best_score, _)| s > *best_score) {
                best = Some((s, prompt));
            }
        }

        best.map(|(_, prompt)| prompt)
    }

    #[cfg(feature = "full-uniffi")]
    #[uniffi::export]
    pub fn extract_agent_approval_prompt(
        candidates: Vec<String>,
    ) -> Option<AgentApprovalPromptExtractDto> {
        extract_agent_approval_prompt_inner(&candidates)
    }

    fn detect_single(body: &str) -> Option<AgentApprovalPromptExtractDto> {
        if body.chars().count() > MAX_PROMPT_BODY_CHARS || !super::is_agent_approval_prompt(body) {
            return None;
        }

        let title = super::agent_approval_prompt_title(body).to_owned();
        let command = extract_command(body);
        let command_preview = command.as_deref().and_then(extract_command_preview);
        let reason = reason_regex()
            .captures(body)
            .and_then(|caps| caps.get(1))
            .map(|m| truncate(&normalize_whitespace(m.as_str()), MAX_PROMPT_REASON_CHARS));
        let source_context = {
            let normalized_body = normalize_source_body(body);
            if normalized_body.is_empty() {
                None
            } else {
                Some(truncate(&normalized_body, MAX_PROMPT_SOURCE_CONTEXT_CHARS))
            }
        };
        let reply_instructions = extract_reply_instructions(body);
        let ttl_ms = super::parse_agent_approval_ttl_ms(body);
        let offered_actions = super::offered_agent_approval_actions(body)
            .into_iter()
            .map(str::to_owned)
            .collect();

        Some(AgentApprovalPromptExtractDto {
            title,
            reason,
            command,
            command_preview,
            source_context,
            reply_instructions,
            ttl_ms,
            offered_actions,
        })
    }

    fn score(prompt: &AgentApprovalPromptExtractDto) -> usize {
        let mut value = 0usize;
        if let Some(command) = prompt.command.as_deref() {
            value += command.chars().count().min(2_000);
        }
        if let Some(source_context) = prompt.source_context.as_deref() {
            value += source_context.chars().count().min(1_000);
        }
        if prompt.reply_instructions.is_some() {
            value += 80;
        }
        if prompt
            .reason
            .as_deref()
            .is_some_and(|r| !r.to_lowercase().contains("waiting for approval"))
        {
            value += 40;
        }
        value
    }

    fn fence_regex() -> &'static Regex {
        static RE: OnceLock<Regex> = OnceLock::new();
        RE.get_or_init(|| {
            Regex::new(r"(?is)```(?:[a-z0-9_-]+)?\s*\n(.*?)```").expect("valid fence regex")
        })
    }

    fn code_label_start_regex() -> &'static Regex {
        static RE: OnceLock<Regex> = OnceLock::new();
        RE.get_or_init(|| {
            Regex::new(r"(?i)\bCode\b(?:\s|\n)+(?:Copy\b(?:\s|\n)+)?")
                .expect("valid code label regex")
        })
    }

    fn code_label_end_regex() -> &'static Regex {
        static RE: OnceLock<Regex> = OnceLock::new();
        RE.get_or_init(|| {
            Regex::new(
                r"(?i)(?:\n+(?:Reason|Why it was flagged):|\n+Reply\s+[!/](?:approve|deny)\b)",
            )
            .expect("valid code label terminator regex")
        })
    }

    fn line_terminator_regex() -> &'static Regex {
        static RE: OnceLock<Regex> = OnceLock::new();
        RE.get_or_init(|| {
            Regex::new(r"(?i)^(?:(?:Reason|Why it was flagged):|Reply\s+[!/](?:approve|deny)\b)")
                .expect("valid line terminator regex")
        })
    }

    fn reason_regex() -> &'static Regex {
        static RE: OnceLock<Regex> = OnceLock::new();
        RE.get_or_init(|| {
            Regex::new(r"(?i)(?:\bReason|\bWhy it was flagged):\s*([^\n]+)")
                .expect("valid reason regex")
        })
    }

    fn reply_start_regex() -> &'static Regex {
        static RE: OnceLock<Regex> = OnceLock::new();
        RE.get_or_init(|| {
            Regex::new(r"(?i)Reply\s+[!/](?:approve|deny)\b").expect("valid reply start regex")
        })
    }

    fn extract_command(body: &str) -> Option<String> {
        if let Some(fenced) = fence_regex().captures(body).and_then(|caps| caps.get(1)) {
            if let Some(cleaned) = clean_command(fenced.as_str()) {
                return Some(cleaned);
            }
        }
        if let Some(label) = code_label_start_regex().find(body) {
            let tail = &body[label.end()..];
            let end = code_label_end_regex()
                .find(tail)
                .map_or(tail.len(), |m| m.start());
            if let Some(cleaned) = clean_command(&tail[..end]) {
                return Some(cleaned);
            }
        }

        // Fallback: preserve multi-line / heredoc bodies between Code/Copy chrome and Reason/Reply.
        let normalized = body.replace("\r\n", "\n");
        let lines: Vec<&str> = normalized.split('\n').collect();
        let mut start: Option<usize> = None;
        for (index, line) in lines.iter().enumerate() {
            let trimmed = line.trim().to_lowercase();
            if trimmed == "code" || trimmed == "copy" {
                start = Some(index + 1);
                continue;
            }
            if let Some(candidate_start) = start {
                if index >= candidate_start
                    && !trimmed.is_empty()
                    && trimmed != "code"
                    && trimmed != "copy"
                {
                    start = Some(index);
                    break;
                }
            }
        }
        let start = start?;
        let mut command_lines = Vec::new();
        for line in lines.iter().skip(start) {
            let trimmed = line.trim();
            if line_terminator_regex().is_match(trimmed) {
                break;
            }
            command_lines.push(line.trim_end());
        }
        clean_command(&command_lines.join("\n"))
    }

    fn clean_command(value: &str) -> Option<String> {
        let normalized = value.replace("\r\n", "\n");
        let mut lines: Vec<&str> = normalized.split('\n').map(str::trim_end).collect();
        while let Some(head) = lines.first() {
            let lower = head.trim().to_lowercase();
            if lower.is_empty() || lower == "copy" || lower == "code" {
                lines.remove(0);
            } else {
                break;
            }
        }
        let joined = lines.join("\n");
        let trimmed = joined.trim();
        if trimmed.is_empty() {
            None
        } else {
            Some(truncate(trimmed, MAX_PROMPT_COMMAND_CHARS))
        }
    }

    fn extract_command_preview(command: &str) -> Option<String> {
        let first_useful = command
            .lines()
            .map(str::trim)
            .find(|line| !line.is_empty())?;
        Some(truncate(
            &normalize_whitespace(first_useful),
            MAX_PROMPT_COMMAND_PREVIEW_CHARS,
        ))
    }

    fn extract_reply_instructions(body: &str) -> Option<String> {
        let start = reply_start_regex().find(body)?.start();
        let tail = &body[start..];
        let end = tail.find("\n\n\n").unwrap_or(tail.len());
        let normalized = normalize_source_body(&tail[..end]);
        if normalized.is_empty() {
            None
        } else {
            Some(truncate(&normalized, MAX_PROMPT_REPLY_INSTRUCTIONS_CHARS))
        }
    }

    fn normalize_source_body(value: &str) -> String {
        let normalized = value.replace("\r\n", "\n");
        let mut collapsed = Vec::new();
        let mut blank_run = 0usize;
        for line in normalized.split('\n').map(str::trim_end) {
            if line.trim().is_empty() {
                blank_run += 1;
                if blank_run <= 1 {
                    collapsed.push("");
                }
            } else {
                blank_run = 0;
                collapsed.push(line);
            }
        }
        collapsed.join("\n").trim().to_owned()
    }

    fn normalize_whitespace(value: &str) -> String {
        value.split_whitespace().collect::<Vec<_>>().join(" ")
    }

    fn truncate(value: &str, max_chars: usize) -> String {
        if value.chars().count() <= max_chars {
            return value.to_owned();
        }
        let prefix_count = max_chars.saturating_sub(3);
        let mut out: String = value.chars().take(prefix_count).collect();
        out.push_str("...");
        out
    }

    #[cfg(test)]
    mod tests {
        use super::*;

        #[test]
        fn extracts_automation_prompt() {
            let body = "\
⚠️ Dangerous command requires approval

Code

Copy
set -euo pipefail
curl -fsS http://browser-control.example.com:9377/openapi.json -o /tmp/browser_openapi.json

Reason: Security scan - [HIGH] Plain HTTP URL in execution context.

Reply !approve to execute, !approve always to approve permanently, or !deny to cancel.

You can also react to this prompt:
✅ = approve once
♾️ = approve always
❌ = deny";

            let prompt = extract_agent_approval_prompt_inner(&[body.to_owned()])
                .expect("prompt should match");
            assert_eq!(
                prompt.reason.as_deref(),
                Some("Security scan - [HIGH] Plain HTTP URL in execution context.")
            );
            assert_eq!(prompt.command_preview.as_deref(), Some("set -euo pipefail"));
            assert!(prompt
                .command
                .as_deref()
                .unwrap()
                .contains("curl -fsS http://browser-control.example.com:9377/openapi.json"));
            assert!(prompt
                .reply_instructions
                .as_deref()
                .unwrap()
                .contains("Reply !approve"));
            assert!(prompt
                .source_context
                .as_deref()
                .unwrap()
                .contains("You can also react"));
        }

        #[test]
        fn keeps_heredoc_and_invalid_hostname_context() {
            let body = "\
⚠️ Dangerous command requires approval

Code

Copy
python3 - <<'PY'
import socket
hostname = socket.gethostname()
if hostname not in {\"worker-a\", \"worker-b\"}:
    raise SystemExit(f\"invalid hostname: {hostname}\")
print(\"ok\", hostname)
PY

Reason: Security scan — [HIGH] Invalid hostname: target host is not in the allowlist for remote execution.

Reply !approve to execute, !approve always to approve permanently, or !deny to cancel.

You can also react to this prompt:
✅ = approve once
♾️ = approve always
❌ = deny";

            let prompt = extract_agent_approval_prompt_inner(&[body.to_owned()])
                .expect("prompt should match");
            assert!(prompt
                .reason
                .as_deref()
                .unwrap()
                .contains("Invalid hostname"));
            assert_eq!(prompt.command_preview.as_deref(), Some("python3 - <<'PY'"));
            let command = prompt.command.unwrap();
            assert!(command.contains("python3 - <<'PY'"));
            assert!(command.contains("socket.gethostname"));
            assert!(command.contains("raise SystemExit"));
            assert!(!command.contains("Reason:"));
            assert!(prompt
                .reply_instructions
                .as_deref()
                .unwrap()
                .contains("approve always"));
            assert!(prompt.source_context.as_deref().unwrap().contains("Code"));
        }

        #[test]
        fn selects_highest_scoring_candidate_and_dedupes_adjacent() {
            let weak = "Dangerous command requires approval".to_owned();
            let rich = "\
Dangerous command requires approval
```sh
printf 'ship it'
```
Reason: operator approval required."
                .to_owned();
            let prompt = extract_agent_approval_prompt_inner(&[weak.clone(), weak, rich])
                .expect("rich candidate should win");
            assert_eq!(prompt.command_preview.as_deref(), Some("printf 'ship it'"));
            assert_eq!(
                prompt.reason.as_deref(),
                Some("operator approval required.")
            );
        }

        #[test]
        fn ignores_non_approval_and_oversized_bodies() {
            assert!(extract_agent_approval_prompt_inner(&[
                "Security scan completed for the dangerous command run.".to_owned()
            ])
            .is_none());
            assert!(extract_agent_approval_prompt_inner(&[format!(
                "Dangerous command requires approval\n{}",
                "x".repeat(MAX_PROMPT_BODY_CHARS)
            )])
            .is_none());
        }

        #[test]
        fn truncates_long_fields_with_ellipsis() {
            let long_cmd = format!("echo {}", "a".repeat(MAX_PROMPT_COMMAND_CHARS + 50));
            let body = format!(
                "Dangerous command requires approval\n```sh\n{long_cmd}\n```\nReason: {}\nReply !approve to continue.",
                "r".repeat(MAX_PROMPT_REASON_CHARS + 30)
            );
            let prompt = extract_agent_approval_prompt_inner(&[body]).expect("prompt should match");
            let cmd = prompt.command.unwrap();
            assert_eq!(cmd.chars().count(), MAX_PROMPT_COMMAND_CHARS);
            assert!(cmd.ends_with("..."));
            let preview = prompt.command_preview.unwrap();
            assert_eq!(preview.chars().count(), MAX_PROMPT_COMMAND_PREVIEW_CHARS);
            assert!(preview.ends_with("..."));
            let reason = prompt.reason.unwrap();
            assert_eq!(reason.chars().count(), MAX_PROMPT_REASON_CHARS);
            assert!(reason.ends_with("..."));
        }
    }
}
