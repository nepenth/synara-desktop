# Link previews and the reader's IP address: options

Date: 2026-11-30. Status: recommendation only, nothing here is implemented.

## The situation

When a message shows a link, the app of every person who reads it fetches the
linked page itself (`crates/synara-core/src/app/link_preview/mod.rs`). Anyone
who can post in a room can therefore post `https://their-server.example/<id>`
and learn, for each reader: the IP address, roughly when the message came on
screen, and that the reader has previews on. This is on by default
(`synara/src/app/state/settings.ts`, `linkPreviews: true`) and works in
encrypted rooms.

What the request no longer reveals (changed 2026-11-30): the app and its
version. Requests carry a fixed User-Agent, Accept and Accept-Encoding, and
nothing else. No cookies, no Referer. Every redirect target is checked against the
private-address rules before it is requested.

What cannot be removed while the device does the fetch: the IP address and
the timing. Hiding those needs someone else to make the request, which means
a proxy or the homeserver.

## Option A: automatic previews only where the sender is already trusted

Load previews automatically in direct messages and invite-only rooms. In
public and knock rooms, show a small "Show preview" control in place of the
card; the fetch happens on click.

Why this boundary: in a DM or an invite-only room, everyone who can post was
invited by a member. In a public room anyone on any federated server can
join and post.

What changes:

- `synara/src/app/features/room/nativeLinkUnfurlCard.tsx`
  (`NativeTimelineLinkUnfurl`): take an `automatic` flag. When false, render
  the control and call `fetchDeviceLinkPreview` from its click handler.
- `synara/src/app/features/room/nativeLinkUnfurl.ts`: `timelinePreviewUrl`
  keeps deciding which URL; add the pure rule
  `previewsLoadAutomatically({ isDirect, joinRule })` with tests.
- `synara/src/app/features/room/NativeTimelinePresenter.tsx`: pass the flag.
  The room's join rule is already available to the web layer
  (`matrix_room_join_rule_snapshot`, `NativeRoomJoinRuleUpdate`) and
  direct-ness through `useIsDirectRoom`. An unknown join rule counts as
  public.
- `synara/src/app/features/settings/media/MediaLinks.tsx` and
  `state/settings.ts`: the setting becomes three-way (Always, Trusted rooms,
  Never) with a settings migration; the default is the decision to make.
- Inbox and search results (`NativeRoomPermalinks` callers) show no preview
  cards today, so nothing changes there.
- iOS: the same rule where `RichLinkEmbeds.swift` starts a preview; iOS reads
  the join rule through the shared core.
- The same boundary should apply to X post embeds and inline GIFs if the
  goal is "no request without a click in public rooms"; those reach X and
  the GIF provider, not the sender, so they matter less.

Trade-offs:

- Cost: one extra click per link in public rooms. In the agent rooms and DMs
  this app is mostly used for, nothing changes.
- A member of an invite-only room can still learn other members' IPs. That is
  the residual risk of any automatic fetch.
- Effort: about a day on desktop, half a day on iOS, plus an e2e check in the
  native timeline harness.

## Option B: ask the homeserver for the preview

The homeserver fetches the page (`GET /_matrix/client/v1/media/preview_url`),
so the site sees the homeserver's address, never the reader's.

What exists already: `crates/synara-core/src/app/media/preview.rs` implements
this with a gate that refuses encrypted rooms (the URL would be disclosed to
the homeserver) and maps the result to a safe shape; the desktop command is
`matrix_media_preview` (`src-tauri/src/matrix/media/product_commands.rs`).
It was the only path before the device fetch replaced it.

What changes:

- `nativeLinkUnfurlCard.tsx` / `nativeLinkUnfurl.ts`: choose the source per
  room. Unencrypted room: call `matrix_media_preview`. Encrypted room: device
  fetch (or Option A's click) because the homeserver must not see the URL.
- A setting or automatic fallback for servers that have previews off.
- iOS: expose the same call through the shared core FFI.

Trade-offs:

- Synapse ships with `url_preview_enabled: false`. It works only where the
  server admin turned it on and configured its IP blacklist. That is why
  previews "failed on most servers" before (CHANGELOG, link previews entry).
  On the user's own homeserver this is a one-line config change, but the
  traffic then leaves from that server's address, which the user said they
  would rather not do.
- The homeserver learns every previewed URL in unencrypted rooms.
- It does nothing for encrypted rooms, which is most DMs and private rooms.
- Effort: about half a day on desktop since the core path exists; iOS needs
  the FFI surface.

## Other routes considered

- A third-party preview proxy: hides the IP, costs money or trust in the
  proxy. Ruled out by the user.
- Routing previews through the user's own gateway: same effect as Option B
  for one user, and the user does not want that traffic on their gateway.
- Previews only for a list of well-known sites: brittle, and the list is a
  maintenance burden.

## Recommendation

Option A, with the default set to "Trusted rooms". It is the only route that
needs no server, no service and no extra traffic anywhere, and it removes the
exposure in the one place where strangers can post. Option B is worth adding
later only as a per-server opt-in for unencrypted public rooms.

## Related limits that stay as they are

- Inline GIFs: a message that is only a GIPHY or Klipy media address loads
  that image straight from the provider, so the provider (not the sender)
  sees the reader's IP. Both providers' terms forbid re-hosting or proxying
  their media, so the app cannot fetch it on the reader's behalf. Settings →
  Media has the switch (`inlineGifLinks`).
- X post embeds: the post is read from X's syndication host and its media
  from X's media hosts; X sees the reader's IP. Switch: `xEmbeds`.
- The Klipy API key ships inside the app and can be extracted. It is used
  only for GIF search from the picker; a provider key in a client app cannot
  be kept secret without a server of our own in between.
