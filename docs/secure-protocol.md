# MyMac Secure Protocol v2

The original `LazyRemote` handshake and key derivation labels are part of the wire protocol. Keep them unchanged across app renames.

Canonical specification of the current implementation, not a claim of independent
security certification or completed hardware validation. The wire formats are
defined by [SecureHandshake](../Sources/RemoteSecurity/SecureHandshake.swift),
[SecureSession](../Sources/RemoteSecurity/SecureSession.swift),
[SecureFrame](../Sources/RemoteProtocol/SecureFrame.swift), and
[SecureMessage](../Sources/RemoteProtocol/SecureMessage.swift). Endpoint policy is
implemented in [RemoteClient](../Sources/RemoteClientCore/RemoteClient.swift) and
[RemoteServer](../Sources/RemoteServerCore/RemoteServer.swift).

## Scope and Threat Model

The iPhone and Apple Watch are independent BLE centrals. The Mac is the BLE peripheral
and protocol server. Application-level encryption replaces the old plaintext
transport. There is no dependency on OS BLE bonding, no system pairing prompt in
this flow, and no legacy fallback. BLE permissions are ordinary `.writeable`;
security comes from the protocol, not from ATT encryption-required permissions.

First pairing uses trust on first use (TOFU). The Mac owner approves the
presented identity, and the client pins the Mac after encrypted approval.
For system controls, compare the ten uppercase hex digits on both screens
before Allow (first five bytes of SHA256(clientIdentity32 + serverIdentity32)).
The comparison is manual. Legacy peers have no code. Device names are self-asserted.
**First pairing is not MITM-proof:** an active attacker can substitute identities
and establish separate sessions. Signatures prove possession of the identity
keys presented in the handshake, not that an unpinned identity belongs to the
intended device. Later connections reject changes to an existing transport pin.

The handshake uses persistent Ed25519 signing identities, fresh X25519 ephemeral
agreement keys, and fresh 32-byte random values. Ephemeral session forward secrecy
is contingent on no successful MITM and destruction of ephemeral/session secrets;
the Swift code drops references, but does not promise explicit memory zeroization.
Compromised endpoints, malicious approved peers, denial of service, traffic timing,
BLE advertisements, identity public keys, and handshake/frame metadata are outside
the confidentiality guarantee. Phone input approval authorizes key, pointer, and
text injection into whichever application receives the Mac's events. System
approval includes controls available with the phone locked. Every device with system
approval can run any current or future Mac shortcut. Local scripts require
device-specific grants. Both run with the Mac user's privileges.

## BLE Surface

| Item | UUID | Properties |
| --- | --- | --- |
| Service | `CD7662C9-9F43-489F-BDD2-9E82E334D46B` | Advertised by Mac |
| Secure control | `64B1C682-BC10-48CF-93F5-8242F02396DD` | Client write with response; server notify |
| Secure input | `3F728627-E19A-4DF6-84CB-81E06DA0C7E9` | Client write with/without response |
| System controls v1 | `CD8B3751-BD8A-4019-A62A-436D5CCED4F2` | Static read-only marker, byte 1 |
| Shortcuts details, Wi-Fi toggle and confirmed join | `00D7BE10-6BF2-4CAF-B010-DAA9BC2B7B0F` | Static read-only marker, byte 1 |
| Instant Hotspot | `2C81D751-1243-40BE-80A8-B1D9B9E5953F` | Static read-only marker, byte 1 |
| Saved hotspot identification | `9B410250-ED76-4635-A3E3-B9657E2B903D` | Static read-only marker, byte 1 |
| Profile-aware Wi-Fi scan | `9586D9DC-F22F-49C0-A653-231F66B2474B` | Static read-only marker, byte 1 |
| Slider previews | `83BD97CA-2765-4C9E-A90A-527C897CC09D` | Static read-only marker, byte 1 |
| Dismiss Siri | `14300437-53EA-4F97-960E-58C159586CCC` | Static read-only marker, byte 1 |
| Type to Siri | `6F139BC2-387E-4986-A7AB-4A965A56A3F1` | Static read-only marker, byte 1 |
| Interactive controls | `48555FB0-0C1E-412F-A2DA-50C80D8771D4` | Static read-only marker, byte 1 |
| Extended details | `065DA5B2-6A9B-4358-8D97-28BB06D0AF50` | Static read-only marker, byte 1 |
| Wi-Fi details | `60CFD98E-F10D-4ECF-895F-F45C9F70556B` | Static read-only marker, byte 1 |
| Native network controls and action paging | `26C518B7-E13C-430B-BBF7-BDC2A5D698B8` | Static read-only marker, byte 1 |

Local development builds can set `LAZY_ISOLATED_BUILD = YES` in the ignored
Debug configuration on both ends. This selects only service UUID
`7B97917D-AC8A-4C97-972E-F86859DF714E` for advertising and discovery.
All characteristics, wire bytes and checks are identical. No cross-service
fallback is allowed. Use distinct development bundle IDs and a distinct widget
group. In this mode the Mac prefixes its Keychain services with the development
bundle ID (`.server.security`, `.system.v1`). It must never import the release
identity or approvals. Phone and watch use the separate development app
containers and Keychain access groups. Pair these builds independently.

The client subscribes to control notifications before sending ClientHello. The
server allocates peer state on subscription. Only the marker is readable. Writes must
have ATT offset zero. Missing secure characteristics or required properties fail
with an update-required status. Legacy plaintext characteristics and text-chunk
helpers have been removed; these endpoints never publish or accept that transport.

## Handshake Bytes

