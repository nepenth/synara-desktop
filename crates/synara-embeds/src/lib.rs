//! Shared, SSRF-guarded rich social embed fetchers and parsers for Facebook
//! video/reel links and X posts.
//!
//! Linked only by full desktop and iOS app graphs; never reachable from
//! `synara-nse-core` (ADR 0008).

pub mod facebook;
pub mod ssrf;
pub mod x_post;
