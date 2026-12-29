//! Pure-Rust lossless container remuxing between Ogg/Opus (RFC 7845, standard
//! Matrix MSC3245 voice message container), Apple Core Audio Format CAF/Opus
//! (`kAudioFormatOpus`, natively played and recorded by AVFoundation on iOS
//! without re-encoding), and WebM/Opus (recorded by WKWebView / Chromium
//! `MediaRecorder` on desktop).

const MAX_REMUX_BYTES: usize = 32 * 1024 * 1024;
const MAX_REMUX_PACKETS: usize = 500_000;
const OPUS_SAMPLE_RATE: u32 = 48_000;
const OPUS_DEFAULT_PRE_SKIP: u16 = 312;
const OGG_MAX_PACKETS_PER_PAGE: usize = 10;

/// Canonical MSC1767 outbound voice-message waveform bar count.
pub const VOICE_OUTBOUND_WAVEFORM_BARS: usize = 64;
/// Minimum accepted voice-message duration (milliseconds).
pub const VOICE_MIN_DURATION_MS: u64 = 250;
/// Maximum accepted voice-message duration (milliseconds).
pub const VOICE_MAX_DURATION_MS: u64 = 600_000;

/// Downsample recorded amplitude samples into `bars` normalized MSC1767 peaks
/// in `0.0..=1.0`, ignoring non-finite values. Returns empty when `samples`
/// is empty.
pub fn extract_waveform_peaks(samples: &[f32], bars: usize) -> Vec<f32> {
    let count = bars.clamp(1, 256);
    if samples.is_empty() {
        return Vec::new();
    }
    let mut raw_peaks = vec![0.0f32; count];
    let block_size = samples.len() as f64 / count as f64;
    let mut max_peak = 0.0f32;

    for (i, slot) in raw_peaks.iter_mut().enumerate() {
        let start = (i as f64 * block_size).floor() as usize;
        let end = (((i + 1) as f64 * block_size).floor() as usize)
            .max(start + 1)
            .min(samples.len());
        let mut peak = 0.0f32;
        for &value in &samples[start..end] {
            if value.is_finite() {
                peak = peak.max(value.abs());
            }
        }
        *slot = peak;
        max_peak = max_peak.max(peak);
    }

    if max_peak <= 0.0 {
        return raw_peaks;
    }
    let scale = if max_peak < 0.85 {
        0.85 / max_peak
    } else {
        1.0 / max_peak
    };
    raw_peaks
        .into_iter()
        .map(|peak| ((peak * scale).clamp(0.0, 1.0) * 1000.0).round() / 1000.0)
        .collect()
}

/// Resample MSC1767 integer waveform samples (`0..=1024`) into `target_bars`
/// normalized `0.0..=1.0` display bars.
pub fn normalize_waveform_for_display(waveform: &[u16], target_bars: usize) -> Vec<f32> {
    if waveform.is_empty() {
        return Vec::new();
    }
    let bars = target_bars.clamp(1, 128);
    let mut result = vec![0.0f32; bars];
    let step = waveform.len() as f64 / bars as f64;

    for (i, slot) in result.iter_mut().enumerate() {
        let start = (i as f64 * step).floor() as usize;
        let end = (((i + 1) as f64 * step).floor() as usize)
            .max(start + 1)
            .min(waveform.len());
        let mut peak: u16 = 0;
        for &value in &waveform[start..end] {
            if value > peak {
                peak = value;
            }
        }
        *slot = (f32::from(peak) / 1024.0).clamp(0.0, 1.0);
    }
    result
}

const EBML_ID_HEADER: u32 = 0x1A45_DFA3;
const EBML_ID_SEGMENT: u32 = 0x1853_8067;
const EBML_ID_SEEK_HEAD: u32 = 0x114D_9B74;
const EBML_ID_INFO: u32 = 0x1549_A966;
const EBML_ID_TRACKS: u32 = 0x1654_AE6B;
const EBML_ID_TRACK_ENTRY: u32 = 0xAE;
const EBML_ID_TRACK_NUMBER: u32 = 0xD7;
const EBML_ID_TRACK_TYPE: u32 = 0x83;
const EBML_ID_CODEC_ID: u32 = 0x86;
const EBML_ID_CODEC_PRIVATE: u32 = 0x63A2;
const EBML_ID_CODEC_DELAY: u32 = 0x56AA;
const EBML_ID_AUDIO: u32 = 0xE1;
const EBML_ID_CHANNELS: u32 = 0x9F;
const EBML_ID_CLUSTER: u32 = 0x1F43_B675;
const EBML_ID_SIMPLE_BLOCK: u32 = 0xA3;
const EBML_ID_BLOCK_GROUP: u32 = 0xA0;
const EBML_ID_BLOCK: u32 = 0xA1;
const EBML_ID_DISCARD_PADDING: u32 = 0x75A2;
const EBML_ID_CUES: u32 = 0x1C53_BB6B;
const EBML_ID_ATTACHMENTS: u32 = 0x1941_A469;
const EBML_ID_CHAPTERS: u32 = 0x1043_A770;
const EBML_ID_TAGS: u32 = 0x1254_C367;

/// Returns `true` when `bytes` begins with an Ogg page capture pattern.
pub fn is_ogg_container(bytes: &[u8]) -> bool {
    bytes.len() >= 4 && &bytes[..4] == b"OggS"
}

/// Returns `true` when `bytes` begins with an Apple Core Audio Format header.
pub fn is_caf_container(bytes: &[u8]) -> bool {
    bytes.len() >= 8 && &bytes[..4] == b"caff"
}

/// Returns `true` when `bytes` begins with an EBML / WebM / Matroska header.
pub fn is_webm_container(bytes: &[u8]) -> bool {
    bytes.len() >= 4 && bytes[..4] == [0x1A, 0x45, 0xDF, 0xA3]
}

/// Return the number of 48 kHz PCM samples encoded by a single raw Opus packet
/// according to RFC 6716 Section 3.1 & 3.2.
pub fn opus_packet_samples_48k(packet: &[u8]) -> Option<u32> {
    let toc = *packet.first()?;
    let config = toc >> 3;
    let code = toc & 0x03;

    let frame_samples: u32 = match config {
        // SILK-only NB / MB / WB (10, 20, 40, 60 ms)
        0..=11 => match config % 4 {
            0 => 480,
            1 => 960,
            2 => 1_920,
            _ => 2_880,
        },
        // Hybrid SWB / FB (10, 20 ms)
        12..=15 => match config % 2 {
            0 => 480,
            _ => 960,
        },
        // CELT-only NB / WB / SWB / FB (2.5, 5, 10, 20 ms)
        16..=31 => match config % 4 {
            0 => 120,
            1 => 240,
            2 => 480,
            _ => 960,
        },
        _ => return None,
    };

    let frame_count: u32 = match code {
        0 => 1,
        1 | 2 => 2,
        3 => {
            let count = u32::from((*packet.get(1)?) & 0x3F);
            if count == 0 || count > 48 {
                return None;
            }
            count
        }
        _ => return None,
    };

    let total = frame_samples.checked_mul(frame_count)?;
    // RFC 6716 limits a single Opus packet to 120 ms (5,760 samples @ 48 kHz).
    if total > 5_760 {
        return None;
    }
    Some(total)
}

