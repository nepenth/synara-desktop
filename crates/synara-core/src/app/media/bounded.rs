//! Bounded Matrix media download owner.
//!
//! The SDK's high-level media helper materializes the complete response before
//! callers can inspect its length. This path reuses the SDK's configured HTTP
//! client and native access token, but rejects oversized Content-Length values
//! and stops chunked responses as soon as the product cap is crossed. An
//! expired access token is refreshed once through the SDK. Display callers go
//! through [`super::cache::fetch_media_cached`].
//!
//! Like the SDK's own media requests, a download has no total deadline: the
//! client-wide request timeout would otherwise cover the whole body and fail
//! every large file on a slow link. Instead each wait (response headers, then
//! every body chunk) is bounded by [`MEDIA_STALL_TIMEOUT`], so a transfer that
//! keeps making progress finishes and one that stops fails.

use std::io::{Cursor, Read};
use std::time::Duration;

use futures_util::StreamExt;
use matrix_sdk::{
    media::{MediaFormat, MediaRequestParameters},
    ruma::{events::room::MediaSource, MxcUri},
    Client,
};
use reqwest::{Response, StatusCode, Url};

/// Longest wait for response headers or for the next body chunk.
const MEDIA_STALL_TIMEOUT: Duration = Duration::from_secs(30);

/// What a download has reached, for callers that show progress.
///
/// `Started` comes once the homeserver accepted the request, with its
/// Content-Length when it sent one (ciphertext size for encrypted media).
/// `Received` follows every body chunk with the running byte count, so callers
/// throttle it themselves. `Downloaded` marks the end of the network part;
/// decryption, if any, runs after it.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum MediaDownloadProgress {
    Started { total: Option<u64> },
    Received { received: u64 },
    Downloaded,
}

/// A progress observer; [`no_progress`] for callers that do not show any.
pub type MediaProgressSink<'a> = &'a mut (dyn FnMut(MediaDownloadProgress) + Send);

fn no_progress(_: MediaDownloadProgress) {}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum BoundedMediaError {
    InvalidUri,
    MissingSession,
    RequestFailed,
    TooLarge,
    DecryptionFailed,
}

fn endpoint_url(
    client: &Client,
    uri: &MxcUri,
    format: &MediaFormat,
    authenticated_endpoint: bool,
) -> Result<Url, BoundedMediaError> {
    let (server_name, media_id) = uri.parts().map_err(|_| BoundedMediaError::InvalidUri)?;
    let mut url = client.homeserver();
    url.set_query(None);
    url.set_fragment(None);

    let mut base_segments = url
        .path_segments()
        .ok_or(BoundedMediaError::InvalidUri)?
        .filter(|segment| !segment.is_empty())
        .map(str::to_owned)
        .collect::<Vec<_>>();
    if authenticated_endpoint {
        base_segments.extend(["_matrix", "client", "v1", "media"].map(str::to_owned));
    } else {
        base_segments.extend(["_matrix", "media", "v3"].map(str::to_owned));
    }
    base_segments.push(
        match format {
            MediaFormat::File => "download",
            MediaFormat::Thumbnail(_) => "thumbnail",
        }
        .to_owned(),
    );
    base_segments.push(server_name.as_str().to_owned());
    base_segments.push(media_id.to_owned());

    {
        let mut segments = url
            .path_segments_mut()
            .map_err(|_| BoundedMediaError::InvalidUri)?;
        segments.clear();
        segments.extend(base_segments);
    }

    if let MediaFormat::Thumbnail(settings) = format {
        url.query_pairs_mut()
            .append_pair("width", &settings.width.to_string())
            .append_pair("height", &settings.height.to_string())
            .append_pair("method", settings.method.as_ref())
            .append_pair("animated", if settings.animated { "true" } else { "false" });
    }
    Ok(url)
}

async fn send_media_request(
    client: &Client,
    uri: &MxcUri,
    format: &MediaFormat,
    authenticated_endpoint: bool,
    stall_timeout: Duration,
) -> Result<(Response, String), BoundedMediaError> {
    let url = endpoint_url(client, uri, format, authenticated_endpoint)?;
    let access_token = client
        .access_token()
        .ok_or(BoundedMediaError::MissingSession)?;
    let request = client
        .http_client()
        .raw()
        .get(url)
        .bearer_auth(&access_token)
        // Replaces the client-wide total timeout, which would also cover the
        // body. Every wait is bounded by `stall_timeout` instead.
        .timeout(Duration::MAX)
        .send();
    let response = tokio::time::timeout(stall_timeout, request)
        .await
        .map_err(|_| BoundedMediaError::RequestFailed)?
        .map_err(|_| BoundedMediaError::RequestFailed)?;
    Ok((response, access_token))
}

/// Upper bound on a 401 body read to classify the Matrix error.
const MAX_ERROR_BODY_BYTES: usize = 16 * 1024;

async fn is_unknown_token_response(response: Response, stall_timeout: Duration) -> bool {
    let Ok(body) = read_body_bounded(
        response,
        MAX_ERROR_BODY_BYTES,
        stall_timeout,
        &mut no_progress,
    )
    .await
    else {
        return false;
    };
    serde_json::from_slice::<serde_json::Value>(&body)
        .ok()
        .and_then(|value| value.get("errcode")?.as_str().map(str::to_owned))
        .is_some_and(|errcode| errcode == "M_UNKNOWN_TOKEN")
}

