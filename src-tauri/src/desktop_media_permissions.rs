//! Scoped microphone permission handling for the main desktop webview.
//!
//! - On macOS, Hardened Runtime apps require `com.apple.security.device.audio-input`
//!   in entitlements and an `AVCaptureDevice` authorization check/prompt on the
//!   host app so macOS TCC presents the system microphone dialog and registers
//!   Synara in System Settings → Privacy & Security → Microphone.
//! - On Linux (WebKitGTK), `navigator.mediaDevices.getUserMedia({ audio: true })`
//!   requires media streams enabled on the WebView settings and an explicit
//!   audio-only `UserMediaPermissionRequest` grant.

/// Decide whether a user-media permission request should be granted for voice
/// message recording. Only audio-only requests on the app origin are allowed.
#[cfg(any(target_os = "linux", test))]
fn allow_voice_recording_request(for_audio: bool, for_video: bool) -> bool {
    for_audio && !for_video
}

#[cfg(any(target_os = "linux", test))]
fn is_app_origin_uri(uri: &str) -> bool {
    let Ok(url) = url::Url::parse(uri) else {
        return false;
    };
    let app = url::Url::parse(crate::desktop_navigation::PACKAGED_ASSET_ORIGIN);
    if app
        .as_ref()
        .is_ok_and(|app_url| crate::desktop_navigation::is_app_navigation(app_url, &url))
    {
        return true;
    }
    matches!(url.scheme(), "http" | "https")
        && matches!(url.host_str(), Some("localhost" | "127.0.0.1"))
        && url.username().is_empty()
        && url.password().is_none()
}

#[cfg(target_os = "macos")]
#[link(name = "AVFoundation", kind = "framework")]
extern "C" {}

#[cfg(target_os = "macos")]
pub(crate) async fn request_macos_microphone_permission() -> String {
    use block2::RcBlock;
    use objc2::msg_send;
    use objc2::runtime::{AnyClass, Bool};
    use objc2_foundation::NSString;
    use std::sync::Mutex;

    enum InitialStatus {
        Ready(&'static str),
        Pending(tokio::sync::oneshot::Receiver<bool>),
    }

    // Keep all non-Send Objective-C objects (`AnyClass`, `Retained<NSString>`,
    // `RcBlock`) strictly inside this synchronous block so the returned future
    // remains `Send` across `.await`.
    let initial = {
        let Some(cls) = AnyClass::get(c"AVCaptureDevice") else {
            return "denied".to_owned();
        };
        // AVMediaTypeAudio == @"soun"
        let media_type = NSString::from_str("soun");
        // AVAuthorizationStatus: 0 = NotDetermined, 1 = Restricted, 2 = Denied, 3 = Authorized
        let status: isize =
            unsafe { msg_send![cls, authorizationStatusForMediaType: &*media_type] };
        if status == 3 {
            InitialStatus::Ready("granted")
        } else if status == 1 || status == 2 {
            InitialStatus::Ready("denied")
        } else {
            let (tx, rx) = tokio::sync::oneshot::channel();
            let tx = Mutex::new(Some(tx));
            let completion = RcBlock::new(move |granted: Bool| {
                if let Some(tx) = tx.lock().unwrap_or_else(|p| p.into_inner()).take() {
                    let _ = tx.send(granted.as_bool());
                }
            });
            unsafe {
                let _: () = msg_send![
                    cls,
                    requestAccessForMediaType: &*media_type,
                    completionHandler: &*completion
                ];
            }
            InitialStatus::Pending(rx)
        }
    };

    match initial {
        InitialStatus::Ready(value) => value.to_owned(),
        InitialStatus::Pending(rx) => match rx.await {
            Ok(true) => "granted".to_owned(),
            _ => "denied".to_owned(),
        },
    }
}

/// Request host-level microphone authorization before the webview calls
/// `navigator.mediaDevices.getUserMedia({ audio: true })`.
#[tauri::command]
pub async fn desktop_request_microphone_permission() -> Result<String, String> {
    #[cfg(target_os = "macos")]
    {
        Ok(request_macos_microphone_permission().await)
    }
    #[cfg(not(target_os = "macos"))]
    {
        Ok("granted".to_owned())
    }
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
                settings.set_enable_webaudio(true);
            }
            inner.connect_permission_request(|webview, request| {
                let on_app_origin = webview
                    .uri()
                    .map(|uri| is_app_origin_uri(uri.as_str()))
                    .unwrap_or(false);
                if on_app_origin {
                    if let Ok(user_media) = request.clone().downcast::<UserMediaPermissionRequest>()
                    {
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
    use super::{allow_voice_recording_request, is_app_origin_uri};

    #[test]
    fn allows_only_audio_only_user_media_requests() {
        assert!(allow_voice_recording_request(true, false));
        assert!(!allow_voice_recording_request(true, true));
        assert!(!allow_voice_recording_request(false, true));
        assert!(!allow_voice_recording_request(false, false));
    }

    #[test]
    fn restricts_media_permissions_to_app_origin() {
        assert!(is_app_origin_uri("tauri://localhost/index.html"));
        assert!(is_app_origin_uri("http://localhost:8080/"));
        assert!(is_app_origin_uri("http://127.0.0.1:49152/"));
        assert!(!is_app_origin_uri(
            "https://platform.twitter.com/embed/Tweet.html?id=20"
        ));
        assert!(!is_app_origin_uri("https://example.org/"));
    }
}