/// Losslessly remux an Ogg/Opus stream (`.ogg` / `.opus`) into an Apple CAF
/// container (`kAudioFormatOpus`) with valid `desc`, `pakt`, and `data` chunks
/// ready for `AVAudioPlayer` / `AVAudioFile` on iOS.
pub fn ogg_opus_to_caf(ogg: &[u8]) -> Result<Vec<u8>, &'static str> {
    if ogg.len() < 28 || ogg.len() > MAX_REMUX_BYTES || !is_ogg_container(ogg) {
        return Err("audio-remux-invalid-ogg");
    }

    let mut offset = 0usize;
    let mut packets: Vec<Vec<u8>> = Vec::new();
    let mut current_packet: Vec<u8> = Vec::new();
    let mut stream_serial: Option<u32> = None;
    let mut last_granule: i64 = 0;

    while offset < ogg.len() {
        if ogg.len() - offset < 27 || &ogg[offset..offset + 4] != b"OggS" {
            return Err("audio-remux-invalid-ogg-page");
        }
        if ogg[offset + 4] != 0 {
            return Err("audio-remux-unsupported-ogg-version");
        }
        let header_type = ogg[offset + 5];
        let granule = i64::from_le_bytes(
            ogg[offset + 6..offset + 14]
                .try_into()
                .map_err(|_| "audio-remux-invalid-ogg-page")?,
        );
        let serial = u32::from_le_bytes(
            ogg[offset + 14..offset + 18]
                .try_into()
                .map_err(|_| "audio-remux-invalid-ogg-page")?,
        );
        let segment_count = usize::from(ogg[offset + 26]);
        let table_start = offset + 27;
        let table_end = table_start + segment_count;
        if table_end > ogg.len() {
            return Err("audio-remux-truncated-ogg-page");
        }
        let segment_table = &ogg[table_start..table_end];
        let body_len: usize = segment_table.iter().map(|&len| usize::from(len)).sum();
        let body_start = table_end;
        let body_end = body_start
            .checked_add(body_len)
            .ok_or("audio-remux-truncated-ogg-page")?;
        if body_end > ogg.len() {
            return Err("audio-remux-truncated-ogg-page");
        }

        // Ignore secondary logical bitstreams if a multiplexed Ogg stream appears.
        let active_serial = *stream_serial.get_or_insert(serial);
        if serial == active_serial {
            if granule >= 0 {
                last_granule = granule;
            }
            // If this page does not continue a previous packet, drop any
            // incomplete trailing fragments defensively.
            if (header_type & 0x01) == 0 && !current_packet.is_empty() {
                current_packet.clear();
            }
            let mut seg_cursor = body_start;
            for &seg_len in segment_table {
                let len = usize::from(seg_len);
                current_packet.extend_from_slice(&ogg[seg_cursor..seg_cursor + len]);
                seg_cursor += len;
                if seg_len < 255 {
                    if packets.len() >= MAX_REMUX_PACKETS {
                        return Err("audio-remux-too-many-packets");
                    }
                    packets.push(std::mem::take(&mut current_packet));
                }
            }
        }

        offset = body_end;
    }

    if packets.len() < 3 {
        return Err("audio-remux-missing-opus-packets");
    }

    // Packet 0: OpusHead (RFC 7845 Section 5.1)
    let opus_head = &packets[0];
    if opus_head.len() < 19 || &opus_head[..8] != b"OpusHead" {
        return Err("audio-remux-missing-opus-head");
    }
    if opus_head[8] != 1 {
        return Err("audio-remux-unsupported-opus-version");
    }
    let channels = opus_head[9];
    if channels == 0 || channels > 2 {
        return Err("audio-remux-unsupported-channel-count");
    }
    let pre_skip = u16::from_le_bytes([opus_head[10], opus_head[11]]);

    // Packet 1: OpusTags (RFC 7845 Section 5.2)
    let opus_tags = &packets[1];
    if opus_tags.len() < 8 || &opus_tags[..8] != b"OpusTags" {
        return Err("audio-remux-missing-opus-tags");
    }

    let audio_packets = &packets[2..];
    let mut packet_samples: Vec<u32> = Vec::with_capacity(audio_packets.len());
    let mut total_decoded_samples: u64 = 0;
    let mut total_audio_bytes: usize = 0;
    let mut uniform_frames: Option<u32> = None;
    let mut frames_uniform = true;

    for packet in audio_packets {
        if packet.is_empty() {
            return Err("audio-remux-empty-opus-packet");
        }
        let samples = opus_packet_samples_48k(packet).ok_or("audio-remux-invalid-opus-toc")?;
        match uniform_frames {
            None => uniform_frames = Some(samples),
            Some(first) if first != samples => frames_uniform = false,
            _ => {}
        }
        packet_samples.push(samples);
        total_decoded_samples = total_decoded_samples
            .checked_add(u64::from(samples))
            .ok_or("audio-remux-duration-overflow")?;
        total_audio_bytes = total_audio_bytes
            .checked_add(packet.len())
            .ok_or("audio-remux-size-overflow")?;
    }

    let priming_frames = u32::from(pre_skip);
    let (valid_frames, remainder_frames) = if last_granule > 0 {
        let granule_u64 = last_granule as u64;
        if granule_u64 <= total_decoded_samples && granule_u64 > u64::from(priming_frames) {
            let valid = granule_u64 - u64::from(priming_frames);
            let remainder = u32::try_from(total_decoded_samples - granule_u64).unwrap_or(0);
            (valid, remainder)
        } else {
            (
                total_decoded_samples.saturating_sub(u64::from(priming_frames)),
                0,
            )
        }
    } else {
        (
            total_decoded_samples.saturating_sub(u64::from(priming_frames)),
            0,
        )
    };

    let desc_frames_per_packet: u32 = if frames_uniform {
        uniform_frames.unwrap_or(0)
    } else {
        0
    };

    // Build CAF packet table entries (7-bit big-endian VLQ).
    let mut pakt_entries = Vec::with_capacity(audio_packets.len() * 3);
    for (packet, &samples) in audio_packets.iter().zip(packet_samples.iter()) {
        write_caf_varint(&mut pakt_entries, packet.len() as u64);
        if desc_frames_per_packet == 0 {
            write_caf_varint(&mut pakt_entries, u64::from(samples));
        }
    }

    // Assemble CAF: header (8) + desc (12 + 32) + pakt (12 + 24 + entries) + data (12 + 4 + audio)
    let pakt_chunk_size = 24 + pakt_entries.len();
    let data_chunk_size = 4 + total_audio_bytes;
    let total_caf_size = 8 + 44 + 12 + pakt_chunk_size + 12 + data_chunk_size;
    let mut caf = Vec::with_capacity(total_caf_size);

    // CAF File Header
    caf.extend_from_slice(b"caff");
    caf.extend_from_slice(&1u16.to_be_bytes()); // file version = 1
    caf.extend_from_slice(&0u16.to_be_bytes()); // file flags = 0

    // `desc` Chunk (CAFAudioDescription)
    caf.extend_from_slice(b"desc");
    caf.extend_from_slice(&32i64.to_be_bytes());
    caf.extend_from_slice(&f64::from(OPUS_SAMPLE_RATE).to_be_bytes());
    caf.extend_from_slice(b"opus"); // kAudioFormatOpus
    caf.extend_from_slice(&0u32.to_be_bytes()); // mFormatFlags
    caf.extend_from_slice(&0u32.to_be_bytes()); // mBytesPerPacket (variable)
    caf.extend_from_slice(&desc_frames_per_packet.to_be_bytes());
    caf.extend_from_slice(&u32::from(channels).to_be_bytes()); // mChannelsPerFrame
    caf.extend_from_slice(&0u32.to_be_bytes()); // mBitsPerChannel (compressed)

    // `pakt` Chunk (CAFPacketTableHeader + variable-length entries)
    caf.extend_from_slice(b"pakt");
    caf.extend_from_slice(&(pakt_chunk_size as i64).to_be_bytes());
    caf.extend_from_slice(&(audio_packets.len() as i64).to_be_bytes());
    caf.extend_from_slice(&(valid_frames as i64).to_be_bytes());
    caf.extend_from_slice(&(priming_frames as i32).to_be_bytes());
    caf.extend_from_slice(&(remainder_frames as i32).to_be_bytes());
    caf.extend_from_slice(&pakt_entries);

    // `data` Chunk (mEditCount = 0 + raw Opus packets)
    caf.extend_from_slice(b"data");
    caf.extend_from_slice(&(data_chunk_size as i64).to_be_bytes());
    caf.extend_from_slice(&0u32.to_be_bytes());
    for packet in audio_packets {
        caf.extend_from_slice(packet);
    }

    Ok(caf)
}

