//! UniFFI bindings for shared SSRF-guarded Facebook and X rich embeds
//! (`synara-embeds`). Only compiled behind `full-uniffi`; never linked by NSE.

use synara_embeds::facebook::{
    classify_facebook_url, fetch_facebook_video_embed, normalize_facebook_video_url,
    parse_plugin_html, FacebookTarget, FacebookVideoEmbed,
};
use synara_embeds::x_post::{
    derive_x_embed_token, extract_x_post_target, fetch_x_post_embed, js_radix_string,
    parse_x_post_json, syndication_url, XPostEmbed, XPostMedia, XPostMediaKind,
};

#[derive(Debug, Clone, PartialEq, Eq, uniffi::Enum)]
pub enum FacebookTargetDto {
    Share { url: String },
    Canonical { id: String, url: String },
}

#[derive(Debug, Clone, PartialEq, uniffi::Record)]
pub struct FacebookVideoEmbedDto {
    pub id: String,
    pub url: String,
    pub canonical_url: String,
    pub author_name: Option<String>,
    pub avatar_url: Option<String>,
    pub text: String,
    pub video_src: String,
    pub poster_url: Option<String>,
    pub width: Option<u32>,
    pub height: Option<u32>,
    pub aspect_ratio: Option<f64>,
}

impl From<FacebookVideoEmbed> for FacebookVideoEmbedDto {
    fn from(v: FacebookVideoEmbed) -> Self {
        Self {
            id: v.id,
            url: v.url,
            canonical_url: v.canonical_url,
            author_name: v.author_name,
            avatar_url: v.avatar_url,
            text: v.text,
            video_src: v.video_src,
            poster_url: v.poster_url,
            width: v.width,
            height: v.height,
            aspect_ratio: v.aspect_ratio,
        }
    }
}

#[derive(Debug, Clone, PartialEq, Eq, uniffi::Record)]
pub struct XPostTargetDto {
    pub id: String,
    pub token: String,
    pub url: String,
}

#[derive(Debug, Clone, Copy, PartialEq, Eq, uniffi::Enum)]
pub enum XPostMediaKindDto {
    Photo,
    Video,
    Gif,
}

#[derive(Debug, Clone, PartialEq, uniffi::Record)]
pub struct XPostMediaDto {
    pub kind: XPostMediaKindDto,
    pub url: String,
    pub poster_url: Option<String>,
    pub width: Option<f64>,
    pub height: Option<f64>,
}

impl From<XPostMedia> for XPostMediaDto {
    fn from(m: XPostMedia) -> Self {
        Self {
            kind: match m.kind {
                XPostMediaKind::Photo => XPostMediaKindDto::Photo,
                XPostMediaKind::Video => XPostMediaKindDto::Video,
                XPostMediaKind::Gif => XPostMediaKindDto::Gif,
            },
            url: m.url,
            poster_url: m.poster_url,
            width: m.width,
            height: m.height,
        }
    }
}

#[derive(Debug, Clone, PartialEq, uniffi::Record)]
pub struct XPostEmbedDto {
    pub id: String,
    pub url: String,
    pub author_name: String,
    pub author_handle: String,
    pub avatar_url: Option<String>,
    pub text: String,
    pub created_at: Option<String>,
    pub media: Vec<XPostMediaDto>,
}

impl From<XPostEmbed> for XPostEmbedDto {
    fn from(p: XPostEmbed) -> Self {
        Self {
            id: p.id,
            url: p.url,
            author_name: p.author_name,
            author_handle: p.author_handle,
            avatar_url: p.avatar_url,
            text: p.text,
            created_at: p.created_at,
            media: p.media.into_iter().map(Into::into).collect(),
        }
    }
}

#[uniffi::export]
pub fn facebook_video_classify_url(raw_url: String) -> Option<FacebookTargetDto> {
    match classify_facebook_url(&raw_url)? {
        FacebookTarget::Share(url) => Some(FacebookTargetDto::Share { url }),
        FacebookTarget::Canonical { id, url } => Some(FacebookTargetDto::Canonical { id, url }),
    }
}

#[uniffi::export]
pub fn facebook_video_normalize_url(raw_url: String) -> Option<String> {
    normalize_facebook_video_url(&raw_url)
}

#[uniffi::export]
pub fn facebook_video_parse_plugin_html(
    html: String,
    canonical_id: String,
    canonical_url: String,
) -> Option<FacebookVideoEmbedDto> {
    parse_plugin_html(&html, &canonical_id, &canonical_url).map(Into::into)
}

#[uniffi::export]
pub fn facebook_video_is_fbcdn_url(raw_url: String) -> bool {
    synara_embeds::facebook::is_fbcdn_url(&raw_url)
}

#[uniffi::export(async_runtime = "tokio")]
pub async fn facebook_video_fetch_embed(raw_url: String) -> Option<FacebookVideoEmbedDto> {
    fetch_facebook_video_embed(&raw_url).await.map(Into::into)
}

#[uniffi::export]
pub fn x_post_extract_target(raw_url: String) -> Option<XPostTargetDto> {
    let target = extract_x_post_target(&raw_url)?;
    Some(XPostTargetDto {
        id: target.id,
        token: target.token,
        url: target.url,
    })
}

#[uniffi::export]
pub fn x_post_derive_token(id: String) -> String {
    derive_x_embed_token(&id)
}

#[uniffi::export]
pub fn x_post_js_radix_string(input: f64, radix: u32) -> String {
    js_radix_string(input, radix)
}

#[uniffi::export]
pub fn x_post_syndication_url(id: String, token: String) -> Option<String> {
    syndication_url(&id, &token)
}

#[uniffi::export]
pub fn x_post_parse_syndication_json(
    raw_json: String,
    canonical_url: String,
) -> Option<XPostEmbedDto> {
    parse_x_post_json(&raw_json, &canonical_url).map(Into::into)
}

#[uniffi::export(async_runtime = "tokio")]
pub async fn x_post_fetch_embed(raw_url: String) -> Option<XPostEmbedDto> {
    fetch_x_post_embed(&raw_url).await.map(Into::into)
}

#[uniffi::export]
pub fn voice_extract_waveform_peaks(samples: Vec<f32>, bars: u32) -> Vec<f32> {
    crate::app::audio_container::extract_waveform_peaks(&samples, bars as usize)
}

#[uniffi::export]
pub fn voice_normalize_waveform_for_display(waveform: Vec<u16>, target_bars: u32) -> Vec<f32> {
    crate::app::audio_container::normalize_waveform_for_display(&waveform, target_bars as usize)
}
