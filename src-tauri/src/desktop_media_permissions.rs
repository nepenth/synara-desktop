//! Scoped microphone permission handling for the main desktop webview.
//!
//! On Linux (WebKitGTK), `navigator.mediaDevices.getUserMedia({ audio: true })`
//! requires media streams enabled on the WebView settings and an explicit
//! `permission-request` signal decision. Only audio-only `UserMediaPermissionRequest`
//! grants are permitted on the main app window; camera, geolocation, notifications,
//! and any other permission requests are denied.

/// Decide whether a user-media permission request should be granted for voice
/// message recording. Only audio-only requests are allowed.
#[cfg(any(target_os = "linux", test))]
fn allow_voice_recording_request(for_audio: bool, for_video: bool) -> bool {
    for_audio && !for_video
}

#[cfg(target_os = "linux")]
pub fn install<R: tauri::Runtime>(window: &tauri::WebviewWindow<R>) -> Result<(), String> {
    window
        .with_webview(|webview| {
            use webkit2gtk::glib::object::Cast;
            use webkit2gtk::{
                PermissionRequestExt, SettingsExt, UserMediaPermissionRequest,
                UserMediaPermissionRequestExt, WebViewExt,
            };

            let inner = webview.inner();
            if let Some(settings) = inner.settings() {
                settings.set_enable_media_stream(true);
            }
            inner.connect_permission_request(|_webview, request| {
                if let Ok(user_media) = request.clone().downcast::<UserMediaPermissionRequest>() {
                    if allow_voice_recording_request(
                        user_media.is_for_audio_device(),
                        user_media.is_for_video_device(),
                    ) {
                        request.allow();
                    } else {
                        request.deny();
                    }
                    return true;
                }
                request.deny();
                true
            });
        })
        .map_err(|error| format!("Unable to configure WebKit media permissions: {error}"))
}

#[cfg(not(target_os = "linux"))]
pub fn install<R: tauri::Runtime>(_window: &tauri::WebviewWindow<R>) -> Result<(), String> {
    Ok(())
}

#[cfg(test)]
mod tests {
    use super::allow_voice_recording_request;

    #[test]
    fn allows_only_audio_only_user_media_requests() {
        assert!(allow_voice_recording_request(true, false));
        assert!(!allow_voice_recording_request(true, true));
        assert!(!allow_voice_recording_request(false, true));
        assert!(!allow_voice_recording_request(false, false));
    }
}