/// Losslessly remux an Apple CAF/Opus file (as produced by `AVAudioRecorder`
/// with `kAudioFormatOpus`) into a standard RFC 7845 Ogg/Opus voice message.
pub fn caf_opus_to_ogg(caf: &[u8]) -> Result<Vec<u8>, &'static str> {
    if caf.len() < 52 || caf.len() > MAX_REMUX_BYTES || !is_caf_container(caf) {
        return Err("audio-remux-invalid-caf");
    }
    let version = u16::from_be_bytes([caf[4], caf[5]]);
    if version != 1 {
        return Err("audio-remux-unsupported-caf-version");
    }

    let mut offset = 8usize;
    let mut channels: Option<u8> = None;
    let mut desc_frames_per_packet: Option<u32> = None;
    let mut desc_bytes_per_packet: Option<u32> = None;
    let mut pakt_slice: Option<&[u8]> = None;
    let mut data_slice: Option<&[u8]> = None;

    while offset + 12 <= caf.len() {
        let chunk_type = &caf[offset..offset + 4];
        let chunk_size_raw = i64::from_be_bytes(
            caf[offset + 4..offset + 12]
                .try_into()
                .map_err(|_| "audio-remux-invalid-caf")?,
        );
        let payload_start = offset + 12;
        let payload_end = if chunk_size_raw == -1 && chunk_type == b"data" {
            // CAF allows `data` chunk size == -1 to mean "runs to EOF".
            caf.len()
        } else {
            if chunk_size_raw < 0 {
                return Err("audio-remux-invalid-caf-chunk-size");
            }
            let chunk_size = usize::try_from(chunk_size_raw)
                .map_err(|_| "audio-remux-invalid-caf-chunk-size")?;
            let end = payload_start
                .checked_add(chunk_size)
                .ok_or("audio-remux-truncated-caf")?;
            if end > caf.len() {
                return Err("audio-remux-truncated-caf");
            }
            end
        };

        let payload = &caf[payload_start..payload_end];
        match chunk_type {
            b"desc" => {
                if payload.len() < 32 {
                    return Err("audio-remux-invalid-caf-desc");
                }
                let format_id = &payload[8..12];
                if format_id != b"opus" {
                    return Err("audio-remux-caf-not-opus");
                }
                let bytes_per_packet =
                    u32::from_be_bytes([payload[16], payload[17], payload[18], payload[19]]);
                let frames_per_packet =
                    u32::from_be_bytes([payload[20], payload[21], payload[22], payload[23]]);
                let ch = u32::from_be_bytes([payload[24], payload[25], payload[26], payload[27]]);
                if ch == 0 || ch > 2 {
                    return Err("audio-remux-unsupported-channel-count");
                }
                channels = Some(ch as u8);
                desc_bytes_per_packet = Some(bytes_per_packet);
                desc_frames_per_packet = Some(frames_per_packet);
            }
            b"pakt" => {
                pakt_slice = Some(payload);
            }
            b"data" => {
                if payload.len() < 4 {
                    return Err("audio-remux-invalid-caf-data");
                }
                data_slice = Some(&payload[4..]);
            }
            _ => {}
        }

        offset = payload_end;
    }

    let channels = channels.ok_or("audio-remux-missing-caf-desc")?;
    let frames_per_packet = desc_frames_per_packet.ok_or("audio-remux-missing-caf-desc")?;
    let bytes_per_packet = desc_bytes_per_packet.unwrap_or(0);
    let pakt = pakt_slice.ok_or("audio-remux-missing-caf-pakt")?;
    let audio_data = data_slice.ok_or("audio-remux-missing-caf-data")?;

    if pakt.len() < 24 {
        return Err("audio-remux-invalid-caf-pakt");
    }
    let num_packets_raw = i64::from_be_bytes(pakt[0..8].try_into().unwrap());
    let num_valid_frames_raw = i64::from_be_bytes(pakt[8..16].try_into().unwrap());
    let priming_frames_raw = i32::from_be_bytes(pakt[16..20].try_into().unwrap());
    if num_packets_raw <= 0 || num_packets_raw as usize > MAX_REMUX_PACKETS {
        return Err("audio-remux-invalid-caf-packet-count");
    }
    let num_packets = num_packets_raw as usize;
    let pre_skip: u16 = u16::try_from(priming_frames_raw.max(0)).unwrap_or(312);

    let mut pakt_cursor = 24usize;
    let mut data_cursor = 0usize;
    let mut packets: Vec<(&[u8], u32)> = Vec::with_capacity(num_packets);
    let mut total_decoded_samples: u64 = 0;

    for _ in 0..num_packets {
        let packet_bytes = if bytes_per_packet == 0 {
            usize::try_from(read_caf_varint(pakt, &mut pakt_cursor)?)
                .map_err(|_| "audio-remux-invalid-caf-pakt")?
        } else {
            bytes_per_packet as usize
        };
        let packet_frames_from_pakt = if frames_per_packet == 0 {
            Some(
                u32::try_from(read_caf_varint(pakt, &mut pakt_cursor)?)
                    .map_err(|_| "audio-remux-invalid-caf-pakt")?,
            )
        } else {
            None
        };

        let next_data = data_cursor
            .checked_add(packet_bytes)
            .ok_or("audio-remux-truncated-caf-data")?;
        if next_data > audio_data.len() {
            return Err("audio-remux-truncated-caf-data");
        }
        let packet = &audio_data[data_cursor..next_data];
        data_cursor = next_data;

        let samples = opus_packet_samples_48k(packet)
            .or(packet_frames_from_pakt)
            .unwrap_or(frames_per_packet);
        if samples == 0 {
            return Err("audio-remux-invalid-opus-toc");
        }
        total_decoded_samples = total_decoded_samples
            .checked_add(u64::from(samples))
            .ok_or("audio-remux-duration-overflow")?;
        packets.push((packet, samples));
    }

    let final_granule: u64 = if num_valid_frames_raw > 0 {
        let valid_plus_priming = (num_valid_frames_raw as u64).saturating_add(u64::from(pre_skip));
        if valid_plus_priming <= total_decoded_samples {
            valid_plus_priming
        } else {
            total_decoded_samples
        }
    } else {
        total_decoded_samples
    };

    write_ogg_opus_stream(
        channels,
        pre_skip,
        0,
        &packets,
        final_granule,
        audio_data.len(),
    )
}

/// Losslessly remux a WebM/Matroska container carrying an `A_OPUS` track (as
/// produced by WKWebView / Chromium `MediaRecorder`) into a canonical RFC 7845
/// Ogg/Opus voice message.
pub fn webm_opus_to_ogg(webm: &[u8]) -> Result<Vec<u8>, &'static str> {
    if webm.len() < 16 || webm.len() > MAX_REMUX_BYTES || !is_webm_container(webm) {
        return Err("audio-remux-invalid-webm");
    }

    let mut cursor = 0usize;
    let header_id = read_ebml_id(webm, &mut cursor)?;
    if header_id != EBML_ID_HEADER {
        return Err("audio-remux-invalid-webm");
    }
    let header_size = match read_ebml_size(webm, &mut cursor)? {
        EbmlSize::Known(size) => usize::try_from(size).map_err(|_| "audio-remux-invalid-webm")?,
        EbmlSize::Unknown => return Err("audio-remux-invalid-webm"),
    };
    cursor = cursor
        .checked_add(header_size)
        .filter(|&end| end <= webm.len())
        .ok_or("audio-remux-truncated-webm")?;

    // Locate the first Segment element.
    let mut segment_slice: Option<&[u8]> = None;
    while cursor < webm.len() {
        let id = read_ebml_id(webm, &mut cursor)?;
        let size = read_ebml_size(webm, &mut cursor)?;
        let payload_start = cursor;
        if id == EBML_ID_SEGMENT {
            let payload_end = match size {
                EbmlSize::Known(len) => {
                    let len = usize::try_from(len).map_err(|_| "audio-remux-invalid-webm")?;
                    payload_start
                        .checked_add(len)
                        .filter(|&end| end <= webm.len())
                        .ok_or("audio-remux-truncated-webm")?
                }
                EbmlSize::Unknown => webm.len(),
            };
            segment_slice = Some(&webm[payload_start..payload_end]);
            break;
        }
        match size {
            EbmlSize::Known(len) => {
                let len = usize::try_from(len).map_err(|_| "audio-remux-invalid-webm")?;
                cursor = payload_start
                    .checked_add(len)
                    .filter(|&end| end <= webm.len())
                    .ok_or("audio-remux-truncated-webm")?;
            }
            EbmlSize::Unknown => return Err("audio-remux-invalid-webm"),
        }
    }

    let segment = segment_slice.ok_or("audio-remux-missing-webm-segment")?;

    // Walk top-level children of Segment, collecting the Opus track header and
    // all Cluster payload slices (supporting unknown-size Clusters emitted by
    // streaming MediaRecorder implementations).
    let mut opus_track: Option<WebmOpusTrack> = None;
    let mut clusters: Vec<&[u8]> = Vec::new();
    let mut seg_cursor = 0usize;

    while seg_cursor < segment.len() {
        let elem_start = seg_cursor;
        let id = read_ebml_id(segment, &mut seg_cursor)?;
        if id == EBML_ID_HEADER || id == EBML_ID_SEGMENT {
            // Stop before a second chained EBML/Segment document.
            break;
        }
        let size = read_ebml_size(segment, &mut seg_cursor)?;
        let payload_start = seg_cursor;
        match size {
            EbmlSize::Known(len) => {
                let len = usize::try_from(len).map_err(|_| "audio-remux-invalid-webm")?;
                let payload_end = payload_start
                    .checked_add(len)
                    .filter(|&end| end <= segment.len())
                    .ok_or("audio-remux-truncated-webm")?;
                let payload = &segment[payload_start..payload_end];
                if id == EBML_ID_TRACKS && opus_track.is_none() {
                    opus_track = parse_webm_tracks(payload)?;
                } else if id == EBML_ID_CLUSTER {
                    clusters.push(payload);
                }
                seg_cursor = payload_end;
            }
            EbmlSize::Unknown if id == EBML_ID_CLUSTER => {
                let cluster_end = find_unknown_size_cluster_end(segment, payload_start)?;
                clusters.push(&segment[payload_start..cluster_end]);
                seg_cursor = cluster_end;
            }
            EbmlSize::Unknown => {
                let _ = elem_start;
                return Err("audio-remux-unsupported-webm-unknown-size");
            }
        }
    }

    let track = opus_track.ok_or("audio-remux-webm-not-opus")?;
    let mut packets: Vec<(&[u8], u32)> = Vec::new();
    let mut total_decoded_samples: u64 = 0;
    let mut total_audio_bytes: usize = 0;
    let mut last_discard_padding_ns: i64 = 0;

    for cluster in clusters {
        extract_webm_cluster_packets(
            cluster,
            track.track_number,
            &mut packets,
            &mut total_decoded_samples,
            &mut total_audio_bytes,
            &mut last_discard_padding_ns,
        )?;
    }

    if packets.is_empty() {
        return Err("audio-remux-missing-opus-packets");
    }

    let trim_samples = if last_discard_padding_ns > 0 {
        let trim = (u128::from(last_discard_padding_ns as u64) * u128::from(OPUS_SAMPLE_RATE))
            / 1_000_000_000u128;
        u64::try_from(trim).unwrap_or(0)
    } else {
        0
    };
    let min_granule = u64::from(track.pre_skip).min(total_decoded_samples);
    let final_granule = total_decoded_samples
        .saturating_sub(trim_samples)
        .max(min_granule);

    write_ogg_opus_stream(
        track.channels,
        track.pre_skip,
        track.output_gain,
        &packets,
        final_granule,
        total_audio_bytes,
    )
}

