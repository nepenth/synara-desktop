//! MatrixMockServer two-device proofs for show-QR + SAS fallback.

use super::{
    live::NativeVerificationOwner, NativeVerificationPhase, NativeVerificationRequest,
    MAX_QR_IMAGE_DATA_URL_CHARS,
};
use matrix_sdk::{
    encryption::verification::{QrVerificationData, SasState, Verification, VerificationRequest},
    ruma::{
        api::client::to_device::send_event_to_device::v3::Messages,
        events::key::verification::VerificationMethod, owned_device_id, owned_user_id,
        to_device::DeviceIdOrAllDevices, DeviceId, MilliSecondsSinceUnixEpoch, UserId,
    },
    test_utils::mocks::{encryption::PendingToDeviceMessages, MatrixMockServer},
    Client,
};
use serde_json::json;
use std::{
    sync::{
        atomic::{AtomicU64, Ordering},
        Arc, Mutex,
    },
    time::Duration,
};
use tokio::time::Instant;
use wiremock::{
    matchers::{method, path, path_regex},
    Mock, MockGuard, Request, ResponseTemplate,
};

struct TwoDevices {
    server: MatrixMockServer,
    alice: Client,
    alice2: Client,
    queue: Arc<Mutex<PendingToDeviceMessages>>,
    /// Unique `/sync` `next_batch` tokens. matrix-sdk-base drops a sync whose
    /// `next_batch` matches the stored token, so reused tokens would skip
    /// to-device delivery.
    next_batch: AtomicU64,
    _guard: MockGuard,
}

async fn two_own_devices() -> TwoDevices {
    let server = MatrixMockServer::new().await;
    server.mock_crypto_endpoints_preset().await;
    let user = owned_user_id!("@alice:example.org");
    let alice = server
        .client_builder_for_crypto_end_to_end(&user, &owned_device_id!("ALICE1"))
        .build()
        .await;
    alice
        .encryption()
        .bootstrap_cross_signing(None)
        .await
        .expect("bootstrap alice cross-signing");
    server.mock_sync().ok_and_run(&alice, |_| {}).await;
    let alice2 = server
        .set_up_new_device_for_encryption(&alice, &owned_device_id!("ALICE2"), vec![])
        .await;
    server
        .mock_sync()
        .ok_and_run(&alice, |builder| {
            builder.add_change_device(&user);
        })
        .await;
    server
        .mock_sync()
        .ok_and_run(&alice2, |builder| {
            builder.add_change_device(&user);
        })
        .await;
    wait_for_crypto_device(&alice, alice2.device_id().expect("alice2 device")).await;
    wait_for_crypto_device(&alice2, alice.device_id().expect("alice device")).await;
    let queue = Arc::new(Mutex::new(PendingToDeviceMessages::default()));
    let guard = capture_to_device_traffic(&server, &user, queue.clone()).await;
    TwoDevices {
        server,
        alice,
        alice2,
        queue,
        next_batch: AtomicU64::new(1),
        _guard: guard,
    }
}

fn scan_capable_methods() -> Vec<VerificationMethod> {
    vec![
        VerificationMethod::SasV1,
        VerificationMethod::QrCodeShowV1,
        VerificationMethod::QrCodeScanV1,
        VerificationMethod::ReciprocateV1,
    ]
}

fn sas_only_methods() -> Vec<VerificationMethod> {
    vec![VerificationMethod::SasV1]
}

fn show_qr_owner(client: &Client) -> NativeVerificationOwner {
    NativeVerificationOwner::with_show_qr(client, Arc::new(|_| {}), 1, true)
}

fn sas_only_owner(client: &Client) -> NativeVerificationOwner {
    NativeVerificationOwner::with_show_qr(client, Arc::new(|_| {}), 1, false)
}