All labels below are literal UTF-8 bytes, without a NUL terminator or separator.
`+` means byte concatenation. Identities are Ed25519 public keys (32 bytes),
ephemeral public keys are X25519 (32 bytes), and signatures are Ed25519 (64 bytes).
Random fields are 32 bytes. Handshake version is the byte `0x02`.

| Message | Exact bytes | Length |
| --- | --- | --- |
| ClientHello | `[2, 1] + clientIdentity32 + clientEphemeral32 + clientRandom32` | 98 |
| Automation ClientHello | `[2, 4] + automationIdentity32 + clientEphemeral32 + clientRandom32` | 98 |
| Unsigned ServerHello | `[2, 2] + serverIdentity32 + serverEphemeral32 + serverRandom32` | 98 |
| ServerHello | `unsignedServerHello + serverSignature64` | 162 |
| ClientFinish | `[2, 3] + clientSignature64 + encryptedClientFinish29` | 95 |
| ServerFinish | `encryptedServerFinish29` | 29 |

For each 98-byte hello: version is at offset 0, role byte at 1, identity at 2,
ephemeral key at 34, and random at 66. Hello lengths and role bytes must match
exactly. ServerHello's signature starts at offset 98. ClientFinish's signature
starts at offset 2 and its record at offset 66.

```text
transcript = UTF8("LazyRemote/handshake/v2")
             + clientHello98 + unsignedServerHello98
serverSignature = Ed25519.Sign(serverIdentityPrivate, transcript + UTF8("server"))
clientSignature = Ed25519.Sign(clientIdentityPrivate, transcript + UTF8("client"))
sharedSecret = X25519(localEphemeralPrivate, peerEphemeralPublic)
```

The server checks any client pin before constructing ServerHello. The client
checks any server pin and verifies the server signature before sending
ClientFinish. The server verifies the client signature and opens the encrypted
client confirmation before returning its encrypted confirmation. Each confirmation
is the one-byte SecureMessage `finish` (`0x09`), encrypted at sequence zero in its
respective control lane. ServerFinish uses frame kind encryptedControl, not a
separate handshake kind. A session can be taken only after confirmation, once;
wrong phases or failed validation cannot advance the handshake.

## Key Derivation and Records

Directional lanes have independent keys, nonce prefixes, and sequence state:

| Raw value | Lane | Sender | Receiver |
| --- | --- | --- | --- |
| 1 | clientControl | Client | Server |
| 2 | serverControl | Server | Client |
| 3 | clientInput | Client | Server |

```text
binding = SHA256(transcript)
material = HKDF-SHA256(sharedSecret,
                      salt = binding,
                      info = UTF8("LazyRemote/v2/lane/" + decimal(lane.rawValue)),
                      outputLength = 36)
key = material[0..<32]
noncePrefix = material[32..<36]
```

For example, lane 1's info is exactly `LazyRemote/v2/lane/1`. Records use
AES-256-GCM with a 16-byte authentication tag and this 12-byte header:

| Offset | Bytes | Field |
| --- | --- | --- |
| 0 | 1 | Version, 2 |
| 1 | 1 | Lane, 1/2/3 |
| 2 | 8 | Sequence, unsigned big-endian |
| 10 | 2 | Sealed length: ciphertext plus tag, unsigned big-endian |
| 12 | Variable | Ciphertext followed by 16-byte tag |

```text
nonce = noncePrefix4 + sequence8BigEndian
authenticatedData = SHA256(transcript) + header12
record = header12 + ciphertext + tag16
```

The nonce is reconstructed, not transmitted separately. Plaintext must be nonempty
and at most 8164 bytes; total record size is 29 through 8192 bytes. The sealed
length must equal the bytes following the header. Lane and sender role must match.
Sequence numbers begin at zero per lane; `UInt64.max` is not usable and exhaustion
fails closed. Control lanes require exact contiguous sequences starting at zero.
Input accepts any first valid sequence, then only strictly increasing sequences,
allowing gaps for lost pointer traffic. Authentication must succeed before the
receive sequence is committed. Old or repeated input sequences are rejected even
if a different frame ID is supplied. Finish consumes control sequence 0; name
uses clientControl sequence 1, and pending/approved starts at serverControl 1.

## BLE Fragmentation

Encrypt the entire application message first, then fragment the resulting record.
Handshake messages are fragmented directly. Each BLE write/notification contains
one frame: a 16-byte header and a nonempty slice of the message.

| Offset | Bytes | Field |
| --- | --- | --- |
| 0 | 1 | Magic, `0xA7` |
| 1 | 1 | Version, 2 |
| 2 | 1 | Kind |
| 3 | 1 | Flags: 0, or 1 for final fragment |
| 4 | 8 | Message ID, unsigned big-endian |
| 12 | 2 | Total reassembled bytes, unsigned big-endian |
| 14 | 2 | Offset, unsigned big-endian |
| 16 | Variable | Payload |

Kinds are clientHello=1, serverHello=2, clientFinish=3, encryptedControl=4,
encryptedInput=5. Maximum reassembled sizes are 1024 for handshake kinds and 8192
for encrypted kinds. Sender MTU must be at least 20 bytes; payload capacity is
MTU minus 16, so an MTU of 20 carries 4 payload bytes. MTU uses the appropriate
Core Bluetooth maximum write/update length; there is no fixed 20-byte assumption.

An assembler permits one in-progress message, beginning at offset zero. Kind, ID,
and total must remain identical; offsets must be exactly contiguous. The final
flag must be set if and only if the fragment ends at total. Unknown flags/kinds,
empty payloads, overlap, gaps, interleaving, or size violations reset assembly and
fail the endpoint. Partial assembly expires after 10 seconds without progress or
30 seconds total. Endpoints also enforce timers when no further frame arrives.
The server has separate control and input assemblers for each peer; the client
has one notification assembler. Senders serialize frames of each message.

