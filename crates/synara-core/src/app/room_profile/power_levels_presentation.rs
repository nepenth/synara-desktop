//! Lenient room power-level presentation parsing shared across platforms.
//!
//! Raw levels are for display only. Authoritative permission booleans remain
//! exclusively driven by Core's `RoomPermissionCapabilitiesDto`.

use serde_json::Value as JsonValue;

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
#[cfg_attr(feature = "full-uniffi", derive(uniffi::Record))]
pub struct ParsedRoomPowerLevelsDto {
    pub users_default: i64,
    pub events_default: i64,
    pub state_default: i64,
    pub invite: i64,
    pub kick: i64,
    pub ban: i64,
    pub redact: i64,
    pub room_name: i64,
    pub room_topic: i64,
    pub room_avatar: i64,
    pub own_user_level: i64,
}

fn json_i64(value: Option<&JsonValue>) -> Option<i64> {
    value.and_then(JsonValue::as_i64)
}

pub fn parse_room_power_levels_presentation_inner(
    power_levels_json: Option<&str>,
    own_user_id: Option<&str>,
    own_member_power_level: Option<i64>,
) -> Option<ParsedRoomPowerLevelsDto> {
    let raw = power_levels_json.filter(|s| !s.is_empty())?;
    let parsed: JsonValue = serde_json::from_str(raw).ok()?;
    let object = parsed.as_object()?;

    let users_default = json_i64(object.get("users_default")).unwrap_or(0);
    let events_default = json_i64(object.get("events_default")).unwrap_or(0);
    let state_default = json_i64(object.get("state_default")).unwrap_or(50);
    let invite = json_i64(object.get("invite")).unwrap_or(0);
    let kick = json_i64(object.get("kick")).unwrap_or(50);
    let ban = json_i64(object.get("ban")).unwrap_or(50);
    let redact = json_i64(object.get("redact")).unwrap_or(50);

    let events = object.get("events").and_then(JsonValue::as_object);
    let event_level = |event_type: &str| {
        events
            .and_then(|map| json_i64(map.get(event_type)))
            .unwrap_or(state_default)
    };

    let own_user_level = own_member_power_level
        .or_else(|| {
            let id = own_user_id?;
            object
                .get("users")
                .and_then(JsonValue::as_object)
                .and_then(|users| json_i64(users.get(id)))
        })
        .unwrap_or(users_default);

    Some(ParsedRoomPowerLevelsDto {
        users_default,
        events_default,
        state_default,
        invite,
        kick,
        ban,
        redact,
        room_name: event_level("m.room.name"),
        room_topic: event_level("m.room.topic"),
        room_avatar: event_level("m.room.avatar"),
        own_user_level,
    })
}

#[cfg(feature = "full-uniffi")]
#[uniffi::export]
pub fn parse_room_power_levels_presentation(
    power_levels_json: Option<String>,
    own_user_id: Option<String>,
    own_member_power_level: Option<i64>,
) -> Option<ParsedRoomPowerLevelsDto> {
    parse_room_power_levels_presentation_inner(
        power_levels_json.as_deref(),
        own_user_id.as_deref(),
        own_member_power_level,
    )
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn parses_defaults_and_rejects_malformed_or_non_object_json() {
        assert_eq!(
            parse_room_power_levels_presentation_inner(None, None, None),
            None
        );
        assert_eq!(
            parse_room_power_levels_presentation_inner(Some(""), None, None),
            None
        );
        assert_eq!(
            parse_room_power_levels_presentation_inner(Some("not-json"), None, None),
            None
        );
        assert_eq!(
            parse_room_power_levels_presentation_inner(Some("[]"), None, None),
            None
        );
        assert_eq!(
            parse_room_power_levels_presentation_inner(Some("{}"), None, None),
            Some(ParsedRoomPowerLevelsDto {
                users_default: 0,
                events_default: 0,
                state_default: 50,
                invite: 0,
                kick: 50,
                ban: 50,
                redact: 50,
                room_name: 50,
                room_topic: 50,
                room_avatar: 50,
                own_user_level: 0,
            })
        );
    }

    #[test]
    fn applies_overrides_event_fallbacks_and_rejects_non_integers() {
        let json = r#"{
            "users_default": 5,
            "events_default": "10",
            "state_default": 60,
            "invite": true,
            "kick": 70,
            "ban": 80,
            "redact": 90,
            "events": {
                "m.room.name": 25,
                "m.room.topic": "bad",
                "m.room.avatar": 75
            },
            "users": {
                "@alice:example.org": 100
            }
        }"#;
        let from_users = parse_room_power_levels_presentation_inner(
            Some(json),
            Some("@alice:example.org"),
            None,
        )
        .expect("valid power levels JSON");
        assert_eq!(from_users.users_default, 5);
        assert_eq!(from_users.events_default, 0);
        assert_eq!(from_users.state_default, 60);
        assert_eq!(from_users.invite, 0);
        assert_eq!(from_users.kick, 70);
        assert_eq!(from_users.ban, 80);
        assert_eq!(from_users.redact, 90);
        assert_eq!(from_users.room_name, 25);
        assert_eq!(from_users.room_topic, 60);
        assert_eq!(from_users.room_avatar, 75);
        assert_eq!(from_users.own_user_level, 100);

        let from_member = parse_room_power_levels_presentation_inner(
            Some(json),
            Some("@alice:example.org"),
            Some(42),
        )
        .expect("valid power levels JSON");
        assert_eq!(from_member.own_user_level, 42);

        let from_default =
            parse_room_power_levels_presentation_inner(Some(json), Some("@bob:example.org"), None)
                .expect("valid power levels JSON");
        assert_eq!(from_default.own_user_level, 5);
    }
}