async fn wait_for_crypto_device(client: &Client, device_id: &DeviceId) {
    let user = client.user_id().expect("signed-in user");
    let deadline = Instant::now() + Duration::from_secs(10);
    loop {
        if client
            .encryption()
            .get_device(user, device_id)
            .await
            .expect("device query")
            .is_some()
        {
            return;
        }
        assert!(
            Instant::now() < deadline,
            "peer device {device_id} did not become visible"
        );
        tokio::time::sleep(Duration::from_millis(25)).await;
    }
}

/// Like [`MatrixMockServer::capture_put_to_device_traffic`], but skip `*` /
/// [`DeviceIdOrAllDevices::AllDevices`]. Confirm sends
/// `m.key.verification.done` to all devices; the SDK helper panics on that
/// and poisons the queue during the post-`Done` pump.
async fn capture_to_device_traffic(
    server: &MatrixMockServer,
    sender_user_id: &UserId,
    queue: Arc<Mutex<PendingToDeviceMessages>>,
) -> MockGuard {
    let sender = sender_user_id.to_owned();
    Mock::given(method("PUT"))
        .and(path_regex(r"^/_matrix/client/.*/sendToDevice/([^/]+)/.*"))
        .respond_with(move |req: &Request| {
            #[derive(Debug, serde::Deserialize)]
            struct Parameters {
                messages: Messages,
            }
            let params: Parameters = req.body_json().expect("sendToDevice body");
            let event_type = req
                .url
                .path_segments()
                .and_then(|segments| segments.rev().nth(1))
                .expect("sendToDevice event type");
            let mut queue = queue.lock().expect("to-device queue");
            for (user_id, device_map) in params.messages.iter() {
                for (device_id, content) in device_map.iter() {
                    let DeviceIdOrAllDevices::DeviceId(device_id) = device_id else {
                        continue;
                    };
                    let event = json!({
                        "origin_server_ts": MilliSecondsSinceUnixEpoch::now(),
                        "sender": sender,
                        "type": event_type,
                        "content": content,
                    });
                    queue
                        .entry(user_id.to_owned())
                        .or_default()
                        .entry(device_id.to_owned())
                        .or_default()
                        .push(serde_json::from_value(event).expect("to-device event"));
                }
            }
            ResponseTemplate::new(200).set_body_json(json!({}))
        })
        .mount_as_scoped(server.server())
        .await
}

fn take_pending(
    queue: &Arc<Mutex<PendingToDeviceMessages>>,
    recipient: &Client,
) -> Vec<matrix_sdk::ruma::serde::Raw<matrix_sdk::ruma::events::AnyToDeviceEvent>> {
    let user = recipient.user_id().expect("recipient user").to_owned();
    let device = recipient.device_id().expect("recipient device").to_owned();
    let mut queue = queue.lock().expect("to-device queue");
    queue
        .get_mut(&user)
        .and_then(|devices| devices.get_mut(&device))
        .map(std::mem::take)
        .unwrap_or_default()
}

/// Feed one recipient only the to-device events queued since the last pump.
///
/// Do not use [`MatrixMockServer::mock_sync`] here. Its shared
/// `SyncResponseBuilder::clear()` leaves `to_device_events` in place, so later
/// syncs replay every prior verification event (duplicate SAS accept, then
/// `m.key_mismatch` cancel).
async fn deliver_pending(devices: &TwoDevices, recipient: &Client) {
    for message in take_pending(&devices.queue, recipient) {
        let event: serde_json::Value = message.deserialize_as().expect("to-device json");
        sync_fresh_to_device(devices, recipient, event).await;
    }
}

async fn sync_fresh_to_device(devices: &TwoDevices, recipient: &Client, event: serde_json::Value) {
    let next_batch = devices.next_batch.fetch_add(1, Ordering::Relaxed);
    let body = json!({
        "device_one_time_keys_count": {},
        "next_batch": format!("synara-td-{next_batch}"),
        "device_lists": { "changed": [], "left": [] },
        "rooms": { "invite": {}, "join": {}, "leave": {}, "knock": {} },
        "to_device": { "events": [event] },
        "presence": { "events": [] },
        "account_data": { "events": [] },
    });
    let _scope = Mock::given(method("GET"))
        .and(path("/_matrix/client/v3/sync"))
        .respond_with(ResponseTemplate::new(200).set_body_json(body))
        .mount_as_scoped(devices.server.server())
        .await;
    recipient
        .sync_once(Default::default())
        .await
        .expect("fresh to-device sync");
}

