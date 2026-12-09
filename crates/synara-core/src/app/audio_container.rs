//! Pure-Rust lossless container remuxing between Ogg/Opus (RFC 7845, standard
//! Matrix MSC3245 voice message container) and Apple Core Audio Format
//! CAF/Opus (`kAudioFormatOpus`, natively played and recorded by AVFoundation
//! on iOS without re-encoding).

const MAX_REMUX_BYTES: usize = 32 * 1024 * 1024;
const MAX_REMUX_PACKETS: usize = 500_000;
const OPUS_SAMPLE_RATE: u32 = 48_000;
const OGG_MAX_PACKETS_PER_PAGE: usize = 10;

/// Returns `true` when `bytes` begins with an Ogg page capture pattern.
pub fn is_ogg_container(bytes: &[u8]) -> bool {
    bytes.len() >= 4 && &bytes[..4] == b"OggS"
}

/// Returns `true` when `bytes` begins with an Apple Core Audio Format header.
pub fn is_caf_container(bytes: &[u8]) -> bool {
    bytes.len() >= 8 && &bytes[..4] == b"caff"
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

    // Build Ogg/Opus pages (serial = fixed deterministic non-zero stream ID).
    let serial: u32 = 0x5359_4E41; // "SYNA"
    let mut ogg = Vec::with_capacity(audio_data.len() + packets.len() * 2 + 256);
    let mut seq: u32 = 0;

    // Page 0: OpusHead (BOS)
    let mut opus_head = Vec::with_capacity(19);
    opus_head.extend_from_slice(b"OpusHead");
    opus_head.push(1); // version
    opus_head.push(channels);
    opus_head.extend_from_slice(&pre_skip.to_le_bytes());
    opus_head.extend_from_slice(&OPUS_SAMPLE_RATE.to_le_bytes());
    opus_head.extend_from_slice(&0i16.to_le_bytes()); // output gain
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
        caf_opus_to_ogg, is_caf_container, is_ogg_container, ogg_opus_to_caf,
        opus_packet_samples_48k,
    };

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
        assert!(ogg_opus_to_caf(b"OggS\x00\x02truncated").is_err());
    }
}
