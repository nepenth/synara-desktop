//! Desktop bridges for image-pack reads and writes through typed `Core` methods.

use synara_core::app::account_data::{
    NativeGlobalImagePacksSnapshot, NativeRoomImagePacksSnapshot, NativeUserImagePackSnapshot,
};
use synara_core::transport::{MatrixIpcError, MatrixIpcErrorCategory};
use synara_core::Core;

use super::error::{invalid_request, no_session, unknown};
use crate::matrix::auth::product::{MatrixAuthCommandError, MatrixProfileWriteResult};

pub(crate) async fn user_image_pack(
    core: &Core,
) -> Result<NativeUserImagePackSnapshot, MatrixAuthCommandError> {
    core.get_user_image_pack()
        .await
        .map_err(|error| map_image_pack_read_core_error(error, true))
}

pub(crate) async fn room_image_packs(
    core: &Core,
    room_id: String,
) -> Result<NativeRoomImagePacksSnapshot, MatrixAuthCommandError> {
    core.get_room_image_packs(synara_core::core_api::MatrixGetRoomImagePacksRequest { room_id })
        .await
        .map_err(|error| map_image_pack_read_core_error(error, true))
}

pub(crate) async fn global_image_packs(
    core: &Core,
) -> Result<NativeGlobalImagePacksSnapshot, MatrixAuthCommandError> {
    core.get_global_image_packs()
        .await
        .map_err(|error| map_image_pack_read_core_error(error, false))
}

pub(crate) async fn set_user_image_pack(
    core: &Core,
    content: serde_json::Value,
) -> Result<MatrixProfileWriteResult, MatrixAuthCommandError> {
    core.set_user_image_pack(synara_core::core_api::MatrixSetImagePackContentRequest { content })
        .await
        .map(|_| MatrixProfileWriteResult {
            status: synara_core::dto::WriteAck::Ok,
        })
        .map_err(map_image_pack_write_core_error)
}

pub(crate) async fn set_global_image_packs(
    core: &Core,
    content: serde_json::Value,
) -> Result<MatrixProfileWriteResult, MatrixAuthCommandError> {
    core.set_global_image_packs(synara_core::core_api::MatrixSetImagePackContentRequest { content })
        .await
        .map(|_| MatrixProfileWriteResult {
            status: synara_core::dto::WriteAck::Ok,
        })
        .map_err(map_image_pack_write_core_error)
}

pub(crate) async fn set_room_image_pack(
    core: &Core,
    room_id: String,
    state_key: String,
    content: serde_json::Value,
) -> Result<MatrixProfileWriteResult, MatrixAuthCommandError> {
    core.set_room_image_pack(synara_core::core_api::MatrixSetRoomImagePackRequest {
        room_id,
        state_key,
        content,
    })
    .await
    .map(|_| MatrixProfileWriteResult {
        status: synara_core::dto::WriteAck::Ok,
    })
    .map_err(map_image_pack_write_core_error)
}

fn map_image_pack_read_core_error(
    error: MatrixIpcError,
    allow_room_missing: bool,
) -> MatrixAuthCommandError {
    match error.category {
        MatrixIpcErrorCategory::Forbidden => no_session("v-send.r-pack-read-no-user"),
        MatrixIpcErrorCategory::SdkInvariant => invalid_request(
            "The native Matrix image-pack request is invalid.",
            "v-send.r-pack-read-invalid-room",
        ),
        _ if allow_room_missing
            && error.diagnostic_id.as_deref() == Some("v-send.r-pack-read-room-missing") =>
        {
            MatrixAuthCommandError::new(
                "NotFound",
                "The native Matrix image-pack room was not found.",
                "v-send.r-pack-read-room-missing",
            )
        }
        _ => unknown(
            "The native Matrix image-pack projection is unavailable.",
            "v-send.r-pack-read-fetch-failed",
        ),
    }
}

fn map_image_pack_write_core_error(error: MatrixIpcError) -> MatrixAuthCommandError {
    match error.category {
        MatrixIpcErrorCategory::Forbidden => no_session("v-send.r-pack-read-no-user"),
        MatrixIpcErrorCategory::SdkInvariant => invalid_request(
            "The native Matrix image-pack write is invalid.",
            "v-send.r-pack-write-invalid-content",
        ),
        _ => unknown(
            "The native Matrix image-pack write is unavailable.",
            "v-send.r-pack-write-set-failed",
        ),
    }
}