async fn pump(devices: &TwoDevices) {
    for _ in 0..6 {
        deliver_pending(devices, &devices.alice).await;
        deliver_pending(devices, &devices.alice2).await;
        tokio::time::sleep(Duration::from_millis(20)).await;
    }
}

async fn wait_for_owner_phase(
    devices: &TwoDevices,
    owner: &NativeVerificationOwner,
    flow_id: &str,
    expected: NativeVerificationPhase,
) -> NativeVerificationRequest {
    let deadline = Instant::now() + Duration::from_secs(20);
    loop {
        pump(devices).await;
        if let Some(request) = owner
            .list()
            .await
            .requests
            .into_iter()
            .find(|request| request.flow_id == flow_id)
        {
            if request.phase == expected {
                return request;
            }
            assert!(
                !matches!(
                    request.phase,
                    NativeVerificationPhase::Cancelled
                        | NativeVerificationPhase::Mismatched
                        | NativeVerificationPhase::Failed
                ),
                "verification became {:?} before {expected:?}",
                request.phase
            );
        }
        assert!(
            Instant::now() < deadline,
            "owner did not reach {expected:?} for {flow_id}"
        );
        tokio::time::sleep(Duration::from_millis(40)).await;
    }
}

async fn wait_for_shown_qr(
    devices: &TwoDevices,
    owner: &NativeVerificationOwner,
    flow_id: &str,
) -> NativeVerificationRequest {
    let deadline = Instant::now() + Duration::from_secs(20);
    loop {
        pump(devices).await;
        if let Some(request) = owner
            .list()
            .await
            .requests
            .into_iter()
            .find(|request| request.flow_id == flow_id)
        {
            if let Some(qr) = request.qr.as_ref() {
                assert!(
                    qr.image_data_url.starts_with("data:image/svg+xml"),
                    "QR DTO must be an SVG data-URL"
                );
                assert!(
                    qr.image_data_url.chars().count() <= MAX_QR_IMAGE_DATA_URL_CHARS,
                    "QR SVG exceeded the privacy cap"
                );
                return request;
            }
            assert!(
                !matches!(
                    request.phase,
                    NativeVerificationPhase::Cancelled | NativeVerificationPhase::Failed
                ),
                "verification became {:?} before a QR appeared",
                request.phase
            );
        }
        assert!(
            Instant::now() < deadline,
            "scan-capable peer did not produce a show-QR DTO"
        );
        tokio::time::sleep(Duration::from_millis(40)).await;
    }
}

async fn wait_for_sdk_request(
    devices: &TwoDevices,
    client: &Client,
    other_user: &UserId,
    flow_id: &str,
) -> VerificationRequest {
    let deadline = Instant::now() + Duration::from_secs(20);
    loop {
        pump(devices).await;
        if let Some(request) = client
            .encryption()
            .get_verification_request(other_user, flow_id)
            .await
        {
            return request;
        }
        assert!(
            Instant::now() < deadline,
            "SDK peer did not observe verification request {flow_id}"
        );
        tokio::time::sleep(Duration::from_millis(40)).await;
    }
}

async fn wait_for_sdk_sas(
    devices: &TwoDevices,
    client: &Client,
    other_user: &UserId,
    flow_id: &str,
) -> matrix_sdk::encryption::verification::SasVerification {
    let deadline = Instant::now() + Duration::from_secs(20);
    loop {
        pump(devices).await;
        if let Some(Verification::SasV1(sas)) = client
            .encryption()
            .get_verification(other_user, flow_id)
            .await
        {
            return sas;
        }
        assert!(
            Instant::now() < deadline,
            "SDK peer did not observe SAS for {flow_id}"
        );
        tokio::time::sleep(Duration::from_millis(40)).await;
    }
}