#[derive(Debug, Clone, Copy)]
enum EbmlSize {
    Known(u64),
    Unknown,
}

#[derive(Debug, Clone, Copy)]
struct WebmOpusTrack {
    track_number: u64,
    channels: u8,
    pre_skip: u16,
    output_gain: i16,
}

fn is_segment_level_id(id: u32) -> bool {
    matches!(
        id,
        EBML_ID_HEADER
            | EBML_ID_SEGMENT
            | EBML_ID_SEEK_HEAD
            | EBML_ID_INFO
            | EBML_ID_TRACKS
            | EBML_ID_CLUSTER
            | EBML_ID_CUES
            | EBML_ID_ATTACHMENTS
            | EBML_ID_CHAPTERS
            | EBML_ID_TAGS
    )
}

fn read_ebml_id(bytes: &[u8], cursor: &mut usize) -> Result<u32, &'static str> {
    let first = *bytes.get(*cursor).ok_or("audio-remux-truncated-webm")?;
    if first == 0 {
        return Err("audio-remux-invalid-webm");
    }
    let lz = first.leading_zeros() as usize;
    if lz > 3 {
        return Err("audio-remux-invalid-webm");
    }
    let len = lz + 1;
    let end = cursor
        .checked_add(len)
        .filter(|&end| end <= bytes.len())
        .ok_or("audio-remux-truncated-webm")?;
    let mut id: u32 = 0;
    for &byte in &bytes[*cursor..end] {
        id = (id << 8) | u32::from(byte);
    }
    *cursor = end;
    Ok(id)
}

fn read_ebml_vint_u64(bytes: &[u8], cursor: &mut usize) -> Result<(u64, usize), &'static str> {
    let first = *bytes.get(*cursor).ok_or("audio-remux-truncated-webm")?;
    if first == 0 {
        return Err("audio-remux-invalid-webm");
    }
    let lz = first.leading_zeros() as usize;
    let len = lz + 1;
    let end = cursor
        .checked_add(len)
        .filter(|&end| end <= bytes.len())
        .ok_or("audio-remux-truncated-webm")?;
    let mask = if lz == 7 { 0u8 } else { 0x7Fu8 >> lz };
    let mut value = u64::from(first & mask);
    for &byte in &bytes[*cursor + 1..end] {
        value = (value << 8) | u64::from(byte);
    }
    *cursor = end;
    Ok((value, len))
}

fn read_ebml_size(bytes: &[u8], cursor: &mut usize) -> Result<EbmlSize, &'static str> {
    let (value, len) = read_ebml_vint_u64(bytes, cursor)?;
    let all_ones = (1u64 << (7 * len)) - 1;
    if value == all_ones {
        Ok(EbmlSize::Unknown)
    } else {
        Ok(EbmlSize::Known(value))
    }
}

fn read_ebml_uint(bytes: &[u8]) -> Result<u64, &'static str> {
    if bytes.len() > 8 {
        return Err("audio-remux-invalid-webm");
    }
    let mut value: u64 = 0;
    for &byte in bytes {
        value = (value << 8) | u64::from(byte);
    }
    Ok(value)
}

fn read_ebml_sint(bytes: &[u8]) -> Result<i64, &'static str> {
    if bytes.is_empty() {
        return Ok(0);
    }
    if bytes.len() > 8 {
        return Err("audio-remux-invalid-webm");
    }
    let mut value: i64 = if (bytes[0] & 0x80) != 0 { -1 } else { 0 };
    for &byte in bytes {
        value = (value << 8) | i64::from(byte);
    }
    Ok(value)
}

fn find_unknown_size_cluster_end(segment: &[u8], start: usize) -> Result<usize, &'static str> {
    let mut cursor = start;
    while cursor < segment.len() {
        let elem_start = cursor;
        let id = read_ebml_id(segment, &mut cursor)?;
        if is_segment_level_id(id) {
            return Ok(elem_start);
        }
        let size = match read_ebml_size(segment, &mut cursor)? {
            EbmlSize::Known(len) => usize::try_from(len).map_err(|_| "audio-remux-invalid-webm")?,
            EbmlSize::Unknown => return Err("audio-remux-unsupported-webm-unknown-size"),
        };
        cursor = cursor
            .checked_add(size)
            .filter(|&end| end <= segment.len())
            .ok_or("audio-remux-truncated-webm")?;
    }
    Ok(segment.len())
}

fn parse_webm_tracks(tracks: &[u8]) -> Result<Option<WebmOpusTrack>, &'static str> {
    let mut cursor = 0usize;
    while cursor < tracks.len() {
        let id = read_ebml_id(tracks, &mut cursor)?;
        let size = match read_ebml_size(tracks, &mut cursor)? {
            EbmlSize::Known(len) => usize::try_from(len).map_err(|_| "audio-remux-invalid-webm")?,
            EbmlSize::Unknown => return Err("audio-remux-unsupported-webm-unknown-size"),
        };
        let end = cursor
            .checked_add(size)
            .filter(|&end| end <= tracks.len())
            .ok_or("audio-remux-truncated-webm")?;
        if id == EBML_ID_TRACK_ENTRY {
            if let Some(track) = parse_webm_track_entry(&tracks[cursor..end])? {
                return Ok(Some(track));
            }
        }
        cursor = end;
    }
    Ok(None)
}

fn parse_webm_track_entry(entry: &[u8]) -> Result<Option<WebmOpusTrack>, &'static str> {
    let mut cursor = 0usize;
    let mut track_number: Option<u64> = None;
    let mut track_type: Option<u64> = None;
    let mut is_opus = false;
    let mut codec_private: Option<&[u8]> = None;
    let mut codec_delay_ns: Option<u64> = None;
    let mut audio_channels: Option<u8> = None;

    while cursor < entry.len() {
        let id = read_ebml_id(entry, &mut cursor)?;
        let size = match read_ebml_size(entry, &mut cursor)? {
            EbmlSize::Known(len) => usize::try_from(len).map_err(|_| "audio-remux-invalid-webm")?,
            EbmlSize::Unknown => return Err("audio-remux-unsupported-webm-unknown-size"),
        };
        let end = cursor
            .checked_add(size)
            .filter(|&end| end <= entry.len())
            .ok_or("audio-remux-truncated-webm")?;
        let payload = &entry[cursor..end];
        match id {
            EBML_ID_TRACK_NUMBER => {
                track_number = Some(read_ebml_uint(payload)?);
            }
            EBML_ID_TRACK_TYPE => {
                track_type = Some(read_ebml_uint(payload)?);
            }
            EBML_ID_CODEC_ID => {
                if payload == b"A_OPUS" {
                    is_opus = true;
                }
            }
            EBML_ID_CODEC_PRIVATE => {
                codec_private = Some(payload);
            }
            EBML_ID_CODEC_DELAY => {
                codec_delay_ns = Some(read_ebml_uint(payload)?);
            }
            EBML_ID_AUDIO => {
                audio_channels = parse_webm_audio_channels(payload)?;
            }
            _ => {}
        }
        cursor = end;
    }

    if !is_opus || matches!(track_type, Some(t) if t != 2) {
        return Ok(None);
    }
    let track_number = track_number.ok_or("audio-remux-invalid-webm")?;
    let delay_samples = codec_delay_ns.and_then(|ns| {
        let samples =
            (u128::from(ns) * u128::from(OPUS_SAMPLE_RATE) + 500_000_000u128) / 1_000_000_000u128;
        u16::try_from(samples).ok()
    });

    let (channels, pre_skip, output_gain) = if let Some(cp) = codec_private {
        if cp.len() < 19 || &cp[..8] != b"OpusHead" {
            return Err("audio-remux-missing-opus-head");
        }
        if cp[8] != 1 {
            return Err("audio-remux-unsupported-opus-version");
        }
        let ch = cp[9];
        if ch == 0 || ch > 2 {
            return Err("audio-remux-unsupported-channel-count");
        }
        let head_pre_skip = u16::from_le_bytes([cp[10], cp[11]]);
        let pre_skip = if head_pre_skip > 0 {
            head_pre_skip
        } else {
            delay_samples.unwrap_or(0)
        };
        let gain = i16::from_le_bytes([cp[16], cp[17]]);
        (ch, pre_skip, gain)
    } else {
        let ch = audio_channels.unwrap_or(1);
        if ch == 0 || ch > 2 {
            return Err("audio-remux-unsupported-channel-count");
        }
        (ch, delay_samples.unwrap_or(OPUS_DEFAULT_PRE_SKIP), 0)
    };

    Ok(Some(WebmOpusTrack {
        track_number,
        channels,
        pre_skip,
        output_gain,
    }))
}

