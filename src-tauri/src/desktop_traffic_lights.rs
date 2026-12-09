//! Where the macOS traffic lights sit inside the overlay titlebar.
//!
//! tao's `traffic_light_position` does not place the buttons at `y`. It
//! resizes the titlebar container to `button height + y` and leaves the
//! buttons at AppKit's default offset from the container's bottom edge. That
//! offset and the button height depend on the SDK the binary was linked
//! against: a release build stamped with the macOS 15 SDK gets the legacy
//! 14x16 buttons 6pt above the bottom, a build linked against macOS 26 or
//! later gets 14x14 buttons 9pt above it. A fixed `y` is therefore only
//! centred for one of the two, so the inset is worked out from the metrics
//! this process actually gets.

/// Height of the unified header row the traffic lights share with the page
/// header (`PageNavHeader` / `PageHeader` are 46 CSS px tall).
const HEADER_HEIGHT: f64 = 46.0;

/// Left edge of the close button; the header keeps a 78px safe zone for the
/// three buttons (`PageNavHeader` in `components/page/style.css.ts`).
const INSET_X: f64 = 14.0;

/// Inset for the legacy metrics, used when the buttons cannot be measured.
const FALLBACK_INSET_Y: f64 = 21.0;

/// The `y` to give tao so the buttons' centre lands on the header's centre.
///
/// With a titlebar container of `button_height + y` and the button's bottom
/// edge `button_origin_y` above the container's bottom, the centre is
/// `y + button_height / 2 - button_origin_y` below the window's top edge.
pub(crate) fn inset_y(header_height: f64, button_origin_y: f64, button_height: f64) -> f64 {
    header_height / 2.0 + button_origin_y - button_height / 2.0
}

fn checked_inset_y(metrics: Option<(f64, f64)>) -> f64 {
    metrics
        .map(|(origin_y, height)| inset_y(HEADER_HEIGHT, origin_y, height))
        .filter(|y| y.is_finite() && (0.0..=HEADER_HEIGHT).contains(y))
        .unwrap_or(FALLBACK_INSET_Y)
}

/// The traffic-light position for the main window's builder. Call it on the
/// main thread (Tauri's setup hook), before the window is built.
#[cfg(target_os = "macos")]
pub fn position() -> tauri::LogicalPosition<f64> {
    tauri::LogicalPosition::new(INSET_X, checked_inset_y(default_close_button_metrics()))
}

/// The close button's default `(origin.y, height)` inside the titlebar, read
/// from a window that is never shown.
#[cfg(target_os = "macos")]
fn default_close_button_metrics() -> Option<(f64, f64)> {
    use objc2::MainThreadMarker;
    use objc2_app_kit::{NSBackingStoreType, NSWindow, NSWindowButton, NSWindowStyleMask};
    use objc2_foundation::{NSPoint, NSRect, NSSize};

    let mtm = MainThreadMarker::new()?;
    let style = NSWindowStyleMask::Titled
        | NSWindowStyleMask::Closable
        | NSWindowStyleMask::Miniaturizable
        | NSWindowStyleMask::Resizable
        | NSWindowStyleMask::FullSizeContentView;
    let content = NSRect::new(NSPoint::new(0.0, 0.0), NSSize::new(480.0, 320.0));
    // `defer: true` creates no window-server window; it is dropped unshown.
    let window = unsafe {
        NSWindow::initWithContentRect_styleMask_backing_defer(
            mtm.alloc(),
            content,
            style,
            NSBackingStoreType::Buffered,
            true,
        )
    };
    // Released by the `Retained` drop, never by AppKit on close.
    unsafe { window.setReleasedWhenClosed(false) };
    let close = window.standardWindowButton(NSWindowButton::CloseButton)?;
    let frame = close.frame();
    Some((frame.origin.y, frame.size.height))
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn centres_buttons_linked_against_the_macos_26_sdk() {
        // 14x14 buttons, 9pt above the bottom of a 32pt titlebar.
        assert_eq!(inset_y(46.0, 9.0, 14.0), 25.0);
    }

    #[test]
    fn centres_legacy_buttons() {
        // 14x16 buttons, 6pt above the bottom of a 28pt titlebar.
        assert_eq!(inset_y(46.0, 6.0, 16.0), 21.0);
    }

    #[test]
    fn falls_back_when_the_buttons_cannot_be_measured() {
        assert_eq!(checked_inset_y(None), FALLBACK_INSET_Y);
        assert_eq!(checked_inset_y(Some((f64::NAN, 14.0))), FALLBACK_INSET_Y);
        assert_eq!(checked_inset_y(Some((400.0, 14.0))), FALLBACK_INSET_Y);
        assert_eq!(checked_inset_y(Some((9.0, 14.0))), 25.0);
    }
}