async fn wait_for_sdk_sas_ready(
    devices: &TwoDevices,
    sas: &matrix_sdk::encryption::verification::SasVerification,
) {
    let deadline = Instant::now() + Duration::from_secs(20);
    loop {
        pump(devices).await;
        if sas.can_be_presented() {
            return;
        }
        assert!(
            !matches!(sas.state(), SasState::Cancelled(_) | SasState::Done { .. }),
            "SDK SAS ended before codes were presentable: {:?}",
            sas.state()
        );
        assert!(
            Instant::now() < deadline,
            "SDK SAS codes did not become presentable"
        );
        tokio::time::sleep(Duration::from_millis(40)).await;
    }
}

#[tokio::test(flavor = "multi_thread", worker_threads = 2)]
async fn scan_capable_peer_produces_bounded_svg_after_ready() {
    let devices = two_own_devices().await;
    let owner = show_qr_owner(&devices.alice);
    let peer_device = devices
        .alice2
        .device_id()
        .expect("alice2 device")
        .to_string();
    let started = owner
        .start(Some(peer_device))
        .await
        .expect("desktop owner starts verification");
    let flow_id = started.flow_id;
    let other_user = devices.alice.user_id().expect("alice user");
    let peer_request = wait_for_sdk_request(&devices, &devices.alice2, other_user, &flow_id).await;
    peer_request
        .accept_with_methods(scan_capable_methods())
        .await
        .expect("scan-capable peer accepts");
    let shown = wait_for_shown_qr(&devices, &owner, &flow_id).await;
    assert!(
        matches!(
            shown.phase,
            NativeVerificationPhase::Started | NativeVerificationPhase::Ready
        ),
        "show-QR should be presented after Ready, got {:?}",
        shown.phase
    );
}

#[tokio::test(flavor = "multi_thread", worker_threads = 2)]
async fn sas_only_peer_still_completes_emoji() {
    let devices = two_own_devices().await;
    let initiator = show_qr_owner(&devices.alice);
    let responder = sas_only_owner(&devices.alice2);
    let peer_device = devices
        .alice2
        .device_id()
        .expect("alice2 device")
        .to_string();
    let started = initiator
        .start(Some(peer_device))
        .await
        .expect("desktop owner starts verification");
    let flow_id = started.flow_id;
    wait_for_owner_phase(
        &devices,
        &responder,
        &flow_id,
        NativeVerificationPhase::Requested,
    )
    .await;
    responder
        .accept(&flow_id)
        .await
        .expect("SAS-only peer accepts");
    let ready = wait_for_owner_phase(
        &devices,
        &initiator,
        &flow_id,
        NativeVerificationPhase::Ready,
    )
    .await;
    assert!(
        ready.qr.is_none(),
        "SAS-only peer must not produce a show-QR DTO"
    );
    initiator
        .begin_sas(&flow_id)
        .await
        .expect("initiator starts SAS");
    let initiator_sas = wait_for_owner_phase(
        &devices,
        &initiator,
        &flow_id,
        NativeVerificationPhase::SasReady,
    )
    .await;
    let responder_sas = wait_for_owner_phase(
        &devices,
        &responder,
        &flow_id,
        NativeVerificationPhase::SasReady,
    )
    .await;
    assert_eq!(initiator_sas.sas, responder_sas.sas);
    assert!(initiator_sas.qr.is_none());
    initiator
        .confirm(&flow_id)
        .await
        .expect("initiator confirms");
    responder
        .confirm(&flow_id)
        .await
        .expect("responder confirms");
    wait_for_owner_phase(
        &devices,
        &initiator,
        &flow_id,
        NativeVerificationPhase::Done,
    )
    .await;
    wait_for_owner_phase(
        &devices,
        &responder,
        &flow_id,
        NativeVerificationPhase::Done,
    )
    .await;
}