fn parse_webm_audio_channels(audio: &[u8]) -> Result<Option<u8>, &'static str> {
    let mut cursor = 0usize;
    let mut channels: Option<u8> = None;
    while cursor < audio.len() {
        let id = read_ebml_id(audio, &mut cursor)?;
        let size = match read_ebml_size(audio, &mut cursor)? {
            EbmlSize::Known(len) => usize::try_from(len).map_err(|_| "audio-remux-invalid-webm")?,
            EbmlSize::Unknown => return Err("audio-remux-unsupported-webm-unknown-size"),
        };
        let end = cursor
            .checked_add(size)
            .filter(|&end| end <= audio.len())
            .ok_or("audio-remux-truncated-webm")?;
        if id == EBML_ID_CHANNELS {
            let value = read_ebml_uint(&audio[cursor..end])?;
            channels =
                Some(u8::try_from(value).map_err(|_| "audio-remux-unsupported-channel-count")?);
        }
        cursor = end;
    }
    Ok(channels)
}

fn extract_webm_cluster_packets<'a>(
    cluster: &'a [u8],
    opus_track_number: u64,
    packets: &mut Vec<(&'a [u8], u32)>,
    total_decoded_samples: &mut u64,
    total_audio_bytes: &mut usize,
    last_discard_padding_ns: &mut i64,
) -> Result<(), &'static str> {
    let mut cursor = 0usize;
    while cursor < cluster.len() {
        let id = read_ebml_id(cluster, &mut cursor)?;
        let size = match read_ebml_size(cluster, &mut cursor)? {
            EbmlSize::Known(len) => usize::try_from(len).map_err(|_| "audio-remux-invalid-webm")?,
            EbmlSize::Unknown => return Err("audio-remux-unsupported-webm-unknown-size"),
        };
        let end = cursor
            .checked_add(size)
            .filter(|&end| end <= cluster.len())
            .ok_or("audio-remux-truncated-webm")?;
        let payload = &cluster[cursor..end];
        match id {
            EBML_ID_SIMPLE_BLOCK => {
                if extract_webm_block_packets(
                    payload,
                    opus_track_number,
                    packets,
                    total_decoded_samples,
                    total_audio_bytes,
                )? {
                    *last_discard_padding_ns = 0;
                }
            }
            EBML_ID_BLOCK_GROUP => {
                let mut bg_cursor = 0usize;
                let mut block_payload: Option<&'a [u8]> = None;
                let mut discard_padding: i64 = 0;
                while bg_cursor < payload.len() {
                    let child_id = read_ebml_id(payload, &mut bg_cursor)?;
                    let child_size = match read_ebml_size(payload, &mut bg_cursor)? {
                        EbmlSize::Known(len) => {
                            usize::try_from(len).map_err(|_| "audio-remux-invalid-webm")?
                        }
                        EbmlSize::Unknown => {
                            return Err("audio-remux-unsupported-webm-unknown-size")
                        }
                    };
                    let child_end = bg_cursor
                        .checked_add(child_size)
                        .filter(|&end| end <= payload.len())
                        .ok_or("audio-remux-truncated-webm")?;
                    match child_id {
                        EBML_ID_BLOCK => block_payload = Some(&payload[bg_cursor..child_end]),
                        EBML_ID_DISCARD_PADDING => {
                            discard_padding = read_ebml_sint(&payload[bg_cursor..child_end])?;
                        }
                        _ => {}
                    }
                    bg_cursor = child_end;
                }
                if let Some(block) = block_payload {
                    if extract_webm_block_packets(
                        block,
                        opus_track_number,
                        packets,
                        total_decoded_samples,
                        total_audio_bytes,
                    )? {
                        *last_discard_padding_ns = discard_padding;
                    }
                }
            }
            _ => {}
        }
        cursor = end;
    }
    Ok(())
}

/// Extract Opus packets from a Matroska `SimpleBlock` or `Block`. Returns
/// `Ok(true)` when the block belongs to `opus_track_number`.
fn extract_webm_block_packets<'a>(
    block: &'a [u8],
    opus_track_number: u64,
    packets: &mut Vec<(&'a [u8], u32)>,
    total_decoded_samples: &mut u64,
    total_audio_bytes: &mut usize,
) -> Result<bool, &'static str> {
    let mut cursor = 0usize;
    let (track_number, _) = read_ebml_vint_u64(block, &mut cursor)?;
    if track_number != opus_track_number {
        return Ok(false);
    }
    // 2 bytes signed relative timecode + 1 byte flags
    if block.len() - cursor < 3 {
        return Err("audio-remux-truncated-webm");
    }
    let flags = block[cursor + 2];
    cursor += 3;
    let lacing = (flags >> 1) & 0x03;

    let mut push_packet = |packet: &'a [u8]| -> Result<(), &'static str> {
        if packet.is_empty() {
            return Err("audio-remux-empty-opus-packet");
        }
        if packets.len() >= MAX_REMUX_PACKETS {
            return Err("audio-remux-too-many-packets");
        }
        let samples = opus_packet_samples_48k(packet).ok_or("audio-remux-invalid-opus-toc")?;
        *total_decoded_samples = total_decoded_samples
            .checked_add(u64::from(samples))
            .ok_or("audio-remux-duration-overflow")?;
        *total_audio_bytes = total_audio_bytes
            .checked_add(packet.len())
            .ok_or("audio-remux-size-overflow")?;
        packets.push((packet, samples));
        Ok(())
    };

    match lacing {
        0 => {
            push_packet(&block[cursor..])?;
        }
        1 => {
            // Xiph lacing
            let frame_count =
                usize::from(*block.get(cursor).ok_or("audio-remux-truncated-webm")?) + 1;
            cursor += 1;
            let mut sizes = Vec::with_capacity(frame_count - 1);
            for _ in 0..frame_count - 1 {
                let mut frame_size = 0usize;
                loop {
                    let byte = *block.get(cursor).ok_or("audio-remux-truncated-webm")?;
                    cursor += 1;
                    frame_size = frame_size
                        .checked_add(usize::from(byte))
                        .ok_or("audio-remux-size-overflow")?;
                    if byte < 255 {
                        break;
                    }
                }
                sizes.push(frame_size);
            }
            for frame_size in sizes {
                let next = cursor
                    .checked_add(frame_size)
                    .filter(|&end| end <= block.len())
                    .ok_or("audio-remux-truncated-webm")?;
                push_packet(&block[cursor..next])?;
                cursor = next;
            }
            push_packet(&block[cursor..])?;
        }
        2 => {
            // Fixed-size lacing
            let frame_count =
                usize::from(*block.get(cursor).ok_or("audio-remux-truncated-webm")?) + 1;
            cursor += 1;
            let remaining = block.len() - cursor;
            if remaining == 0 || !remaining.is_multiple_of(frame_count) {
                return Err("audio-remux-invalid-webm");
            }
            let frame_size = remaining / frame_count;
            for _ in 0..frame_count {
                push_packet(&block[cursor..cursor + frame_size])?;
                cursor += frame_size;
            }
        }
        3 => {
            // EBML lacing
            let frame_count =
                usize::from(*block.get(cursor).ok_or("audio-remux-truncated-webm")?) + 1;
            cursor += 1;
            let mut sizes = Vec::with_capacity(frame_count - 1);
            if frame_count > 1 {
                let (first_size_u64, _) = read_ebml_vint_u64(block, &mut cursor)?;
                let mut prev_size =
                    i64::try_from(first_size_u64).map_err(|_| "audio-remux-invalid-webm")?;
                sizes.push(usize::try_from(prev_size).map_err(|_| "audio-remux-invalid-webm")?);
                for _ in 1..frame_count - 1 {
                    let (raw, len) = read_ebml_vint_u64(block, &mut cursor)?;
                    let bias = (1i64 << (7 * len - 1)) - 1;
                    let delta = i64::try_from(raw)
                        .map_err(|_| "audio-remux-invalid-webm")?
                        .checked_sub(bias)
                        .ok_or("audio-remux-invalid-webm")?;
                    prev_size = prev_size
                        .checked_add(delta)
                        .ok_or("audio-remux-invalid-webm")?;
                    let frame_size =
                        usize::try_from(prev_size).map_err(|_| "audio-remux-invalid-webm")?;
                    sizes.push(frame_size);
                }
            }
            for frame_size in sizes {
                let next = cursor
                    .checked_add(frame_size)
                    .filter(|&end| end <= block.len())
                    .ok_or("audio-remux-truncated-webm")?;
                push_packet(&block[cursor..next])?;
                cursor = next;
            }
            push_packet(&block[cursor..])?;
        }
        _ => return Err("audio-remux-invalid-webm"),
    }

    Ok(true)
}

/// Losslessly remux a WebM/Opus container into an Apple CAF/Opus container
/// (`kAudioFormatOpus`) ready for `AVAudioPlayer` on iOS/macOS.
pub fn webm_opus_to_caf(webm: &[u8]) -> Result<Vec<u8>, &'static str> {
    let ogg = webm_opus_to_ogg(webm)?;
    ogg_opus_to_caf(&ogg)
}