/// Send one media request, refreshing the access token at most once.
///
/// This path bypasses the SDK request pipeline (to bound the body), so it
/// mirrors the SDK's own `handle_refresh_tokens` behaviour: on
/// `M_UNKNOWN_TOKEN`, refresh through `Client::refresh_access_token` (which
/// serializes with every other refresh and runs the session save callback) and
/// retry. When another caller already rotated the token, retry without a
/// second refresh.
async fn request_media(
    client: &Client,
    uri: &MxcUri,
    format: &MediaFormat,
    authenticated_endpoint: bool,
    stall_timeout: Duration,
) -> Result<Response, BoundedMediaError> {
    let (response, used_token) =
        send_media_request(client, uri, format, authenticated_endpoint, stall_timeout).await?;
    if response.status() != StatusCode::UNAUTHORIZED {
        return Ok(response);
    }
    if !is_unknown_token_response(response, stall_timeout).await {
        return Err(BoundedMediaError::RequestFailed);
    }
    if client.access_token().as_deref() == Some(used_token.as_str()) {
        let refreshable = client
            .session_tokens()
            .is_some_and(|tokens| tokens.refresh_token.is_some());
        if !refreshable || client.refresh_access_token().await.is_err() {
            return Err(BoundedMediaError::RequestFailed);
        }
    }
    let (response, _) =
        send_media_request(client, uri, format, authenticated_endpoint, stall_timeout).await?;
    Ok(response)
}

fn extend_bounded(
    destination: &mut Vec<u8>,
    chunk: &[u8],
    max_bytes: usize,
) -> Result<(), BoundedMediaError> {
    if destination
        .len()
        .checked_add(chunk.len())
        .is_none_or(|size| size > max_bytes)
    {
        return Err(BoundedMediaError::TooLarge);
    }
    destination.extend_from_slice(chunk);
    Ok(())
}

async fn read_response_bounded(
    response: Response,
    max_bytes: usize,
    stall_timeout: Duration,
    on_progress: MediaProgressSink<'_>,
) -> Result<Vec<u8>, BoundedMediaError> {
    if !response.status().is_success() {
        return Err(BoundedMediaError::RequestFailed);
    }
    read_body_bounded(response, max_bytes, stall_timeout, on_progress).await
}

async fn read_body_bounded(
    response: Response,
    max_bytes: usize,
    stall_timeout: Duration,
    on_progress: MediaProgressSink<'_>,
) -> Result<Vec<u8>, BoundedMediaError> {
    if response
        .content_length()
        .is_some_and(|length| length > max_bytes as u64)
    {
        return Err(BoundedMediaError::TooLarge);
    }
    on_progress(MediaDownloadProgress::Started {
        total: response.content_length(),
    });

    let mut bytes = Vec::with_capacity(
        response
            .content_length()
            .unwrap_or_default()
            .min(max_bytes as u64) as usize,
    );
    let mut stream = response.bytes_stream();
    while let Some(chunk) = tokio::time::timeout(stall_timeout, stream.next())
        .await
        .map_err(|_| BoundedMediaError::RequestFailed)?
    {
        let chunk = chunk.map_err(|_| BoundedMediaError::RequestFailed)?;
        extend_bounded(&mut bytes, &chunk, max_bytes)?;
        on_progress(MediaDownloadProgress::Received {
            received: bytes.len() as u64,
        });
    }
    Ok(bytes)
}

pub(super) fn decrypt_attachment_bounded(
    ciphertext: Vec<u8>,
    file: &matrix_sdk::ruma::events::room::EncryptedFile,
    max_bytes: usize,
) -> Result<Vec<u8>, BoundedMediaError> {
    let mut cursor = Cursor::new(ciphertext);
    let mut decryptor =
        matrix_sdk_crypto::AttachmentDecryptor::new(&mut cursor, file.clone().into())
            .map_err(|_| BoundedMediaError::DecryptionFailed)?;
    let mut plaintext = Vec::new();
    decryptor
        .by_ref()
        .take(max_bytes.saturating_add(1) as u64)
        .read_to_end(&mut plaintext)
        .map_err(|_| BoundedMediaError::DecryptionFailed)?;
    if plaintext.len() > max_bytes {
        return Err(BoundedMediaError::TooLarge);
    }
    Ok(plaintext)
}

/// Download and, when needed, decrypt a Matrix media response.
///
/// Plain responses buffer at most `max_bytes`. Encrypted responses buffer at
/// most `max_bytes` of ciphertext plus at most `max_bytes` of plaintext during
/// decrypt (peak ~2× `max_bytes`), because the ciphertext `Cursor` stays alive
/// while the capped plaintext `Vec` is built.
pub async fn download_media_bounded(
    client: &Client,
    request: &MediaRequestParameters,
    max_bytes: usize,
) -> Result<Vec<u8>, BoundedMediaError> {
    download_media_bounded_with_progress(client, request, max_bytes, &mut no_progress).await
}

/// [`download_media_bounded`] that reports [`MediaDownloadProgress`] as the
/// body arrives. Only the final successful response is reported, not a
/// refused or legacy-fallback attempt.
pub async fn download_media_bounded_with_progress(
    client: &Client,
    request: &MediaRequestParameters,
    max_bytes: usize,
    on_progress: MediaProgressSink<'_>,
) -> Result<Vec<u8>, BoundedMediaError> {
    let ciphertext = download_network_bytes_within(
        client,
        request,
        max_bytes,
        MEDIA_STALL_TIMEOUT,
        &mut *on_progress,
    )
    .await?;
    on_progress(MediaDownloadProgress::Downloaded);
    let MediaSource::Encrypted(file) = &request.source else {
        return Ok(ciphertext);
    };
    decrypt_attachment_bounded(ciphertext, file, max_bytes)
}