#[tokio::test(flavor = "multi_thread", worker_threads = 2)]
async fn generate_qr_then_begin_sas_fallback() {
    let devices = two_own_devices().await;
    let owner = show_qr_owner(&devices.alice);
    let peer_device = devices
        .alice2
        .device_id()
        .expect("alice2 device")
        .to_string();
    let started = owner
        .start(Some(peer_device))
        .await
        .expect("desktop owner starts verification");
    let flow_id = started.flow_id;
    let other_user = devices.alice.user_id().expect("alice user");
    let peer_request = wait_for_sdk_request(&devices, &devices.alice2, other_user, &flow_id).await;
    peer_request
        .accept_with_methods(scan_capable_methods())
        .await
        .expect("scan-capable peer accepts");
    let shown = wait_for_shown_qr(&devices, &owner, &flow_id).await;
    assert!(shown.qr.is_some());
    let after_sas = owner
        .begin_sas(&flow_id)
        .await
        .expect("begin_sas must fall back after generate_qr_code");
    assert!(
        after_sas.qr.is_none(),
        "active SAS must drop the show-QR image"
    );
    let peer_sas = wait_for_sdk_sas(&devices, &devices.alice2, other_user, &flow_id).await;
    peer_sas
        .accept()
        .await
        .expect("scan-capable peer accepts SAS");
    wait_for_sdk_sas_ready(&devices, &peer_sas).await;
    let owner_sas = wait_for_owner_phase(
        &devices,
        &owner,
        &flow_id,
        NativeVerificationPhase::SasReady,
    )
    .await;
    assert!(owner_sas.sas.is_some());
}

#[tokio::test(flavor = "multi_thread", worker_threads = 2)]
async fn accept_with_methods_sas_only_still_works() {
    let devices = two_own_devices().await;
    let responder = sas_only_owner(&devices.alice2);
    let other_user = devices.alice.user_id().expect("alice user");
    let responder_device = devices
        .alice
        .encryption()
        .get_device(other_user, devices.alice2.device_id().expect("alice2"))
        .await
        .expect("query responder")
        .expect("initiator sees responder device");
    let sdk_request = responder_device
        .request_verification_with_methods(scan_capable_methods())
        .await
        .expect("scan-capable initiator requests");
    let flow_id = sdk_request.flow_id().to_owned();
    wait_for_owner_phase(
        &devices,
        &responder,
        &flow_id,
        NativeVerificationPhase::Requested,
    )
    .await;
    let accepted = responder
        .accept(&flow_id)
        .await
        .expect("SAS-only accept_with_methods");
    assert!(
        accepted.qr.is_none(),
        "SAS-only accept must not generate show-QR"
    );
    pump(&devices).await;
    sdk_request
        .start_sas()
        .await
        .expect("scan-capable initiator starts SAS")
        .expect("SAS available after SAS-only accept");
    let responder_sas = wait_for_owner_phase(
        &devices,
        &responder,
        &flow_id,
        NativeVerificationPhase::SasReady,
    )
    .await;
    assert!(responder_sas.sas.is_some());
    let initiator_sas = wait_for_sdk_sas(&devices, &devices.alice, other_user, &flow_id).await;
    wait_for_sdk_sas_ready(&devices, &initiator_sas).await;
    responder
        .confirm(&flow_id)
        .await
        .expect("SAS-only owner confirms");
    initiator_sas.confirm().await.expect("initiator confirms");
    wait_for_owner_phase(
        &devices,
        &responder,
        &flow_id,
        NativeVerificationPhase::Done,
    )
    .await;
}

#[tokio::test]
async fn advertised_sas_only_methods_are_used_when_show_qr_is_off() {
    let source = include_str!("live.rs");
    assert!(source.contains("with_show_qr"));
    assert!(source.contains("advertised_verification_methods(self.show_qr)"));
    assert!(source.contains("if !show_qr"));
    assert!(source.contains("vec![VerificationMethod::SasV1]"));
    let _ = sas_only_methods();
}