**Frame IDs are transport metadata, not cryptographic identities or authenticated
replay counters.** The frame header is not included in record AEAD. The client
additionally requires increasing completed server frame IDs; the server does not
use inbound IDs as a replay guarantee. Record AEAD, lane direction, and record
sequences provide the cryptographic replay checks. Text IDs correlate receipts,
and pending/trusted UUIDs identify UI/store entries; none replace signing keys.

## Encrypted Application Messages

Each plaintext begins with one tag byte. IDs here are unsigned 64-bit big-endian;
strings occupy the remaining bytes as nonempty valid UTF-8, without a length field.

| Tag | Payload after tag | Plaintext size | Lane |
| --- | --- | --- | --- |
| 1 key | command1 + isDown1 (0 or 1) | 3 | clientInput |
| 2 pointer move | `[1] + dxInt16LE + dyInt16LE` | 6 | clientInput |
| 2 pointer click | `[2] + button1 + count1` | 4 | clientInput |
| 2 pointer scroll | `[4] + dxInt16LE + dyInt16LE + phase1` | 7 | clientInput |
| 2 pointer button | `[5] + button1 + isDown1 (0 or 1)` | 4 | clientInput |
| 2 pointer swipe | `[7] + direction1` | 3 | clientInput |
| 3 text | textID8 + UTF-8 (1..4096 bytes) | 10..4105 | clientInput |
| 4 name | UTF-8 (1..128 bytes) | 2..129 | clientControl |
| 5 pending | None | 1 | serverControl |
| 6 approved | None | 1 | serverControl |
| 7 revoked | None | 1 | serverControl |
| 8 textResult | textID8 + success1 (0 or 1) | 10 | serverControl |
| 9 finish | None | 1 | Control confirmation only |
| 10 spotlightResults | count1 (0..8) + typed + count titles, each `len2 (UInt16BE) + UTF-8` | 4..2324 | serverControl |
| 11 spotlightWatch | isOn1 (0 or 1) | 2 | clientControl |
| 12 spotlightQuery | UTF-8 (0..256 bytes) | 1..257 | clientInput |
| 13 textEdit | deleteCount2 (UInt16 BE, 0..4096) + UTF-8 insert (0..4096 bytes), not both empty | 3..4099 | clientInput |
| 18 levelPreview | channel1 (0 volume, 1 brightness) + percent1 (0..100) | 3 | clientInput |
| 19 dismissSiri | empty | 1 | clientControl |

Tag 19 requires both Siri markers. Only an approved phone may send it, including
during its outstanding Siri request. No receipt. Invalidate that peer's live
Siri session, stop observing its answer and dismiss only the matching Siri
window launched by that session. Do the same on disconnect. Do not replay.

Tag 18 requires the slider preview and system control markers. Only an approved
foreground phone with a registered system profile may send it. This encrypted
input is replaceable until sealed and uses writes without response. Its value
is an absolute percentage. The first change is sent immediately and subsequent
samples are coalesced in 16 ms windows. The Mac discards pending samples older
than 100 ms. No preview receipt or retry. Releasing a slider clears its pending
samples and sends a regular tag 15 volume or brightness request, using
the existing tag 16 receipt. Older peers get that request alone. Reject invalid
channels, percentages, lengths and lane violations.