/// Download and, when needed, decrypt an original file for a plain or
/// encrypted `MediaSource`, reporting [`MediaDownloadProgress`] as chunks arrive.
pub async fn download_file_with_progress(
    client: &Client,
    source: MediaSource,
    max_bytes: usize,
    on_progress: MediaProgressSink<'_>,
) -> Result<Vec<u8>, BoundedMediaError> {
    let request = MediaRequestParameters {
        source,
        format: MediaFormat::File,
    };
    download_media_bounded_with_progress(client, &request, max_bytes, on_progress).await
}

/// Download original file bytes for an unencrypted `mxc://` URI, reporting
/// [`MediaDownloadProgress`] as chunks arrive.
pub async fn download_plain_mxc_file_with_progress(
    client: &Client,
    mxc_uri: matrix_sdk::ruma::OwnedMxcUri,
    max_bytes: usize,
    on_progress: MediaProgressSink<'_>,
) -> Result<Vec<u8>, BoundedMediaError> {
    download_file_with_progress(client, MediaSource::Plain(mxc_uri), max_bytes, on_progress).await
}

/// The bytes the homeserver serves for `request`'s URL and format, before any
/// attachment decryption. At most `max_bytes` are buffered.
pub(super) async fn download_network_bytes_bounded(
    client: &Client,
    request: &MediaRequestParameters,
    max_bytes: usize,
) -> Result<Vec<u8>, BoundedMediaError> {
    download_network_bytes_within(
        client,
        request,
        max_bytes,
        MEDIA_STALL_TIMEOUT,
        &mut no_progress,
    )
    .await
}

async fn download_network_bytes_within(
    client: &Client,
    request: &MediaRequestParameters,
    max_bytes: usize,
    stall_timeout: Duration,
    on_progress: MediaProgressSink<'_>,
) -> Result<Vec<u8>, BoundedMediaError> {
    let uri = request.uri();
    let mut response = request_media(client, uri, &request.format, true, stall_timeout).await?;
    if matches!(
        response.status(),
        StatusCode::NOT_FOUND | StatusCode::METHOD_NOT_ALLOWED
    ) {
        response = request_media(client, uri, &request.format, false, stall_timeout).await?;
    }
    read_response_bounded(response, max_bytes, stall_timeout, on_progress).await
}

#[cfg(test)]
mod tests {
    use std::collections::VecDeque;
    use std::time::{Duration, Instant};

    use matrix_sdk::{
        authentication::matrix::MatrixSession,
        ruma::{
            events::room::{EncryptedFile, MediaSource},
            OwnedDeviceId, OwnedMxcUri, UserId,
        },
        store::RoomLoadSettings,
        Client, SessionMeta, SessionTokens,
    };
    use matrix_sdk_crypto::AttachmentEncryptor;
    use tokio::{
        io::{AsyncReadExt, AsyncWriteExt},
        net::TcpListener,
        sync::oneshot,
    };

    use super::*;

    const LOOPBACK_TEST_TIMEOUT: Duration = Duration::from_secs(10);

    async fn read_request(socket: &mut tokio::net::TcpStream) -> String {
        let mut request = Vec::new();
        let mut chunk = [0_u8; 2_048];
        loop {
            let count = socket.read(&mut chunk).await.expect("read request");
            if count == 0 {
                break;
            }
            request.extend_from_slice(&chunk[..count]);
            if request.windows(4).any(|window| window == b"\r\n\r\n") {
                break;
            }
        }
        String::from_utf8(request).expect("request is ASCII HTTP")
    }

    async fn serve_responses(listener: TcpListener, responses: Vec<String>) -> Vec<String> {
        serve_raw_responses(
            listener,
            responses.into_iter().map(String::into_bytes).collect(),
        )
        .await
    }

    /// [`serve_responses`] for binary bodies such as attachment ciphertext.
    async fn serve_raw_responses(listener: TcpListener, responses: Vec<Vec<u8>>) -> Vec<String> {
        let mut requests = Vec::with_capacity(responses.len());
        let mut responses = VecDeque::from(responses);
        while let Some(next_response) = responses.pop_front() {
            let (mut socket, _) = listener.accept().await.expect("accept media request");
            let request = read_request(&mut socket).await;
            if !request
                .lines()
                .next()
                .is_some_and(|line| line.contains("/media/"))
            {
                socket
                    .write_all(response("404 Not Found", b"").as_bytes())
                    .await
                    .expect("write auxiliary response");
                socket.shutdown().await.expect("close auxiliary response");
                responses.push_front(next_response);
                continue;
            }
            requests.push(request);
            socket
                .write_all(&next_response)
                .await
                .expect("write media response");
            socket.shutdown().await.expect("close media response");
        }
        requests
    }