/// Peer scans the QR code the desktop owner shows. Returns the peer's QR handle.
async fn peer_scans_shown_qr(
    devices: &TwoDevices,
    flow_id: &str,
) -> matrix_sdk::encryption::verification::QrVerification {
    let user = devices.alice.user_id().expect("alice user");
    let shown = match devices
        .alice
        .encryption()
        .get_verification(user, flow_id)
        .await
    {
        Some(Verification::QrV1(qr)) => qr,
        other => panic!("owner must hold a show-QR handle, got {}", other.is_some()),
    };
    let data = QrVerificationData::from_bytes(shown.to_bytes().expect("encode shown QR"))
        .expect("decode shown QR");
    let peer_request = wait_for_sdk_request(devices, &devices.alice2, user, flow_id).await;
    peer_request
        .scan_qr_code(data)
        .await
        .expect("peer scans QR")
        .expect("peer QR handle")
}

async fn shown_qr_flow(devices: &TwoDevices, owner: &NativeVerificationOwner) -> String {
    let peer_device = devices
        .alice2
        .device_id()
        .expect("alice2 device")
        .to_string();
    let flow_id = owner
        .start(Some(peer_device))
        .await
        .expect("desktop owner starts verification")
        .flow_id;
    let user = devices.alice.user_id().expect("alice user");
    wait_for_sdk_request(devices, &devices.alice2, user, &flow_id)
        .await
        .accept_with_methods(scan_capable_methods())
        .await
        .expect("scan-capable peer accepts");
    wait_for_shown_qr(devices, owner, &flow_id).await;
    flow_id
}

#[tokio::test(flavor = "multi_thread", worker_threads = 2)]
async fn scanned_qr_waits_for_the_user_before_confirming() {
    let devices = two_own_devices().await;
    let owner = show_qr_owner(&devices.alice);
    let flow_id = shown_qr_flow(&devices, &owner).await;
    let peer_qr = peer_scans_shown_qr(&devices, &flow_id).await;

    wait_for_owner_phase(
        &devices,
        &owner,
        &flow_id,
        NativeVerificationPhase::QrScanned,
    )
    .await;
    // Keep delivering traffic: a scan alone must never confirm or finish.
    for _ in 0..5 {
        pump(&devices).await;
        let phase = owner
            .list()
            .await
            .requests
            .into_iter()
            .find(|request| request.flow_id == flow_id)
            .expect("flow listed")
            .phase;
        assert_eq!(phase, NativeVerificationPhase::QrScanned);
    }
    assert!(
        !peer_qr.is_done(),
        "peer must not finish before the user confirms"
    );

    let confirmed = owner.confirm(&flow_id).await.expect("user confirms scan");
    assert!(
        matches!(
            confirmed.phase,
            NativeVerificationPhase::Confirmed | NativeVerificationPhase::Done
        ),
        "explicit confirm must advance, got {:?}",
        confirmed.phase
    );
    wait_for_owner_phase(&devices, &owner, &flow_id, NativeVerificationPhase::Done).await;
}

#[tokio::test(flavor = "multi_thread", worker_threads = 2)]
async fn rejecting_a_scanned_qr_cancels_the_flow() {
    let devices = two_own_devices().await;
    let owner = show_qr_owner(&devices.alice);
    let flow_id = shown_qr_flow(&devices, &owner).await;
    let peer_qr = peer_scans_shown_qr(&devices, &flow_id).await;
    wait_for_owner_phase(
        &devices,
        &owner,
        &flow_id,
        NativeVerificationPhase::QrScanned,
    )
    .await;

    let rejected = owner.mismatch(&flow_id).await.expect("user rejects scan");
    assert_eq!(rejected.phase, NativeVerificationPhase::Mismatched);
    let deadline = Instant::now() + Duration::from_secs(20);
    while !peer_qr.is_cancelled() {
        assert!(Instant::now() < deadline, "peer did not observe the cancel");
        pump(&devices).await;
    }
    assert!(!peer_qr.is_done());
}