/// Package already-encoded raw Opus packets (e.g. from native desktop
/// microphone capture) into a canonical RFC 7845 Ogg/Opus container.
pub fn encode_opus_packets_to_ogg(
    channels: u8,
    pre_skip: u16,
    packets: &[(&[u8], u32)],
    final_granule: Option<u64>,
) -> Result<Vec<u8>, &'static str> {
    if channels == 0 || channels > 2 {
        return Err("audio-remux-unsupported-channel-count");
    }
    if packets.is_empty() {
        return Err("audio-remux-missing-opus-packets");
    }
    if packets.len() > MAX_REMUX_PACKETS {
        return Err("audio-remux-too-many-packets");
    }

    let mut total_decoded_samples: u64 = 0;
    let mut total_audio_bytes: usize = 0;
    for &(packet, samples) in packets {
        if packet.is_empty() {
            return Err("audio-remux-empty-opus-packet");
        }
        if samples == 0 || opus_packet_samples_48k(packet).is_none() {
            return Err("audio-remux-invalid-opus-toc");
        }
        total_decoded_samples = total_decoded_samples
            .checked_add(u64::from(samples))
            .ok_or("audio-remux-duration-overflow")?;
        total_audio_bytes = total_audio_bytes
            .checked_add(packet.len())
            .ok_or("audio-remux-size-overflow")?;
        if total_audio_bytes > MAX_REMUX_BYTES {
            return Err("audio-remux-size-overflow");
        }
    }

    let min_granule = u64::from(pre_skip).min(total_decoded_samples);
    let granule = final_granule
        .unwrap_or(total_decoded_samples)
        .min(total_decoded_samples)
        .max(min_granule);
    write_ogg_opus_stream(channels, pre_skip, 0, packets, granule, total_audio_bytes)
}

fn write_ogg_opus_stream(
    channels: u8,
    pre_skip: u16,
    output_gain: i16,
    packets: &[(&[u8], u32)],
    final_granule: u64,
    estimated_audio_bytes: usize,
) -> Result<Vec<u8>, &'static str> {
    // Build Ogg/Opus pages (serial = fixed deterministic non-zero stream ID).
    let serial: u32 = 0x5359_4E41; // "SYNA"
    let mut ogg = Vec::with_capacity(estimated_audio_bytes + packets.len() * 2 + 256);
    let mut seq: u32 = 0;

    // Page 0: OpusHead (BOS)
    let mut opus_head = Vec::with_capacity(19);
    opus_head.extend_from_slice(b"OpusHead");
    opus_head.push(1); // version
    opus_head.push(channels);
    opus_head.extend_from_slice(&pre_skip.to_le_bytes());
    opus_head.extend_from_slice(&OPUS_SAMPLE_RATE.to_le_bytes());
    opus_head.extend_from_slice(&output_gain.to_le_bytes());
    opus_head.push(0); // mapping family 0
    write_ogg_page(&mut ogg, 0x02, 0, serial, seq, &[opus_head.as_slice()])?;
    seq += 1;

    // Page 1: OpusTags
    let vendor = b"Synara";
    let mut opus_tags = Vec::with_capacity(16 + vendor.len());
    opus_tags.extend_from_slice(b"OpusTags");
    opus_tags.extend_from_slice(&(vendor.len() as u32).to_le_bytes());
    opus_tags.extend_from_slice(vendor);
    opus_tags.extend_from_slice(&0u32.to_le_bytes()); // user comment list length = 0
    write_ogg_page(&mut ogg, 0x00, 0, serial, seq, &[opus_tags.as_slice()])?;
    seq += 1;

    // Audio pages (batched up to OGG_MAX_PACKETS_PER_PAGE while respecting 255-segment limit)
    let mut running_granule: u64 = 0;
    let mut batch: Vec<&[u8]> = Vec::with_capacity(OGG_MAX_PACKETS_PER_PAGE);
    let mut batch_segments = 0usize;

    for (index, &(packet, samples)) in packets.iter().enumerate() {
        let needed_segments = packet.len() / 255 + 1;
        let is_last = index + 1 == packets.len();
        if !batch.is_empty()
            && (batch.len() >= OGG_MAX_PACKETS_PER_PAGE || batch_segments + needed_segments > 255)
        {
            write_ogg_page(&mut ogg, 0x00, running_granule, serial, seq, &batch)?;
            seq += 1;
            batch.clear();
            batch_segments = 0;
        }
        batch.push(packet);
        batch_segments += needed_segments;
        running_granule = running_granule.saturating_add(u64::from(samples));
        if is_last {
            write_ogg_page(&mut ogg, 0x04, final_granule, serial, seq, &batch)?;
            seq += 1;
            batch.clear();
        }
    }

    Ok(ogg)
}

fn write_caf_varint(out: &mut Vec<u8>, mut value: u64) {
    let mut buf = [0u8; 10];
    let mut len = 0usize;
    buf[0] = (value & 0x7F) as u8;
    value >>= 7;
    len += 1;
    while value > 0 {
        buf[len] = ((value & 0x7F) as u8) | 0x80;
        value >>= 7;
        len += 1;
    }
    for i in (0..len).rev() {
        out.push(buf[i]);
    }
}

fn read_caf_varint(bytes: &[u8], cursor: &mut usize) -> Result<u64, &'static str> {
    let mut value: u64 = 0;
    for _ in 0..9 {
        let byte = *bytes.get(*cursor).ok_or("audio-remux-truncated-varint")?;
        *cursor += 1;
        value = (value << 7) | u64::from(byte & 0x7F);
        if (byte & 0x80) == 0 {
            return Ok(value);
        }
    }
    Err("audio-remux-varint-overflow")
}

fn write_ogg_page(
    out: &mut Vec<u8>,
    header_type: u8,
    granule_position: u64,
    serial: u32,
    sequence: u32,
    packets: &[&[u8]],
) -> Result<(), &'static str> {
    let mut segment_table = Vec::new();
    let mut body_len = 0usize;
    for packet in packets {
        let mut remaining = packet.len();
        while remaining >= 255 {
            segment_table.push(255u8);
            remaining -= 255;
        }
        segment_table.push(remaining as u8);
        body_len += packet.len();
    }
    if segment_table.len() > 255 {
        return Err("audio-remux-ogg-page-overflow");
    }

    let page_start = out.len();
    out.reserve(27 + segment_table.len() + body_len);
    out.extend_from_slice(b"OggS");
    out.push(0); // stream_structure_version
    out.push(header_type);
    out.extend_from_slice(&granule_position.to_le_bytes());
    out.extend_from_slice(&serial.to_le_bytes());
    out.extend_from_slice(&sequence.to_le_bytes());
    let checksum_offset = out.len();
    out.extend_from_slice(&0u32.to_le_bytes()); // CRC placeholder
    out.push(segment_table.len() as u8);
    out.extend_from_slice(&segment_table);
    for packet in packets {
        out.extend_from_slice(packet);
    }

    let crc = ogg_crc32(&out[page_start..]);
    out[checksum_offset..checksum_offset + 4].copy_from_slice(&crc.to_le_bytes());
    Ok(())
}

/// Standard Ogg CRC-32 (polynomial `0x04C11DB7`, MSB-first, init `0`, no final XOR).
fn ogg_crc32(data: &[u8]) -> u32 {
    let mut crc: u32 = 0;
    for &byte in data {
        crc ^= u32::from(byte) << 24;
        for _ in 0..8 {
            if (crc & 0x8000_0000) != 0 {
                crc = (crc << 1) ^ 0x04C1_1DB7;
            } else {
                crc <<= 1;
            }
        }
    }
    crc
}

#[cfg(test)]
mod tests {
    use super::{
        caf_opus_to_ogg, encode_opus_packets_to_ogg, extract_waveform_peaks, is_caf_container,
        is_ogg_container, is_webm_container, normalize_waveform_for_display, ogg_opus_to_caf,
        opus_packet_samples_48k, webm_opus_to_caf, webm_opus_to_ogg,
    };

    fn ebml_vint_size(value: usize) -> Vec<u8> {
        if value < 0x7F {
            vec![(value as u8) | 0x80]
        } else if value < 0x3FFF {
            let v = (value as u16) | 0x4000;
            v.to_be_bytes().to_vec()
        } else {
            let v = (value as u32) | 0x2000_0000;
            v.to_be_bytes().to_vec()
        }
    }

    fn ebml_elem(id: &[u8], payload: &[u8]) -> Vec<u8> {
        let mut out = Vec::with_capacity(id.len() + 4 + payload.len());
        out.extend_from_slice(id);
        out.extend_from_slice(&ebml_vint_size(payload.len()));
        out.extend_from_slice(payload);
        out
    }

    fn ebml_unknown_elem(id: &[u8], payload: &[u8]) -> Vec<u8> {
        let mut out = Vec::with_capacity(id.len() + 8 + payload.len());
        out.extend_from_slice(id);
        out.extend_from_slice(&[0x01, 0xFF, 0xFF, 0xFF, 0xFF, 0xFF, 0xFF, 0xFF]);
        out.extend_from_slice(payload);
        out
    }