    /// Serve until `media_responses` is exhausted, answering the token refresh
    /// endpoint from `refresh_response` and 404 to anything else.
    async fn serve_routed(
        listener: TcpListener,
        media_responses: Vec<String>,
        refresh_response: Option<String>,
    ) -> Vec<String> {
        let mut requests = Vec::new();
        let mut media = VecDeque::from(media_responses);
        while !media.is_empty() {
            let (mut socket, _) = listener.accept().await.expect("accept routed request");
            let request = read_request(&mut socket).await;
            let line = request.lines().next().unwrap_or_default().to_owned();
            let reply = if line.starts_with("GET /_matrix/client/versions") {
                // The SDK resolves supported versions before a refresh.
                json_response("200 OK", r#"{"versions":["v1.11"]}"#)
            } else if line.contains("/media/") {
                requests.push(request);
                media.pop_front().expect("media response")
            } else if line.starts_with("POST") && line.contains("/refresh") {
                requests.push(request);
                refresh_response
                    .clone()
                    .unwrap_or_else(|| response("404 Not Found", b""))
            } else {
                response("404 Not Found", b"")
            };
            socket
                .write_all(reply.as_bytes())
                .await
                .expect("write routed response");
            socket.shutdown().await.expect("close routed response");
        }
        requests
    }

    fn json_response(status: &str, body: &str) -> String {
        format!(
            "HTTP/1.1 {status}\r\nContent-Type: application/json\r\nContent-Length: {}\r\nConnection: close\r\n\r\n{body}",
            body.len()
        )
    }

    async fn restored_refreshable_client(listener: &TcpListener) -> Client {
        let client = Client::builder()
            .homeserver_url(format!(
                "http://{}",
                listener.local_addr().expect("loopback address")
            ))
            .build()
            .await
            .expect("build loopback client");
        client
            .matrix_auth()
            .restore_session(
                MatrixSession {
                    meta: SessionMeta {
                        user_id: UserId::parse("@alice:example.org").expect("user id"),
                        device_id: OwnedDeviceId::from("MEDIADEVICE"),
                    },
                    tokens: SessionTokens {
                        access_token: "expired-token".to_owned(),
                        refresh_token: Some("refresh-token".to_owned()),
                    },
                },
                RoomLoadSettings::default(),
            )
            .await
            .expect("restore refreshable session");
        client
    }

    async fn restored_client(listener: &TcpListener) -> Client {
        restored_client_with(listener, matrix_sdk::config::RequestConfig::new()).await
    }

    async fn restored_client_with(
        listener: &TcpListener,
        request_config: matrix_sdk::config::RequestConfig,
    ) -> Client {
        let client = Client::builder()
            .homeserver_url(format!(
                "http://{}",
                listener.local_addr().expect("loopback address")
            ))
            .request_config(request_config)
            .build()
            .await
            .expect("build loopback client");
        client
            .matrix_auth()
            .restore_session(
                MatrixSession {
                    meta: SessionMeta {
                        user_id: UserId::parse("@alice:example.org").expect("user id"),
                        device_id: OwnedDeviceId::from("MEDIADEVICE"),
                    },
                    tokens: SessionTokens {
                        access_token: "media-proof-token".to_owned(),
                        refresh_token: None,
                    },
                },
                RoomLoadSettings::default(),
            )
            .await
            .expect("restore loopback media session");
        client
    }

    fn media_request() -> MediaRequestParameters {
        MediaRequestParameters {
            source: MediaSource::Plain(OwnedMxcUri::from("mxc://example.org/proof-media")),
            format: MediaFormat::File,
        }
    }

    fn raw_response(status: &str, body: &[u8]) -> Vec<u8> {
        let mut response = format!(
            "HTTP/1.1 {status}\r\nContent-Length: {}\r\nConnection: close\r\n\r\n",
            body.len()
        )
        .into_bytes();
        response.extend_from_slice(body);
        response
    }

    fn response(status: &str, body: &[u8]) -> String {
        format!(
            "HTTP/1.1 {status}\r\nContent-Length: {}\r\nConnection: close\r\n\r\n{}",
            body.len(),
            String::from_utf8_lossy(body)
        )
    }

    fn encrypted_attachment(plaintext: &[u8]) -> (Vec<u8>, EncryptedFile) {
        let mut cursor = Cursor::new(plaintext);
        let mut encryptor = AttachmentEncryptor::new(&mut cursor);
        let mut ciphertext = Vec::new();
        encryptor
            .read_to_end(&mut ciphertext)
            .expect("encrypt attachment fixture");
        let info = encryptor.finish();
        let file = EncryptedFile::new(
            OwnedMxcUri::from("mxc://example.org/encrypted-proof-media"),
            info.encryption_info,
            info.hashes,
        );
        (ciphertext, file)
    }

    #[test]
    fn bounded_accumulator_rejects_the_chunk_that_crosses_the_cap() {
        let mut bytes = vec![1, 2];
        assert_eq!(extend_bounded(&mut bytes, &[3, 4], 4), Ok(()));
        assert_eq!(
            extend_bounded(&mut bytes, &[5], 4),
            Err(BoundedMediaError::TooLarge)
        );
        assert_eq!(bytes, vec![1, 2, 3, 4]);
    }

    #[test]
    fn encrypted_attachment_decrypts_in_cap_and_rejects_plaintext_overflow() {
        let expected = b"encrypted-media";
        let (ciphertext, file) = encrypted_attachment(expected);
        assert_eq!(
            decrypt_attachment_bounded(ciphertext, &file, expected.len()),
            Ok(expected.to_vec())
        );

        let oversized = vec![0x5a; 65];
        let (ciphertext, file) = encrypted_attachment(&oversized);
        assert_eq!(
            decrypt_attachment_bounded(ciphertext, &file, 64),
            Err(BoundedMediaError::TooLarge)
        );
    }

    #[tokio::test]
    async fn loopback_fetch_measures_real_sdk_boundary_and_authenticated_route() {
        tokio::time::timeout(LOOPBACK_TEST_TIMEOUT, async {
            let listener = TcpListener::bind("127.0.0.1:0")
                .await
                .expect("bind loopback media server");
            let client = restored_client(&listener).await;
            let server = tokio::spawn(serve_responses(
                listener,
                vec![response("200 OK", b"measured-media")],
            ));

            let started = Instant::now();
            let bytes = download_media_bounded(&client, &media_request(), 64)
                .await
                .expect("bounded media fetch");
            let elapsed = started.elapsed();
            let requests = server.await.expect("media server");

            assert_eq!(bytes, b"measured-media");
            assert!(elapsed < Duration::from_secs(5));
            assert_eq!(requests.len(), 1);
            assert!(requests[0].starts_with(
                "GET /_matrix/client/v1/media/download/example.org/proof-media HTTP/1.1"
            ));
            assert!(requests[0].contains("authorization: Bearer media-proof-token"));
        })
        .await
        .expect("authenticated loopback proof timed out");
    }

    /// Downloads `request` and returns the bytes with every progress event.
    async fn download_recording_progress(
        client: &Client,
        request: &MediaRequestParameters,
        max_bytes: usize,
    ) -> (
        Result<Vec<u8>, BoundedMediaError>,
        Vec<MediaDownloadProgress>,
    ) {
        let mut events = Vec::new();
        let mut record = |event| events.push(event);
        let result =
            download_media_bounded_with_progress(client, request, max_bytes, &mut record).await;
        (result, events)
    }

    #[tokio::test]
    async fn progress_reports_the_content_length_each_chunk_and_the_end_of_the_network_part() {
        tokio::time::timeout(LOOPBACK_TEST_TIMEOUT, async {
            let listener = TcpListener::bind("127.0.0.1:0")
                .await
                .expect("bind progress server");
            let client = restored_client(&listener).await;
            let server = tokio::spawn(serve_responses(
                listener,
                vec![response("200 OK", b"measured-media")],
            ));
            let (result, events) = download_recording_progress(&client, &media_request(), 64).await;
            server.await.expect("progress server");

            assert_eq!(result.expect("download"), b"measured-media");
            assert_eq!(
                events.first(),
                Some(&MediaDownloadProgress::Started { total: Some(14) })
            );
            assert_eq!(events.last(), Some(&MediaDownloadProgress::Downloaded));
            let received = events
                .iter()
                .filter_map(|event| match event {
                    MediaDownloadProgress::Received { received } => Some(*received),
                    _ => None,
                })
                .collect::<Vec<_>>();
            assert!(!received.is_empty());
            assert!(received.windows(2).all(|pair| pair[0] < pair[1]));
            assert_eq!(received.last(), Some(&14));
        })
        .await
        .expect("progress loopback proof timed out");
    }

    #[tokio::test]
    async fn progress_without_content_length_reports_an_unknown_total() {
        tokio::time::timeout(LOOPBACK_TEST_TIMEOUT, async {
            let listener = TcpListener::bind("127.0.0.1:0")
                .await
                .expect("bind chunked progress server");
            let client = restored_client(&listener).await;
            let server = tokio::spawn(serve_paced_chunks(
                listener,
                b"part",
                3,
                Duration::from_millis(20),
                false,
            ));
            let (result, events) = download_recording_progress(&client, &media_request(), 64).await;
            server.await.expect("chunked progress server");

            assert_eq!(result.expect("download"), b"part".repeat(3));
            assert_eq!(
                events.first(),
                Some(&MediaDownloadProgress::Started { total: None })
            );
            assert_eq!(
                events[events.len() - 2..],
                [
                    MediaDownloadProgress::Received { received: 12 },
                    MediaDownloadProgress::Downloaded,
                ]
            );
        })
        .await
        .expect("chunked progress loopback proof timed out");
    }

    #[tokio::test]
    async fn progress_skips_the_refused_attempt_and_stops_at_the_cap() {
        tokio::time::timeout(LOOPBACK_TEST_TIMEOUT, async {
            // The legacy-endpoint fallback starts once, for the response that is read.
            let listener = TcpListener::bind("127.0.0.1:0")
                .await
                .expect("bind fallback progress server");
            let client = restored_client(&listener).await;
            let server = tokio::spawn(serve_responses(
                listener,
                vec![
                    response("404 Not Found", b"missing"),
                    response("200 OK", b"legacy"),
                ],
            ));
            let (result, events) = download_recording_progress(&client, &media_request(), 64).await;
            server.await.expect("fallback progress server");
            assert_eq!(result.expect("download"), b"legacy");
            assert_eq!(
                events
                    .iter()
                    .filter(|event| matches!(event, MediaDownloadProgress::Started { .. }))
                    .count(),
                1
            );
            assert_eq!(
                events.first(),
                Some(&MediaDownloadProgress::Started { total: Some(6) })
            );

            // An oversized body fails without reporting the end of the download.
            let listener = TcpListener::bind("127.0.0.1:0")
                .await
                .expect("bind oversized progress server");
            let client = restored_client(&listener).await;
            let server = tokio::spawn(serve_paced_chunks(
                listener,
                b"1234",
                2,
                Duration::ZERO,
                false,
            ));
            let (result, events) = download_recording_progress(&client, &media_request(), 6).await;
            server.await.expect("oversized progress server");
            assert_eq!(result, Err(BoundedMediaError::TooLarge));
            assert!(!events.contains(&MediaDownloadProgress::Downloaded));
        })
        .await
        .expect("fallback progress loopback proof timed out");
    }

    #[tokio::test]
    async fn content_length_and_chunked_responses_fail_closed_at_the_exact_cap() {
        tokio::time::timeout(LOOPBACK_TEST_TIMEOUT, async {
        let content_length_listener = TcpListener::bind("127.0.0.1:0")
            .await
            .expect("bind content-length server");
        let content_length_client = restored_client(&content_length_listener).await;
        let content_length_server = tokio::spawn(serve_responses(
            content_length_listener,
            vec!["HTTP/1.1 200 OK\r\nContent-Length: 65\r\nConnection: close\r\n\r\n".to_owned()],
        ));
        assert_eq!(
            download_media_bounded(&content_length_client, &media_request(), 64).await,
            Err(BoundedMediaError::TooLarge)
        );
        content_length_server.await.expect("content-length server");

        let chunked_listener = TcpListener::bind("127.0.0.1:0")
            .await
            .expect("bind chunked server");
        let chunked_client = restored_client(&chunked_listener).await;
        let chunked_server = tokio::spawn(serve_responses(
            chunked_listener,
            vec![
                "HTTP/1.1 200 OK\r\nTransfer-Encoding: chunked\r\nConnection: close\r\n\r\n4\r\n1234\r\n4\r\n5678\r\n0\r\n\r\n"
                    .to_owned(),
            ],
        ));
        assert_eq!(
            download_media_bounded(&chunked_client, &media_request(), 6).await,
            Err(BoundedMediaError::TooLarge)
        );
        chunked_server.await.expect("chunked server");
        })
        .await
        .expect("bounded-response loopback proof timed out");
    }

    #[tokio::test]
    async fn retry_measurement_is_only_the_documented_legacy_endpoint_fallback() {
        tokio::time::timeout(LOOPBACK_TEST_TIMEOUT, async {
            for fallback_status in ["404 Not Found", "405 Method Not Allowed"] {
                let listener = TcpListener::bind("127.0.0.1:0")
                    .await
                    .expect("bind fallback server");
                let client = restored_client(&listener).await;
                let server = tokio::spawn(serve_responses(
                    listener,
                    vec![
                        response(fallback_status, b""),
                        response("200 OK", b"legacy-media"),
                    ],
                ));

                let bytes = download_media_bounded(&client, &media_request(), 64)
                    .await
                    .expect("legacy fallback fetch");
                let requests = server.await.expect("fallback server");
                assert_eq!(bytes, b"legacy-media");
                assert_eq!(requests.len(), 2);
                assert!(requests[0].contains("/_matrix/client/v1/media/download/"));
                assert!(requests[1].contains("/_matrix/media/v3/download/"));
            }

            let failure_listener = TcpListener::bind("127.0.0.1:0")
                .await
                .expect("bind failure server");
            let failure_client = restored_client(&failure_listener).await;
            let failure_server = tokio::spawn(serve_responses(
                failure_listener,
                vec![response("500 Internal Server Error", b"")],
            ));
            assert_eq!(
                download_media_bounded(&failure_client, &media_request(), 64).await,
                Err(BoundedMediaError::RequestFailed)
            );
            assert_eq!(failure_server.await.expect("failure server").len(), 1);

            let oversized_error_listener = TcpListener::bind("127.0.0.1:0")
                .await
                .expect("bind oversized-error server");
            let oversized_error_client = restored_client(&oversized_error_listener).await;
            let oversized_error_server = tokio::spawn(serve_responses(
                oversized_error_listener,
                vec![
                    "HTTP/1.1 500 Internal Server Error\r\nContent-Length: 999999\r\nConnection: close\r\n\r\n"
                        .to_owned(),
                ],
            ));
            assert_eq!(
                download_media_bounded(&oversized_error_client, &media_request(), 64).await,
                Err(BoundedMediaError::RequestFailed)
            );
            assert_eq!(
                oversized_error_server
                    .await
                    .expect("oversized-error server")
                    .len(),
                1
            );
        })
        .await
        .expect("fallback loopback proof timed out");
    }

    #[tokio::test]
    async fn expired_access_token_is_refreshed_once_and_the_media_request_retried() {
        tokio::time::timeout(LOOPBACK_TEST_TIMEOUT, async {
            let listener = TcpListener::bind("127.0.0.1:0")
                .await
                .expect("bind refresh server");
            let client = restored_refreshable_client(&listener).await;
            let server = tokio::spawn(serve_routed(
                listener,
                vec![
                    json_response(
                        "401 Unauthorized",
                        r#"{"errcode":"M_UNKNOWN_TOKEN","error":"expired","soft_logout":true}"#,
                    ),
                    response("200 OK", b"fresh-media"),
                ],
                Some(json_response(
                    "200 OK",
                    r#"{"access_token":"fresh-token","refresh_token":"next-refresh","expires_in_ms":300000}"#,
                )),
            ));

            let bytes = download_media_bounded(&client, &media_request(), 64)
                .await
                .expect("media after refresh");
            let requests = server.await.expect("refresh server");
            assert_eq!(bytes, b"fresh-media");
            assert_eq!(requests.len(), 3, "media, refresh, retried media");
            assert!(requests[0].contains("authorization: Bearer expired-token"));
            assert!(requests[1].starts_with("POST /_matrix/client/v3/refresh"));
            assert!(requests[2].contains("authorization: Bearer fresh-token"));
            assert_eq!(client.access_token().as_deref(), Some("fresh-token"));
        })
        .await
        .expect("refresh loopback proof timed out");
    }

    #[tokio::test]
    async fn other_401s_and_sessions_without_refresh_tokens_fail_without_refreshing() {
        tokio::time::timeout(LOOPBACK_TEST_TIMEOUT, async {
            let listener = TcpListener::bind("127.0.0.1:0")
                .await
                .expect("bind forbidden server");
            let client = restored_refreshable_client(&listener).await;
            let server = tokio::spawn(serve_routed(
                listener,
                vec![json_response(
                    "401 Unauthorized",
                    r#"{"errcode":"M_MISSING_TOKEN","error":"missing"}"#,
                )],
                None,
            ));
            assert_eq!(
                download_media_bounded(&client, &media_request(), 64).await,
                Err(BoundedMediaError::RequestFailed)
            );
            let requests = server.await.expect("forbidden server");
            assert_eq!(requests.len(), 1, "no refresh for a non-token 401");

            let listener = TcpListener::bind("127.0.0.1:0")
                .await
                .expect("bind no-refresh server");
            let client = restored_client(&listener).await;
            let server = tokio::spawn(serve_routed(
                listener,
                vec![json_response(
                    "401 Unauthorized",
                    r#"{"errcode":"M_UNKNOWN_TOKEN","error":"expired"}"#,
                )],
                None,
            ));
            assert_eq!(
                download_media_bounded(&client, &media_request(), 64).await,
                Err(BoundedMediaError::RequestFailed)
            );
            assert_eq!(server.await.expect("no-refresh server").len(), 1);
        })
        .await
        .expect("no-refresh loopback proof timed out");
    }

    #[tokio::test]
    async fn cached_reads_hit_the_network_once_and_decrypt_with_the_event_key() {
        tokio::time::timeout(LOOPBACK_TEST_TIMEOUT, async {
            let listener = TcpListener::bind("127.0.0.1:0")
                .await
                .expect("bind cache server");
            let client = restored_client(&listener).await;
            let (ciphertext, file) = encrypted_attachment(b"secret-photo");
            // One plain response, then the ciphertext for the spoofed event's
            // refetch. Any other network read would hang.
            let server = tokio::spawn(serve_raw_responses(
                listener,
                vec![
                    raw_response("200 OK", b"cached-media"),
                    raw_response("200 OK", &ciphertext),
                ],
            ));
            for _ in 0..3 {
                assert_eq!(
                    crate::app::media::fetch_media_cached(&client, &media_request(), 64)
                        .await
                        .expect("cached plain read"),
                    b"cached-media"
                );
            }

            // The store holds what the server served for the URL.
            let stored = client
                .media_store()
                .lock()
                .await
                .expect("media store")
                .get_media_content(&media_request())
                .await
                .expect("store read");
            assert_eq!(stored.as_deref(), Some(&b"cached-media"[..]));

            // An encrypted source whose ciphertext is already stored decrypts
            // with this event's key; a second event that reuses the URL with
            // another key cannot read it, even after refetching.
            let encrypted = MediaRequestParameters {
                source: MediaSource::Encrypted(Box::new(file.clone())),
                format: MediaFormat::File,
            };
            client
                .media_store()
                .lock()
                .await
                .expect("media store")
                .add_media_content(
                    &super::super::cache::store_request(&encrypted),
                    ciphertext,
                    matrix_sdk::media::store::IgnoreMediaRetentionPolicy::Yes,
                )
                .await
                .expect("store ciphertext");
            assert_eq!(
                crate::app::media::fetch_media_cached(&client, &encrypted, 64)
                    .await
                    .expect("decrypt stored ciphertext"),
                b"secret-photo"
            );
            let (_, other_key) = encrypted_attachment(b"another-photo");
            let mut spoofed = other_key;
            spoofed.url = file.url.clone();
            assert_eq!(
                crate::app::media::fetch_media_cached(
                    &client,
                    &MediaRequestParameters {
                        source: MediaSource::Encrypted(Box::new(spoofed)),
                        format: MediaFormat::File,
                    },
                    64,
                )
                .await,
                Err(BoundedMediaError::DecryptionFailed)
            );
            let requests = server.await.expect("cache server");
            assert_eq!(requests.len(), 2, "plain read, spoofed-key refetch");
            assert!(requests[1].contains("/media/download/example.org/encrypted-proof-media"));
        })
        .await
        .expect("cache loopback proof timed out");
    }

    #[tokio::test]
    async fn stored_entry_that_does_not_decrypt_is_refetched_and_replaced() {
        tokio::time::timeout(LOOPBACK_TEST_TIMEOUT, async {
            let listener = TcpListener::bind("127.0.0.1:0")
                .await
                .expect("bind stale-entry server");
            let client = restored_client(&listener).await;
            let (ciphertext, file) = encrypted_attachment(b"sent-photo");
            let encrypted = MediaRequestParameters {
                source: MediaSource::Encrypted(Box::new(file.clone())),
                format: MediaFormat::File,
            };
            let ciphertext_key = super::super::cache::store_request(&encrypted);
            let url_key = MediaRequestParameters {
                source: MediaSource::Plain(file.url.clone()),
                format: MediaFormat::File,
            };
            {
                let store = client.media_store().lock().await.expect("media store");
                // A bad entry under Synara's key (here: plaintext), and the SDK
                // send queue's plaintext under the URL key.
                for key in [&ciphertext_key, &url_key] {
                    store
                        .add_media_content(
                            key,
                            b"sent-photo".to_vec(),
                            matrix_sdk::media::store::IgnoreMediaRetentionPolicy::No,
                        )
                        .await
                        .expect("seed stale entry");
                }
            }
            let server = tokio::spawn(serve_raw_responses(
                listener,
                vec![raw_response("200 OK", &ciphertext)],
            ));

            assert_eq!(
                crate::app::media::fetch_media_cached(&client, &encrypted, 64)
                    .await
                    .expect("refetch after a stored entry fails to decrypt"),
                b"sent-photo"
            );
            let requests = server.await.expect("stale-entry server");
            assert_eq!(requests.len(), 1);
            assert!(requests[0].starts_with(
                "GET /_matrix/client/v1/media/download/example.org/encrypted-proof-media HTTP/1.1"
            ));

            let store = client.media_store().lock().await.expect("media store");
            assert_eq!(
                store
                    .get_media_content(&ciphertext_key)
                    .await
                    .expect("store read")
                    .as_deref(),
                Some(ciphertext.as_slice()),
                "the stale entry is replaced by the served ciphertext"
            );
            assert_eq!(
                store
                    .get_media_content(&url_key)
                    .await
                    .expect("store read")
                    .as_deref(),
                Some(&b"sent-photo"[..]),
                "the SDK's own entry is left alone"
            );
        })
        .await
        .expect("stale-entry loopback proof timed out");
    }

    /// Accept one media request and answer with `chunks` chunked-encoding
    /// chunks sent `gap` apart, then either finish or stop sending.
    async fn serve_paced_chunks(
        listener: TcpListener,
        chunk: &'static [u8],
        chunks: usize,
        gap: Duration,
        stall: bool,
    ) {
        let (mut socket, _) = listener.accept().await.expect("accept paced request");
        let _ = read_request(&mut socket).await;
        socket
            .write_all(
                b"HTTP/1.1 200 OK\r\nTransfer-Encoding: chunked\r\nConnection: close\r\n\r\n",
            )
            .await
            .expect("write paced headers");
        for _ in 0..chunks {
            let mut framed = format!("{:x}\r\n", chunk.len()).into_bytes();
            framed.extend_from_slice(chunk);
            framed.extend_from_slice(b"\r\n");
            socket.write_all(&framed).await.expect("write paced chunk");
            socket.flush().await.expect("flush paced chunk");
            tokio::time::sleep(gap).await;
        }
        if stall {
            std::future::pending::<()>().await;
        }
        socket
            .write_all(b"0\r\n\r\n")
            .await
            .expect("write last chunk");
        socket.shutdown().await.expect("close paced response");
    }

    #[tokio::test]
    async fn slow_but_progressing_download_outlives_the_client_request_timeout() {
        tokio::time::timeout(LOOPBACK_TEST_TIMEOUT, async {
            let listener = TcpListener::bind("127.0.0.1:0")
                .await
                .expect("bind slow server");
            // The client-wide request timeout used to cover the whole body.
            let client = restored_client_with(
                &listener,
                matrix_sdk::config::RequestConfig::new().timeout(Duration::from_millis(300)),
            )
            .await;
            let server = tokio::spawn(serve_paced_chunks(
                listener,
                b"slow",
                8,
                Duration::from_millis(100),
                false,
            ));

            let started = Instant::now();
            let bytes = download_network_bytes_within(
                &client,
                &media_request(),
                64,
                Duration::from_millis(600),
                &mut no_progress,
            )
            .await
            .expect("slow download that keeps progressing");
            assert_eq!(bytes, b"slow".repeat(8));
            assert!(started.elapsed() > Duration::from_millis(600));
            server.await.expect("slow server");
        })
        .await
        .expect("slow download proof timed out");
    }

    #[tokio::test]
    async fn stalled_download_fails_at_the_stall_timeout() {
        tokio::time::timeout(LOOPBACK_TEST_TIMEOUT, async {
            // The body stops after one chunk.
            let listener = TcpListener::bind("127.0.0.1:0")
                .await
                .expect("bind stalled-body server");
            let client = restored_client(&listener).await;
            let server = tokio::spawn(serve_paced_chunks(
                listener,
                b"wait",
                1,
                Duration::ZERO,
                true,
            ));
            let started = Instant::now();
            assert_eq!(
                download_network_bytes_within(
                    &client,
                    &media_request(),
                    64,
                    Duration::from_millis(300),
                    &mut no_progress,
                )
                .await,
                Err(BoundedMediaError::RequestFailed)
            );
            assert!(started.elapsed() < Duration::from_secs(3));
            server.abort();
            let _ = server.await;

            // The response headers never arrive.
            let listener = TcpListener::bind("127.0.0.1:0")
                .await
                .expect("bind silent server");
            let client = restored_client(&listener).await;
            let server = tokio::spawn(async move {
                let (mut socket, _) = listener.accept().await.expect("accept silent request");
                let _ = read_request(&mut socket).await;
                std::future::pending::<()>().await;
            });
            let started = Instant::now();
            assert_eq!(
                download_network_bytes_within(
                    &client,
                    &media_request(),
                    64,
                    Duration::from_millis(300),
                    &mut no_progress,
                )
                .await,
                Err(BoundedMediaError::RequestFailed)
            );
            assert!(started.elapsed() < Duration::from_secs(3));
            server.abort();
            let _ = server.await;
        })
        .await
        .expect("stalled download proof timed out");
    }

    #[tokio::test]
    async fn bounded_transport_refetches_and_calling_task_can_be_cancelled() {
        tokio::time::timeout(LOOPBACK_TEST_TIMEOUT, async {
            let listener = TcpListener::bind("127.0.0.1:0")
                .await
                .expect("bind repetition server");
            let client = restored_client(&listener).await;
            let server = tokio::spawn(serve_responses(
                listener,
                vec![response("200 OK", b"same"), response("200 OK", b"same")],
            ));
            for _ in 0..2 {
                assert_eq!(
                    download_media_bounded(&client, &media_request(), 64)
                        .await
                        .expect("repeated fetch"),
                    b"same"
                );
            }
            assert_eq!(server.await.expect("repetition server").len(), 2);

            let cancellation_listener = TcpListener::bind("127.0.0.1:0")
                .await
                .expect("bind cancellation server");
            let cancellation_client = restored_client(&cancellation_listener).await;
            let (first_chunk_sent, first_chunk_received) = oneshot::channel();
            let cancellation_server = tokio::spawn(async move {
                let (mut socket, _) = cancellation_listener
                    .accept()
                    .await
                    .expect("accept cancellation request");
                let _ = read_request(&mut socket).await;
                socket
                    .write_all(
                        b"HTTP/1.1 200 OK\r\nTransfer-Encoding: chunked\r\nConnection: close\r\n\r\n4\r\nwait\r\n",
                    )
                    .await
                    .expect("write first chunk");
                let _ = first_chunk_sent.send(());
                std::future::pending::<()>().await;
            });
            let fetch = tokio::spawn(async move {
                download_media_bounded(&cancellation_client, &media_request(), 64).await
            });
            first_chunk_received.await.expect("first media chunk");
            fetch.abort();
            assert!(fetch
                .await
                .expect_err("fetch must be cancelled")
                .is_cancelled());
            cancellation_server.abort();
            assert!(cancellation_server
                .await
                .expect_err("fixture server must be cancelled")
                .is_cancelled());
        })
        .await
        .expect("refetch and caller-cancellation loopback proof timed out");
    }
}