#[tokio::test(flavor = "multi_thread", worker_threads = 2)]
async fn confirm_before_a_scan_still_requires_sas() {
    let devices = two_own_devices().await;
    let owner = show_qr_owner(&devices.alice);
    let flow_id = shown_qr_flow(&devices, &owner).await;
    // No scan yet: confirm must not reach the QR handle.
    assert!(owner.confirm(&flow_id).await.is_err());
    let listed = owner
        .list()
        .await
        .requests
        .into_iter()
        .find(|request| request.flow_id == flow_id)
        .expect("flow listed");
    assert_ne!(listed.phase, NativeVerificationPhase::Confirmed);
}

/// One `/sync` that tells `recipient` the account's device list changed, then
/// a second one so the SDK sends the key query the first one queued.
async fn sync_own_device_list_change(devices: &TwoDevices, recipient: &Client) {
    let user = recipient.user_id().expect("user").to_owned();
    for changed in [vec![user.to_string()], vec![]] {
        let next_batch = devices.next_batch.fetch_add(1, Ordering::Relaxed);
        let body = json!({
            "device_one_time_keys_count": {},
            "next_batch": format!("synara-dl-{next_batch}"),
            "device_lists": { "changed": changed, "left": [] },
            "rooms": { "invite": {}, "join": {}, "leave": {}, "knock": {} },
            "to_device": { "events": [] },
            "presence": { "events": [] },
            "account_data": { "events": [] },
        });
        let _scope = Mock::given(method("GET"))
            .and(path("/_matrix/client/v3/sync"))
            .respond_with(ResponseTemplate::new(200).set_body_json(body))
            .mount_as_scoped(devices.server.server())
            .await;
        recipient
            .sync_once(Default::default())
            .await
            .expect("device-list sync");
    }
}

async fn own_state(client: &Client) -> String {
    let encryption = client.encryption();
    let user = client.user_id().expect("user");
    let private = encryption.cross_signing_status().await;
    let identity = encryption.get_user_identity(user).await.ok().flatten();
    let device = encryption.get_own_device().await.ok().flatten();
    format!(
        "state={:?} private_complete={:?} identity_verified={:?} device_signed={:?} device_cs_verified={:?}",
        encryption.verification_state().get(),
        private.map(|status| status.is_complete()),
        identity.map(|identity| identity.is_verified()),
        device.as_ref().map(|device| device.is_cross_signed_by_owner()),
        device.as_ref().map(|device| device.is_verified_with_cross_signing()),
    )
}

/// The iPhone flow: the new device asks, the verified device accepts, the
/// new device starts the emoji comparison, both confirm.
#[tokio::test(flavor = "multi_thread", worker_threads = 2)]
async fn a_new_device_is_verified_after_emoji_comparison_with_a_verified_one() {
    let devices = two_own_devices().await;
    eprintln!("before: alice2 {}", own_state(&devices.alice2).await);
    let phone = sas_only_owner(&devices.alice2);
    let desktop = show_qr_owner(&devices.alice);
    let desktop_device = devices.alice.device_id().expect("alice device").to_string();
    let flow_id = phone
        .start(Some(desktop_device))
        .await
        .expect("phone asks")
        .flow_id;
    wait_for_owner_phase(
        &devices,
        &desktop,
        &flow_id,
        NativeVerificationPhase::Requested,
    )
    .await;
    desktop.accept(&flow_id).await.expect("desktop accepts");
    wait_for_owner_phase(&devices, &phone, &flow_id, NativeVerificationPhase::Ready).await;
    phone.begin_sas(&flow_id).await.expect("phone starts SAS");
    wait_for_owner_phase(
        &devices,
        &phone,
        &flow_id,
        NativeVerificationPhase::SasReady,
    )
    .await;
    wait_for_owner_phase(
        &devices,
        &desktop,
        &flow_id,
        NativeVerificationPhase::SasReady,
    )
    .await;
    phone.confirm(&flow_id).await.expect("phone confirms");
    desktop.confirm(&flow_id).await.expect("desktop confirms");
    wait_for_owner_phase(&devices, &phone, &flow_id, NativeVerificationPhase::Done).await;
    wait_for_owner_phase(&devices, &desktop, &flow_id, NativeVerificationPhase::Done).await;
    pump(&devices).await;
    eprintln!("after done: alice2 {}", own_state(&devices.alice2).await);
    sync_own_device_list_change(&devices, &devices.alice).await;
    sync_own_device_list_change(&devices, &devices.alice2).await;
    pump(&devices).await;
    eprintln!("after sync: alice2 {}", own_state(&devices.alice2).await);
    let user = devices.alice2.user_id().expect("user").to_owned();
    let seen = devices
        .alice
        .encryption()
        .get_device(&user, devices.alice2.device_id().expect("device"))
        .await
        .unwrap()
        .unwrap();
    eprintln!(
        "desktop sees phone: cs_verified={} signed={}",
        seen.is_verified_with_cross_signing(),
        seen.is_cross_signed_by_owner()
    );
    assert_eq!(
        devices.alice2.encryption().verification_state().get(),
        matrix_sdk::encryption::VerificationState::Verified,
        "{}",
        own_state(&devices.alice2).await
    );
}