Commands are up=0, down=1, left=2, right=3, mid/Space=4, backspace=5, enter=6,
spotlight=7. Mac keycodes are respectively 126, 125, 123, 124, 49, 51, 36; spotlight
posts Cmd+Space (Command keycode 55 down, 49 down/up, 55 up) on press and nothing on
release. System keys are brightnessUp=8, brightnessDown=9, volumeUp=10, volumeDown=11,
previousTrack=12, playPause=13, nextTrack=14; on press the Mac posts a system-defined
event (subtype 8, `NX_KEYTYPE` 2, 3, 0, 1, 18, 16, 17) down and up, and nothing on
release. The phone repeats held brightness/volume itself. Mac builds before 1.5 reject
commands 8-14 and fail the session. Pointer buttons are left=0, right=1;
count is a raw UInt8 (the codec adds no narrower range restriction). Scroll phases
are began=1, changed=2, ended=3, momentumBegan=4, momentum=5, momentumEnded=6;
scroll deltas are pixels in content direction (positive dy reveals content above).
Pointer sub-tag 3 is unused because legacy `TextChunk` occupied it, and sub-tag 6
was left unused so no two-byte pointer event matched a key event; swipe `[7, d]` now
overlaps spotlight key bytes, which the outer message tag disambiguates. Swipe directions are
the finger motion: left=0, right=1, up=2, down=3; the Mac maps them to Ctrl+→,
Ctrl+←, Ctrl+↑, Ctrl+↓. While a peer holds a button down, its moves are posted as
drag events; disconnect, revoke, or drop releases held buttons like held keys. Pointer
deltas are signed little-endian, unlike record/frame/text IDs. Unknown tags,
invalid lengths, invalid UTF-8, and invalid command/button/boolean values fail.
Only key, pointer, text, textEdit, levelPreview and spotlightQuery messages are accepted by the approved input decoder. Tag 12 is the one string that may be empty (it clears the Mac's Spotlight field) and has no length prefix; the decoder rejects over 256 bytes and invalid UTF-8, and tag 12 on the control lane fails with `wrongPhase`.

Spotlight results mirror (tags 10 and 11). The phone sends `spotlightWatch(1)` when
its Spotlight overlay opens and `spotlightWatch(0)` when it closes; only an approved
peer may send it, after the name exchange. While at least one approved peer watches,
the Mac polls the Accessibility tree of the Spotlight panel (bundle id
`com.apple.campo`, falling back to `com.apple.Spotlight`) every 0.2 seconds and sends
`spotlightResults` to each watching peer when the snapshot changed. A snapshot is
the Mac's typed text plus the visible result titles, top to bottom, at most 8. The
server truncates typed and each title to 256 UTF-8 bytes on a character boundary.
Strings may be empty and may contain newlines. `count 0` means nothing to show,
including when Spotlight closes; the 256-byte cap per string is enforced by the server's truncation, not by the decoder; no panel process or no Accessibility permission also
yields `count 0`. The decoder rejects counts above 8, lengths past the end, trailing
bytes, and invalid UTF-8. A snapshot is sent only while that peer's notification
queue is empty; a skipped one is retried on the next tick with newer data. Watch
state is cleared on off, disconnect, or revoke, and the Mac then stops reading
Accessibility for that peer. Compatibility: builds without these tags fail the
session on an unknown tag, so the phone must not send tag 11 unless the overlay is
open and the Mac must not send tag 10 to a peer that has not sent watch on; a new
phone on an old Mac fails when it opts in, so release both apps together.

Spotlight query (tag 12). While its overlay is open the phone sends its full cleaned
query (newlines replaced by spaces, at most 256 UTF-8 bytes) on every change, and an
empty one right after watch on to clear leftover text; after a reconnect it resends
the current query. A tag 12 still queued on the phone is replaced in place by the
newer one. The Mac applies it only for a watching peer (otherwise ignored), by setting
the value of the `SpotlightSearchField` element in `com.apple.campo`, then
`com.apple.Spotlight`, on its Spotlight queue with one write running and one waiting
(latest wins). The lookup retries every 0.05 seconds for up to 0.5 seconds; if the
field is missing the query is dropped and logged, the session stays up, and no key
events are ever used. The phone presses Enter for "go" once the Mac's `typed` equals the
query and no new snapshot arrived for 0.3 seconds, or after 2 seconds anyway. Builds
13 and 14 keep working against a new Mac; a new phone on a Mac without tag 12 fails
the session when it opens the overlay.

Text edit (tag 13). Live typing: the phone diffs its text field against what it last sent
and sends the change as an edit at the end of the Mac's focused text. The Mac presses
Backspace `deleteCount` times, then types the insert string like tag 3 (a newline presses
Return). Fire-and-forget: no receipt, never replayed or retried; the phone re-baselines
without sending on reconnect, cursor move, or close. Counts are characters (grapheme
clusters); a few apps delete complex emoji per code point. The decoder rejects a delete
count over 4096 or an insert over 4096 bytes (`oversized`), an empty edit or invalid UTF-8
(`malformed`), and tag 13 on the control lane (`wrongPhase`). A Mac without tag 13 fails
the session on the unknown tag, so release both apps together.

### System controls v1

| Tag | Payload after tag | Plaintext size | Lane |
| --- | --- | --- | --- |
| 14 identify | ControlIdentity | 2..3001 | clientControl |
| 15 request | requestID8 + MacAction | 10..3009 | clientControl |
| 16 result | requestID8 + MacResult | 10..3009 | serverControl |
| 17 snapshot | MacSnapshot | 2..3001 | serverControl |

Each object is 1..3000 UTF-8 bytes. The exact schema is
[SystemControl.swift](../Sources/RemoteProtocol/SystemControl.swift). Use Swift
Codable with JSONEncoder sortedKeys and withoutEscapingSlashes, no whitespace,
UUID strings, base64 Data and omitted nil properties. Decoding requires identical
re-encoding. An enum has one case key with a labeled object as its value, e.g.
`{"volume":{"percent":30}}` or `{"lock":{}}`. Keep the existing control record
and frame limits, ID byte order and all historical reservations.

The marker advertises a capability only. It carries no secrets or commands.
When present, send tag 14 in place of tag 4 at clientControl sequence 1, once
after key confirmation. Without it a foreground phone may use secure-v2 input
only. Watch and automation require the marker. An input-only peer gets no
snapshots or system actions. An existing input-only approval requires explicit
Allow to upgrade. A scoped peer cannot silently switch scope or alias or revert
to tag 4. The CLI test option `--allow-new` excludes system identities.

ControlIdentity carries a 1..128-byte name and scope. Only `phone` carries a
32-byte automationKey. The foreground phone generates a separate Ed25519 key per
Mac. The Mac stores this public key and scope on the trusted phone entry. Neither
the public key nor its alias may be reused by another entry. The phone stores the
alias private key, foreground public key, pinned Mac public key and activation
flag under the transport UUID in `com.altay.lazyremote.automation.v1` with
AfterFirstUnlockThisDeviceOnly. Activation follows encrypted approval and
foreground pin persistence. The primary private key stays WhenUnlockedThisDeviceOnly.
The watch uses its own primary key and separate approval.

Automation uses hello role byte 4 in the signed transcript with both pins
required. The server looks up the approved phone for this transport, checks
its alias and denial state, and repeats these checks on encrypted identify
with scope `automation`. No pairing or new trust is available through this path.
All other hello bytes, Finish messages, record roles and derivations stay the
same. Removal of the owning phone revokes its automation access. Forget Mac
also deletes the local alias. If a fresh alias no longer matches a retained
Mac approval, remove the old phone entry on the Mac before pairing again.

An already approved phone session can stay subscribed while the app is
backgrounded. Release any held input and turn off Spotlight observation.
This retained session receives status only. A real background request first
closes it and connects using the separately enrolled automation identity.
If the physical connection survives and no such request intervenes, returning
to the foreground resumes input on the same session and sequence counters.
Disconnection always discards this state and requires a new handshake.

| Capability | phone | automation | watch |
| --- | --- | --- | --- |
| Input and Spotlight | Yes | No | No |
| Discover and select Instant Hotspots | Yes | No | No |
| Open Siri or ask a question on the unlocked Mac | Yes | No | No |
| Slider preview (tag 18) | Yes | No | No |
| Change brightness | Yes | No | No |
| Read display controls and request manual unlock when configured on the Mac | Yes | No | Yes |
| Network details and shortcut artwork | Yes | No | No |
| Read an individual Mac detail and toggle Wi-Fi power | Yes | Yes | Yes |
| Full scan, join arbitrary SSID (including confirmed join), supply custom input | Yes | Yes | No |
| Status, lock, volume, Wi-Fi power, list/join nearby known networks, list/run shortcuts and granted scripts | Yes | Yes | Yes |

Validate at both endpoints. Volume is 0..100, SSID is 1..32 UTF-8 bytes,
password at most 256 bytes, neither may contain NUL. Omitted join password
in `join` requests a protected network using Mac-managed credentials. An
explicit empty password requests an open network. A nonempty password passes
only to CoreWLAN, never as a process argument.

For the Shortcuts marker, use these additional tag 15 actions and the
existing tag 16 result shape. Without the marker fail locally with an update
requirement. No changes to tag 17, old actions, or widget storage.

- `detail(field:)` takes one case of `MacDetail` and returns only its value in
  `output`. The fields are `name`, `hostName`, `model`, `systemVersion`, `build`,
  `screenWidth`, `screenHeight` (main display points), `brightness` (0–100),
  `appearance` (Light or Dark) and `muted` (true or false). Unavailable fields
  return a failure. Reading brightness grants no display control.
- `toggleWiFi` reads power on the serialized Mac control queue, inverts it once
  and verifies the result in a fresh snapshot. Never replay a toggle.
- `joinAndConfirm(ssid:password:)` requires phone or automation scope. Apply
  the same size, NUL, profile and security checks as an ordinary join. Omit
  the password for automatic selection. A supplied password is for a secured
  network only. Both scopes may select a matching saved network via the
  unlocked Mac's Wi-Fi menu. Require Accessibility and an exact known row.
  No second submission after pressing a row. Observe for up to six seconds,
  subject to the live authorization deadline. Only report `completed` with
  a fresh snapshot matching the SSID bytes and a verified association with
  the expected open or secured state. An unconfirmed submission is `unknown`.
  No Internet reachability check, recovery or retry.

The additional read-only profile scan marker allows a phone or automation
client to request `{"scanKnown":{}}` on the encrypted request lane. The Mac can
add `"known":true` to a visible network when its SSID bytes and security match
a saved profile. No offline profile list or credentials are sent. The flag
confers no authority. The original `scan` response omits this field, and a
client without the additional marker uses the original scan to preserve
canonical encoding compatibility. Both forms are unavailable to watches.

Only a foreground phone with the Instant Hotspot marker may send tag 15
`scanWiFi` or `joinHotspot(name:)`. The former adds an optional `hotspots`
array of up to eight device names to a profile-aware scan result. Without
the marker, use the existing profile-aware or plain scan and omit hotspots.
Require a nonblank name of 1–128 UTF-8 bytes without control characters.
The Mac rediscovers a unique matching device before requesting activation.
Compare the returned name byte-for-byte, require a protected network, and
keep temporary credentials on the Mac. Do not fall back to ordinary join.

A foreground phone that discovers **both** the Instant Hotspot and saved
hotspot identification markers can request `{"scanWiFiProfiles":{}}` on the
same encrypted lane. This extends `scanWiFi` with an optional
`"personalHotspot":true` on visible, secured `networks` entries matching a
saved profile marked as a personal hotspot by macOS. Omit it in all other
responses, including `scanWiFi`. Without the new marker, keep using the
previously negotiated scan. The hint only affects grouping. An Instant
Hotspot discovery takes priority for identical name bytes. A saved-only row
uses `joinKnown` with all profile checks intact. No name-based inference,
activation or fallback is authorized by the hint.

Only a foreground phone that discovers the Wi-Fi details marker may issue
a networkDetails(ssid:) request. Tag 16 may include networkDetails only for
that request. Match raw SSID bytes, report radio fields for a visible network,
and include IPv4 and DNS fields only for the currently associated Wi-Fi
interface. Never include credentials, other interfaces or this data in
snapshots. All previous requests and replies retain their encoding.

The Type to Siri marker enables two foreground phone requests on tag 15.
Without it, report an update requirement locally. No fallback or replay.
`openSiri` has no arguments and returns no panel content. `askSiri(text:)`
takes one nonblank line of 1–1024 UTF-8 bytes without control characters.
Require an unlocked Mac, Accessibility and the system Siri text field. Confirm
once, then return new visible Siri card text in the existing result's `output`
field, marking `truncated` when necessary to fit 3000 JSON bytes. If Siri
accepts the submission and its panel disappears without a readable response,
return `sent`. This does not confirm execution. An unreadable response from
a panel that remains open has unknown outcome. No widget or history storage.

The interactive controls marker adds four tag 15 requests. All
existing encoding, authorization, size and replay checks still apply. Older
peers get no new fields. The tag 17 snapshot format is unchanged.

- `displayControls` returns screen state, optional 0–100 brightness and
  `canUnlock` for a paired phone or watch. The latter reflects the Mac-wide
  setting. If reading it fails, omit the flag and include the error in
  `reason`. Without the marker use the previous status request. There is
  no fallback for brightness changes or unlocking.
- `brightness(percent:)` accepts an integer from 0 to 100 and returns the
  measured level when available.
- `unlock` takes no arguments. Require a live, approved phone or watch
  session and Remote Unlock enabled on the Mac. All existing and future
  paired phones and watches qualify. An automation identity never qualifies.
  The Mac stores a `paired-devices-v1` marker in the existing
  `screen-unlock.owner` Keychain slot after saving the local credential.
  An existing canonical UUID in that slot also indicates completed setup,
  independent of the original phone. Missing or malformed markers never
  enable unlock. A saved password alone cannot enable it.
  Before requesting unlock, the stock apps require a fresh locked screen
  and positive setting, then local user authentication in the foreground
  for each gesture. This UI check is not a remote attestation.
  The Mac keeps the login credential locally, checks the locked console
  session and the loginwindow secure field, restricts delivery to that
  process and confirms the result by reading the session state. No global
  typing fallback or automatic resubmission of credentials. A screen saver
  can receive Escape before focus validation. Each input batch targets only
  the verified process. Allow one attempt per ten seconds.
  Within the same authenticated foreground gesture, the client can defer
  once after an explicit cooldown, local busy result, or a wake or initial
  focus failure before any credential input. Recheck the session, current lock
  and enabled setting before continuing. Never replay an unknown result, changed secure field, or submitted credential.
  Forgetting a single device revokes its access without changing the shared
  setting. Disabling Remote Unlock or clearing all trust removes the setting
  and local password.
- `artworkChanges(ids:known:)` takes one to four unique shortcut IDs and
  equally many ordered fingerprints. Use empty data on a cache miss, otherwise
  the first 12 bytes of SHA-256 over three RGB bytes followed by the packed
  mask. Only changed entries are returned. Missing authorization or an
  unavailable image must not erase a cached glyph. Prune when the complete
  catalog confirms a removal. Cache entries belong to the approved Mac.

The extended details marker enables three additional tag 15 requests. They
use the same tag 16 replies, encrypted lanes, approval checks and size limits.
Do not include any of these additions in tag 17 or legacy responses.

- All approved system scopes may request `deviceStatus`. Return the normal
  snapshot with a separate `screen` object. Optional booleans `locked` and
  `displayOn` reflect session lock and any awake display independently.
  Without this marker request `status` and leave these values unknown.
- Only foreground phones may request `networkConfiguration(ssid:)`. Apply
  the same SSID and association checks as `networkDetails`. Include available
  Wi-Fi type, current link address, constrained path, IP configuration, IPv6,
  DNS mode and HTTP proxy mode only for that interface. Omit credentials,
  proxy URLs and other services. Fall back to the Wi-Fi details marker on
  previous Macs.
- Only foreground phones may request `shortcutArtwork(ids:)` with 1–4 unique
  UUIDs. Match the Mac shortcut catalog, skipping scripts and missing IDs.
  Each artwork item has a UUID, 24-bit RGB integer and 400-byte base64-encoded
  mask (40 × 40, four 2-bit opacity samples per byte, most significant first).
  No shortcut execution or new script grant is involved. Without the marker
  the phone keeps local artwork.

Require the native controls marker before sending these additional actions.
The encrypted lane and request IDs are unchanged.

- `knownNetworks` lists visible matches to Mac profiles only. `joinKnown(ssid:)`
  requires a fresh matching profile and nearby network. Watch can use both.
- `joinAutomatic(ssid:)` detects the security type on the Mac. Reject open
  namesakes of protected profiles. Avoid SSID-only association when both open
  and secured candidates are present. For protected networks, ask macOS to
  join using its saved credentials. Earlier servers can return `sent` on
  submission. This carries no association guarantee.
  Unknown protected networks can request interactive password entry. A failed
  saved association must not be interpreted as a missing credential.
  Do not replay the requested join or initiate recovery. The status stream
  reports the actual association independently of submission.
- All join paths now confirm the target as for `joinAndConfirm`. Within
  the six-second observation window and live authorization deadline, require
  matching samples over two seconds, then verify the snapshot and association
  again. A scanned open network advertising OWE transition may also report an
  enhanced open link. OWE cannot confirm a password-protected join. Wait for
  the saved-network helper to exit successfully when used. An explicit helper
  failure returns `failed`, an unconfirmed submission returns `unknown`, and
  only a verified target returns `completed` with a fresh snapshot. Concurrent
  join and Wi-Fi power changes in the same server process are rejected before
  enqueueing. A helper still exiting after cancellation keeps changes blocked.
- `actions` returns a UUID-ordered page. If `truncated` is true, request
  `actionPage(after:)` using the last UUID. Resolve scripts for this owner on
  every page. Recheck membership in the local Shortcuts library before launch.

The original `presets`, `save`, `delete`, `connect` and NetworkPreset shapes
are reserved for decoding historical requests. They cannot access the old
store or change Wi-Fi. Permitted historical requests return a failure.

Script grants bind a UUID to the approved device entry (the phone entry for
automation). Watch sends no dynamic input. Script content must still match
the registered SHA-256 digest. Every shortcut UUID in the Mac library is
available to all approved system identities, including existing approvals.
Old device-bound IDs can still refer to that device's shortcut with the
original input/output settings. UTF-8 stdin and
returned stdout are bounded to 2048 bytes each, subject to JSON limits. No
remote path, script source or interpreter arguments are accepted.

Only approved peers may send requests. Nonzero UInt64 request IDs increase
strictly per session. One request may execute per peer. Reject an unmatched
result or repeated ID. Recheck session, revocation and a 10-second dispatch
deadline before starting queued work. Revocation cannot undo work already
started. The client waits up to 12 seconds to connect and 20 seconds after
queueing. With the dismissal marker the client allows 45 seconds for askSiri,
including the unchanged 10-second start limit and up to 30 seconds observing
a response. Authorization and cancellation remain live while waiting.
Local processes have a 12-second timeout. Never replay on reconnect.
Results carry `completed`, `sent`, `denied`, `failed` or `unknown`. Lock only
acknowledges event posting. Losing a pending receipt leaves the outcome unknown.

The Mac samples status once a second while scoped peers are approved. Push
changes and a 300-second refresh when the peer is idle with no queued
notifications. Clients cache the last snapshot, Mac name, snapshot timestamp
and optional lock state in their local widget group. The lock value comes
from a separate authenticated screen reading or confirmed unlock, never
from a lock dispatch receipt. It is for display only and is not part of tag 17.
No display power or unlock authorization is cached in the widget group.
A received revocation or Forget clears the cache.
An offline device may retain the last reading. No password, script input,
command output or key is placed in the widget group.

## Approval, Trust, and Recovery

1. Client subscribes and sends ClientHello; server sends signed ServerHello.
2. Client verifies the pin/signature and sends signed ClientFinish with encrypted
   confirmation; server verifies both and sends encrypted ServerFinish.
3. Client verifies ServerFinish and sends its encrypted name or identity. Only now may
   the Mac expose a pending approval entry. A hello alone cannot request Allow.
4. A known signing key with matching scope and no block is approved after its saved name and
   transport association update succeeds. Otherwise the server sends pending and
   the owner must select Allow within 300 seconds.
5. Allow persists trust before sending approved. The client persists the Mac's pin
   after receiving authenticated approved, and only then reports connected. Input
   is forbidden before server approval and client readiness.

[PeerTrustStore](../Sources/RemoteSecurity/PeerTrustStore.swift) stores the 32-byte
identity private key in `identity-v2` and JSON trusted peers in `peers-v2`, in
non-synchronizing Keychain generic-password items. Services are
`com.altay.lazyremote.client.security` and `com.altay.lazyremote.server.security`.
iOS saves use `WhenUnlockedThisDeviceOnly`; macOS does not explicitly set an
accessibility class. Each trusted entry contains a UUID, 32-byte public key,
name, and optional Core Bluetooth transport UUID. Duplicate IDs, keys, transport
IDs, malformed names, and malformed stored data are rejected. Transport UUIDs
help locate pins; authentication is by signing-key possession, not BLE identifiers.

Old UserDefaults approvals are ignored: users must reapprove under the new
Keychain trust scheme. UserDefaults `lastPeripheral` remains a reconnect hint,
not an authorization credential. Missing identity with saved peers, malformed
identity/trust data, Keychain errors, or changed pins fail closed. An identity is
generated only when absent and the peer list is empty; it is saved before use.
Loss of both identity and peer records cannot be distinguished from a fresh install.
There is no silent pin replacement or plaintext downgrade.

The iOS ellipsis menu offers Reconnect (stop/start while retaining trust) and
Forget Mac with confirmation. Forget removes only the selected Mac's trust and
saved transport hint, retaining the phone's identity. A persistence failure leaves
the client stopped and visibly failed; retry Forget Mac before reconnecting.
After successful forgetting, the next connection is TOFU again: verify the Mac
before discarding a changed pin.

Mac Paired Devices offers Remove. Removal immediately denies the UUID/key in
memory, disables affected sessions, releases held keys, and attempts encrypted
revoked notification before dropping the peer. If Keychain removal fails, the
status visibly reports failure and the saved entry remains available for retry
Remove (the core error calls this Forget). **Persistence is not guaranteed until
that retry succeeds.** The block is for the current server instance/run, not a
durable revocation across process restart. Do not assume restarting fixes trust
errors or preserves an unsuccessful revocation. Explicit successful reapproval
can clear a block. Failure to deliver revoked does not restore input access.

The Mac also offers Forget All Devices with a destructive confirmation, including
when Disabled or no devices can be listed. Cancellation does not change trust or
sessions. Confirmation immediately closes every approved, pending, and handshaking
peer to input, releases held keys, resets partial messages, and attempts encrypted
revoked notifications before dropping peers. The listener remains enabled if it
was enabled; this is session revocation, not guaranteed physical BLE disconnection.

Bulk reset deletes the `peers-v2` trust item, retaining the Mac's
`identity-v2`. It also clears the separate Remote Unlock setting and password
on the Mac control queue. Success requires both deletions to complete. With a valid existing identity, this
explicit reset can remove malformed peer records without decoding them. A missing
identity with a saved peer record, corrupt identity, or Keychain error still fails
closed; reset never creates or replaces the identity. Repeated resets are safe,
including on a fresh store with neither record.

If bulk deletion fails, both automatic and explicit approval remain blocked for
the current server instance, including across Enabled toggles and sleep/wake.
The menu retains a separate Pairing Reset Failed action for error details and
retry instructions even if Bluetooth status changes. Only a successful bulk-reset
retry removes this block. Saved records are not shown as usable approvals while
blocked. **An unsuccessful reset is not durable across app restart**: old saved
approvals may return, so retry Forget All Devices before restarting.

After successful reset, phones use Reconnect and the Mac owner selects Allow
again. The retained Mac identity still matches existing phone pins; Forget Mac
is not required for an ordinary Mac-side reset. This does not erase phone-side
trust, rotate signing identities, or manage OS Bluetooth bonds, and introduces
no new wire message or plaintext fallback.

## Delivery, Limits, and Lifecycle

Keys, clicks, buttons, swipes, text, and client control/handshake frames use `.withResponse` with
one outstanding write, checked callbacks, and serialized record frames. This
provides reliable ATT transport, not proof of foreground event delivery. Pointer
movement is coalesced, fractional deltas retained, and pending axes clamped to
-32768..32767; move frames use `.withoutResponse` and resume on Core Bluetooth
readiness. Moves share the serialized input queue with reliable events, so frames
of different input records are not interleaved. Scroll `changed` and `momentum`
deltas are coalesced and sent the same way as moves; the other scroll phases flush
pending scroll deltas and are sent with response so a phase transition is never lost.
No unreliable fallback is used
for keys or clicks. Server notifications resume when updateValue backpressure clears.

Unicode text is capped at 4096 UTF-8 bytes, encoded and encrypted as one message,
then fragmented; legacy TextChunk is not the secure transport. Only one text
request may be outstanding per client, with a 30-second receipt deadline. The text
bar trims leading/trailing whitespace before sending; the Spotlight overlay does not
use text messages and sends tag 12 instead. The server invokes
`KeyInjector.type(value)` and then sends encrypted `textResult(success: true)`.
That receipt means **type was invoked, not that the foreground app received or
accepted the text**: CGEvent creation/posting and Accessibility delivery have no
application acknowledgement. Injection uses Unicode event strings in character-
boundary chunks and real Return presses for newlines, independent of key layout.
Do not automatically retry text after timeout/disconnect: injection may already
have happened while its receipt was lost, and retry can duplicate it. Current
endpoints do not resend pending text or provide durable text-ID deduplication.

| Limit/deadline | Current endpoint behavior |
| --- | --- |
| Client outgoing queue | At most 2048 frames and 65536 framed bytes |
| Client queued job / active record | 30 seconds each |
| Client setup/handshake stages | 10-second stage timers, refreshed on handshake progress |
| Client approval wait | 300 seconds; refreshed on pending |
| Server peer count | At most 8 subscribed peers, each with independent session/queues |
| Server notifications per peer | At most 2048 frames and 16384 framed bytes |
| Server notification stall | 10 seconds without progress |
| Spotlight results | At most 8 titles; typed and titles at most 256 UTF-8 bytes each |
| Spotlight query | At most 256 UTF-8 bytes; empty allowed |
| Server handshake through name | 10 seconds idle or 30 seconds from subscription |
| Server pending approval | 300 seconds |
| Partial frame assembly | 10 seconds idle or 30 seconds total |

Server expiry checks run once per second; these are not exact wall-clock delivery
guarantees. Queue overflow, timeout, authentication/phase errors, and malformed
traffic fail the connection/peer rather than bypassing protection. The server
drops protocol state; it does not claim to forcibly terminate the physical BLE
link. Notifications target the specific subscribed central. Multiple approved
phones can inject concurrently; this is not exclusive foreground ownership. Held
commands are tracked per peer, and a release is posted only when no other approved
peer still holds that command. Held keys are released on peer failure/removal,
unsubscribe, server stop, or Bluetooth state loss.

Client failures clear session, assemblies, queued events, pending motion, and text
receipt state, cancel the connection, and remain failed until explicit recovery.
Ordinary disconnect while running reconnects to the same peripheral and performs
a fresh handshake; no session is resumed. On iOS, if Core Bluetooth reports
that it has started reconnecting, the client waits for that attempt instead of
issuing another connect. Either path discards the previous session immediately
and uses the same five-second connection deadline. If Core Bluetooth invalidates
the MyMac GATT service on a ready iPhone connection, discard the session and
pending work even if the physical link stays up. Require the saved transport
to match, scan for a fresh advertisement, then reconnect and authenticate.
Invalidation of unrelated services does not trigger recovery. Only local presentation
state such as an unsent Siri draft can survive a transient link loss. A new
explicit submission requires the same approved Mac. No pending request is replayed.
A saved peripheral can be retrieved
without scanning. A five-second connect timeout switches to a service scan
restricted to the saved peripheral when one exists. Setup timers start after
didConnect. Radio/authorization changes clear volatile
state. The Mac UI rebuilds the listener on wake when enabled. Server stop/state
loss clears peers; persistent trust survives, but process restart loses transient
denial sets. The phone manages one active Mac at a time. Neither stable transport
identifiers across restarts nor automatic recovery from pin/key loss is assumed.

## Outstanding Release Gates

Package tests and simulator/build checks do not establish physical BLE behavior.
Before release, validate on real iPhone/Mac hardware: packet inspection for absence
of plaintext input/name/control, MTU fragmentation, sustained pointer and text
backpressure, write/notification failures, radio loss, sleep/wake, multiple peers,
approval/removal persistence failures, and pin-change/update/Forget Mac recovery.
Obtain independent protocol/security review. Complete signing/notarization and
App Store preparation, and review encryption export classification/compliance.
Do not treat earlier plaintext hardware tests as secure-v2 validation or change
the iOS export declaration automatically without that review.

The following gates remain open; none is marked complete by a build or cleanup:

- System controls on physical hardware, including code comparison, role changes,
  locked background reconnect, watch independence, widget freshness, credential
  privacy, revocation during execution and loss of receipts. See the
  [feature checklist](features/system_control/plan.md).

- Spotlight results mirror on hardware: the panel host and AX identifiers
  (`SpotlightSearchField`, `ResultCell`) were found on one macOS version only, and
  the rows can trail the typed text; test other macOS versions.
- Physical secure-v2 iPhone/Mac testing, including packet inspection for plaintext
  leakage, MTU fragmentation, sustained backpressure, failures, sleep/wake,
  reconnection, multiple peers, held-key cleanup, and receipt ambiguity.
- Pin-change/update/re-pairing flows and Keychain key-loss, approval, and removal
  failure tests on hardware, including unsuccessful revocation across restart.
- Independent protocol/security review before treating the custom handshake as
  release-ready.
- Developer ID signing, hardened runtime, notarization release validation, App
  Store review preparation, privacy disclosures, and encryption export
  classification/compliance review.