    fn opus_head_bytes(channels: u8, pre_skip: u16, gain: i16) -> Vec<u8> {
        let mut head = Vec::with_capacity(19);
        head.extend_from_slice(b"OpusHead");
        head.push(1);
        head.push(channels);
        head.extend_from_slice(&pre_skip.to_le_bytes());
        head.extend_from_slice(&48_000u32.to_le_bytes());
        head.extend_from_slice(&gain.to_le_bytes());
        head.push(0);
        head
    }

    fn simple_block(track_num: u8, flags: u8, body: &[u8]) -> Vec<u8> {
        let mut block = Vec::with_capacity(4 + body.len());
        block.push(0x80 | track_num);
        block.extend_from_slice(&0i16.to_be_bytes());
        block.push(flags);
        block.extend_from_slice(body);
        ebml_elem(&[0xA3], &block)
    }

    fn sample_webm_opus(
        packets: &[&[u8]],
        channels: u8,
        pre_skip: u16,
        unknown_sizes: bool,
        include_codec_private: bool,
    ) -> Vec<u8> {
        let ebml_header = ebml_elem(
            &[0x1A, 0x45, 0xDF, 0xA3],
            &ebml_elem(&[0x42, 0x82], b"webm"),
        );
        let mut track_entry_body = Vec::new();
        track_entry_body.extend_from_slice(&ebml_elem(&[0xD7], &[1])); // TrackNumber = 1
        track_entry_body.extend_from_slice(&ebml_elem(&[0x83], &[2])); // TrackType = audio
        track_entry_body.extend_from_slice(&ebml_elem(&[0x86], b"A_OPUS"));
        if include_codec_private {
            track_entry_body.extend_from_slice(&ebml_elem(
                &[0x63, 0xA2],
                &opus_head_bytes(channels, pre_skip, 0),
            ));
        } else {
            let delay_ns = (u64::from(pre_skip) * 1_000_000_000) / 48_000;
            track_entry_body.extend_from_slice(&ebml_elem(&[0x56, 0xAA], &delay_ns.to_be_bytes()));
            let audio = ebml_elem(&[0x9F], &[channels]);
            track_entry_body.extend_from_slice(&ebml_elem(&[0xE1], &audio));
        }
        let tracks = ebml_elem(
            &[0x16, 0x54, 0xAE, 0x6B],
            &ebml_elem(&[0xAE], &track_entry_body),
        );

        let mut segment_body = Vec::new();
        segment_body.extend_from_slice(&tracks);
        for pkt in packets {
            let mut cluster_body = Vec::new();
            cluster_body.extend_from_slice(&ebml_elem(&[0xE7], &[0])); // Timecode = 0
            cluster_body.extend_from_slice(&simple_block(1, 0x80, pkt));
            let cluster = if unknown_sizes {
                ebml_unknown_elem(&[0x1F, 0x43, 0xB6, 0x75], &cluster_body)
            } else {
                ebml_elem(&[0x1F, 0x43, 0xB6, 0x75], &cluster_body)
            };
            segment_body.extend_from_slice(&cluster);
        }

        let segment = if unknown_sizes {
            ebml_unknown_elem(&[0x18, 0x53, 0x80, 0x67], &segment_body)
        } else {
            ebml_elem(&[0x18, 0x53, 0x80, 0x67], &segment_body)
        };

        let mut webm = Vec::new();
        webm.extend_from_slice(&ebml_header);
        webm.extend_from_slice(&segment);
        webm
    }

    fn sample_caf_opus(packets: &[&[u8]], priming: i32, valid_frames: i64) -> Vec<u8> {
        let mut pakt_entries = Vec::new();
        for p in packets {
            super::write_caf_varint(&mut pakt_entries, p.len() as u64);
        }
        let pakt_size = 24 + pakt_entries.len();
        let data_size: usize = 4 + packets.iter().map(|p| p.len()).sum::<usize>();
        let mut caf = Vec::new();
        caf.extend_from_slice(b"caff");
        caf.extend_from_slice(&1u16.to_be_bytes());
        caf.extend_from_slice(&0u16.to_be_bytes());
        // desc
        caf.extend_from_slice(b"desc");
        caf.extend_from_slice(&32i64.to_be_bytes());
        caf.extend_from_slice(&48_000.0f64.to_be_bytes());
        caf.extend_from_slice(b"opus");
        caf.extend_from_slice(&0u32.to_be_bytes());
        caf.extend_from_slice(&0u32.to_be_bytes());
        caf.extend_from_slice(&960u32.to_be_bytes());
        caf.extend_from_slice(&1u32.to_be_bytes());
        caf.extend_from_slice(&0u32.to_be_bytes());
        // pakt
        caf.extend_from_slice(b"pakt");
        caf.extend_from_slice(&(pakt_size as i64).to_be_bytes());
        caf.extend_from_slice(&(packets.len() as i64).to_be_bytes());
        caf.extend_from_slice(&valid_frames.to_be_bytes());
        caf.extend_from_slice(&priming.to_be_bytes());
        caf.extend_from_slice(&0i32.to_be_bytes());
        caf.extend_from_slice(&pakt_entries);
        // data
        caf.extend_from_slice(b"data");
        caf.extend_from_slice(&(data_size as i64).to_be_bytes());
        caf.extend_from_slice(&0u32.to_be_bytes());
        for p in packets {
            caf.extend_from_slice(p);
        }
        caf
    }

    #[test]
    fn opus_packet_samples_decodes_rfc6716_toc_variants() {
        // Config 1 (SILK 20ms), code 0 (1 frame) => 960 samples
        assert_eq!(opus_packet_samples_48k(&[0x08, 0xAA]), Some(960));
        // Config 12 (Hybrid 10ms), code 1 (2 frames) => 960 samples
        assert_eq!(opus_packet_samples_48k(&[(12 << 3) | 1, 0x01]), Some(960));
        // Config 19 (CELT 20ms), code 3 (3 frames) => 2880 samples
        assert_eq!(
            opus_packet_samples_48k(&[(19 << 3) | 3, 3, 0x00]),
            Some(2_880)
        );
        // Empty packet rejected
        assert_eq!(opus_packet_samples_48k(&[]), None);
    }

    #[test]
    fn caf_to_ogg_and_ogg_to_caf_round_trip_preserves_packets_and_timing() {
        // Synthetic 20 ms Opus packets (config 19 CELT 20ms, code 0 -> 960 samples each)
        let pkt1: &[u8] = &[0x98, 0x01, 0x02, 0x03, 0x04];
        let pkt2: &[u8] = &[0x98, 0x05, 0x06, 0x07, 0x08, 0x09];
        let pkt3: &[u8] = &[0x98, 0x0A, 0x0B];
        let caf = sample_caf_opus(&[pkt1, pkt2, pkt3], 312, 3 * 960 - 312);
        assert!(is_caf_container(&caf));

        let ogg = caf_opus_to_ogg(&caf).expect("caf -> ogg");
        assert!(is_ogg_container(&ogg));
        assert!(ogg.windows(8).any(|w| w == b"OpusHead"));
        assert!(ogg.windows(8).any(|w| w == b"OpusTags"));

        let round_tripped_caf = ogg_opus_to_caf(&ogg).expect("ogg -> caf");
        assert!(is_caf_container(&round_tripped_caf));
        // Re-converting back to Ogg should produce byte-identical Ogg output.
        let ogg_again = caf_opus_to_ogg(&round_tripped_caf).expect("caf2 -> ogg2");
        assert_eq!(ogg, ogg_again);
    }

    #[test]
    fn rejects_non_opus_or_truncated_containers() {
        assert!(ogg_opus_to_caf(b"not-ogg").is_err());
        assert!(caf_opus_to_ogg(b"not-caf").is_err());
        assert!(webm_opus_to_ogg(b"not-webm").is_err());
        assert!(ogg_opus_to_caf(b"OggS\x00\x02truncated").is_err());
        assert!(webm_opus_to_ogg(&[0x1A, 0x45, 0xDF, 0xA3, 0x84, 0x01, 0x02]).is_err());
    }

    #[test]
    fn webm_to_ogg_matches_caf_to_ogg_and_handles_unknown_sizes() {
        let pkt1: &[u8] = &[0x98, 0x01, 0x02, 0x03, 0x04];
        let pkt2: &[u8] = &[0x98, 0x05, 0x06, 0x07, 0x08, 0x09];
        let pkt3: &[u8] = &[0x98, 0x0A, 0x0B];
        let expected_ogg =
            caf_opus_to_ogg(&sample_caf_opus(&[pkt1, pkt2, pkt3], 312, 3 * 960 - 312))
                .expect("caf -> ogg");

        let known_webm = sample_webm_opus(&[pkt1, pkt2, pkt3], 1, 312, false, true);
        assert!(is_webm_container(&known_webm));
        let ogg_from_known = webm_opus_to_ogg(&known_webm).expect("known webm -> ogg");
        assert_eq!(ogg_from_known, expected_ogg);

        // Live MediaRecorder streams emit unknown-size Segment and Cluster elements
        // and may omit CodecPrivate in favor of CodecDelay + Audio.Channels.
        let streaming_webm = sample_webm_opus(&[pkt1, pkt2, pkt3], 1, 312, true, false);
        let ogg_from_streaming = webm_opus_to_ogg(&streaming_webm).expect("streaming webm -> ogg");
        assert_eq!(ogg_from_streaming, expected_ogg);
    }