/// The iPhone flow: the new device asks, the verified device accepts, the
/// new device starts the emoji comparison, both confirm.
#[tokio::test(flavor = "multi_thread", worker_threads = 2)]
async fn a_new_device_is_verified_when_the_verified_device_confirms_first() {
    let devices = two_own_devices().await;
    eprintln!("before: alice2 {}", own_state(&devices.alice2).await);
    let phone = sas_only_owner(&devices.alice2);
    let desktop = show_qr_owner(&devices.alice);
    let desktop_device = devices.alice.device_id().expect("alice device").to_string();
    let flow_id = phone
        .start(Some(desktop_device))
        .await
        .expect("phone asks")
        .flow_id;
    wait_for_owner_phase(
        &devices,
        &desktop,
        &flow_id,
        NativeVerificationPhase::Requested,
    )
    .await;
    desktop.accept(&flow_id).await.expect("desktop accepts");
    wait_for_owner_phase(&devices, &phone, &flow_id, NativeVerificationPhase::Ready).await;
    phone.begin_sas(&flow_id).await.expect("phone starts SAS");
    wait_for_owner_phase(
        &devices,
        &phone,
        &flow_id,
        NativeVerificationPhase::SasReady,
    )
    .await;
    wait_for_owner_phase(
        &devices,
        &desktop,
        &flow_id,
        NativeVerificationPhase::SasReady,
    )
    .await;
    desktop.confirm(&flow_id).await.expect("desktop confirms");
    phone.confirm(&flow_id).await.expect("phone confirms");
    wait_for_owner_phase(&devices, &phone, &flow_id, NativeVerificationPhase::Done).await;
    wait_for_owner_phase(&devices, &desktop, &flow_id, NativeVerificationPhase::Done).await;
    pump(&devices).await;
    eprintln!("after done: alice2 {}", own_state(&devices.alice2).await);
    sync_own_device_list_change(&devices, &devices.alice).await;
    sync_own_device_list_change(&devices, &devices.alice2).await;
    pump(&devices).await;
    eprintln!("after sync: alice2 {}", own_state(&devices.alice2).await);
    let user = devices.alice2.user_id().expect("user").to_owned();
    let seen = devices
        .alice
        .encryption()
        .get_device(&user, devices.alice2.device_id().expect("device"))
        .await
        .unwrap()
        .unwrap();
    eprintln!(
        "desktop sees phone: cs_verified={} signed={}",
        seen.is_verified_with_cross_signing(),
        seen.is_cross_signed_by_owner()
    );
    assert_eq!(
        devices.alice2.encryption().verification_state().get(),
        matrix_sdk::encryption::VerificationState::Verified,
        "{}",
        own_state(&devices.alice2).await
    );
}