    #[test]
    fn webm_to_ogg_handles_lacing_block_group_discard_padding_and_non_opus_tracks() {
        let pkt1: &[u8] = &[0x98, 0x11, 0x22, 0x33]; // 4 bytes
        let pkt2: &[u8] = &[0x98, 0x44, 0x55, 0x66, 0x77, 0x88]; // 6 bytes
        let pkt3: &[u8] = &[0x98, 0x99, 0xAA]; // 3 bytes
        let pkt4: &[u8] = &[0x98, 0xBB, 0xCC, 0xDD]; // 4 bytes
        let pkt5: &[u8] = &[0x98, 0xEE, 0xFF, 0x10]; // 4 bytes

        let ebml_header = ebml_elem(
            &[0x1A, 0x45, 0xDF, 0xA3],
            &ebml_elem(&[0x42, 0x82], b"webm"),
        );

        // Track 1: VP8 video (ignored), Track 2: Opus audio
        let mut video_track = Vec::new();
        video_track.extend_from_slice(&ebml_elem(&[0xD7], &[1]));
        video_track.extend_from_slice(&ebml_elem(&[0x83], &[1]));
        video_track.extend_from_slice(&ebml_elem(&[0x86], b"V_VP8"));

        let mut opus_track = Vec::new();
        opus_track.extend_from_slice(&ebml_elem(&[0xD7], &[2]));
        opus_track.extend_from_slice(&ebml_elem(&[0x83], &[2]));
        opus_track.extend_from_slice(&ebml_elem(&[0x86], b"A_OPUS"));
        opus_track.extend_from_slice(&ebml_elem(&[0x63, 0xA2], &opus_head_bytes(2, 312, 0)));

        let mut tracks_body = Vec::new();
        tracks_body.extend_from_slice(&ebml_elem(&[0xAE], &video_track));
        tracks_body.extend_from_slice(&ebml_elem(&[0xAE], &opus_track));
        let tracks = ebml_elem(&[0x16, 0x54, 0xAE, 0x6B], &tracks_body);

        // Build cluster with:
        // 1. Ignored video SimpleBlock (track 1)
        // 2. Xiph-laced SimpleBlock (pkt1, pkt2)
        // 3. EBML-laced SimpleBlock (pkt2, pkt3, pkt1) with negative delta (-3)
        // 4. Fixed-size laced BlockGroup (pkt4, pkt5) with 10ms DiscardPadding (480 samples)
        let mut cluster_body = Vec::new();
        cluster_body.extend_from_slice(&simple_block(1, 0x80, &[0xDE, 0xAD, 0xBE, 0xEF]));

        let mut xiph_body = vec![1u8, pkt1.len() as u8]; // 2 frames
        xiph_body.extend_from_slice(pkt1);
        xiph_body.extend_from_slice(pkt2);
        cluster_body.extend_from_slice(&simple_block(2, 0x02, &xiph_body)); // lacing=1 (Xiph)

        // EBML lacing: 3 frames -> sizes 6, 3 (delta -3 => -3 + 63 = 60 = 0xBC), remainder 4
        let mut ebml_lace_body = vec![2u8, 0x80 | 6, 0x80 | 60];
        ebml_lace_body.extend_from_slice(pkt2);
        ebml_lace_body.extend_from_slice(pkt3);
        ebml_lace_body.extend_from_slice(pkt1);
        cluster_body.extend_from_slice(&simple_block(2, 0x06, &ebml_lace_body)); // lacing=3 (EBML)

        // Fixed-size laced Block inside BlockGroup with DiscardPadding = 10_000_000 ns (480 samples)
        let mut fixed_block = vec![0x82, 0x00, 0x00, 0x04, 1u8]; // track 2, lacing=2 (fixed), 2 frames
        fixed_block.extend_from_slice(pkt4);
        fixed_block.extend_from_slice(pkt5);
        let mut block_group_body = Vec::new();
        block_group_body.extend_from_slice(&ebml_elem(&[0xA1], &fixed_block));
        block_group_body.extend_from_slice(&ebml_elem(&[0x75, 0xA2], &10_000_000i64.to_be_bytes()));
        cluster_body.extend_from_slice(&ebml_elem(&[0xA0], &block_group_body));

        let mut seg_body = Vec::new();
        seg_body.extend_from_slice(&tracks);
        seg_body.extend_from_slice(&ebml_elem(&[0x1F, 0x43, 0xB6, 0x75], &cluster_body));
        let mut webm = Vec::new();
        webm.extend_from_slice(&ebml_header);
        webm.extend_from_slice(&ebml_elem(&[0x18, 0x53, 0x80, 0x67], &seg_body));

        let ogg = webm_opus_to_ogg(&webm).expect("laced webm -> ogg");
        let caf = ogg_opus_to_caf(&ogg).expect("ogg -> caf");
        // Verify all 7 audio packets survived and final granule was trimmed by 480 samples:
        // total_decoded = 7 * 960 = 6720, trimmed = 6240, valid = 6240 - 312 = 5928.
        let pakt_pos = caf
            .windows(4)
            .position(|w| w == b"pakt")
            .expect("pakt chunk");
        let num_packets = i64::from_be_bytes(caf[pakt_pos + 12..pakt_pos + 20].try_into().unwrap());
        let valid_frames =
            i64::from_be_bytes(caf[pakt_pos + 20..pakt_pos + 28].try_into().unwrap());
        let remainder_frames =
            i32::from_be_bytes(caf[pakt_pos + 32..pakt_pos + 36].try_into().unwrap());
        assert_eq!(num_packets, 7);
        assert_eq!(valid_frames, 7 * 960 - 480 - 312);
        assert_eq!(remainder_frames, 480);
    }

    #[test]
    fn webm_to_ogg_rejects_non_opus_codec() {
        let ebml_header = ebml_elem(
            &[0x1A, 0x45, 0xDF, 0xA3],
            &ebml_elem(&[0x42, 0x82], b"webm"),
        );
        let mut track = Vec::new();
        track.extend_from_slice(&ebml_elem(&[0xD7], &[1]));
        track.extend_from_slice(&ebml_elem(&[0x83], &[2]));
        track.extend_from_slice(&ebml_elem(&[0x86], b"A_VORBIS"));
        let tracks = ebml_elem(&[0x16, 0x54, 0xAE, 0x6B], &ebml_elem(&[0xAE], &track));
        let mut webm = Vec::new();
        webm.extend_from_slice(&ebml_header);
        webm.extend_from_slice(&ebml_elem(&[0x18, 0x53, 0x80, 0x67], &tracks));
        assert_eq!(webm_opus_to_ogg(&webm), Err("audio-remux-webm-not-opus"));
    }

    #[test]
    fn encode_opus_packets_to_ogg_and_webm_opus_to_caf_round_trip() {
        let pkt1: &[u8] = &[0x98, 0x01, 0x02, 0x03, 0x04];
        let pkt2: &[u8] = &[0x98, 0x05, 0x06, 0x07, 0x08, 0x09];
        let ogg = encode_opus_packets_to_ogg(1, 312, &[(pkt1, 960), (pkt2, 960)], None)
            .expect("encode packets -> ogg");
        assert!(is_ogg_container(&ogg));
        let caf_from_ogg = ogg_opus_to_caf(&ogg).expect("ogg -> caf");
        assert!(is_caf_container(&caf_from_ogg));

        let webm = sample_webm_opus(&[pkt1, pkt2], 1, 312, true, true);
        let caf_from_webm = webm_opus_to_caf(&webm).expect("webm -> caf");
        assert_eq!(caf_from_webm, caf_from_ogg);
    }

    #[test]
    fn extract_waveform_peaks_normalizes_and_skips_non_finite() {
        assert_eq!(extract_waveform_peaks(&[], 64), Vec::<f32>::new());
        assert_eq!(
            extract_waveform_peaks(&[0.0, 0.0, 0.0, 0.0], 4),
            vec![0.0, 0.0, 0.0, 0.0]
        );
        let quiet = extract_waveform_peaks(&[0.0, 0.2, 0.4, f32::NAN], 4);
        assert_eq!(quiet.len(), 4);
        assert!((quiet[2] - 0.85).abs() < 1e-3);

        let loud = extract_waveform_peaks(&[0.1, -0.5, f32::NAN, 0.25, -1.0, 0.0], 3);
        assert_eq!(loud.len(), 3);
        assert!(loud.iter().all(|&v| (0.0..=1.0).contains(&v)));
        assert_eq!(loud[2], 1.0);
    }

    #[test]
    fn normalize_waveform_for_display_scales_msc1767() {
        assert_eq!(normalize_waveform_for_display(&[], 8), Vec::<f32>::new());
        let bars = normalize_waveform_for_display(&[0, 512, 1024, 256], 4);
        assert_eq!(bars, vec![0.0, 0.5, 1.0, 0.25]);
    }
}
