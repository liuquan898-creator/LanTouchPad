# LAN protocol v1

Discovery: send UTF-8 `LANTOUCHPAD_DISCOVER_V1` to UDP port 45831 (broadcast or unicast). The PC replies to the sender's source port:

```json
{"app":"LanTouchPad","protocol":1,"name":"DESKTOP-NAME","port":45832}
```

`GET http://PC:45832/info` returns the same JSON. Connect to `ws://PC:45832/ws`; the first message is the metadata above. A second controller receives HTTP 409. Browser requests containing an `Origin` header receive HTTP 403. There is no authentication or encryption.

PC 1.0.2 adds a `version` field to discovery metadata and exposes `GET /diagnostics` to loopback clients only. Diagnostics contain the receiver version, elevation, foreground process name, input desktop and cursor bounds; no input text is recorded.

Each WebSocket text message is one JSON object:

| Type | Fields | Behavior |
| --- | --- | --- |
| `move` | `dx`, `dy`: finite numbers | Relative movement, individual axes clamped to +/-2000, fractional movement retained |
| `scroll` | `dy`: finite number | Windows wheel units, 120 units per notch, positive scrolls up |
| `click` | `button`: `left` or `right` | Down followed by up |
| `button` | `button`, `down`: boolean, optional `copy`: boolean | Hold or release a button. A completed left drag copies with Ctrl+C by default; `copy:false` suppresses copying on canceled gestures |
| `release` | none | Release all held buttons and discard fractional deltas |
| `key` | `key` | `enter`, `backspace`, `tab`, `escape`, `delete`, `left`, `right`, `up`, `down`, `home`, `end` |
| `text` | `text`: string, `id`: string | At most 4000 UTF-16 code units; inject Unicode into the focused application |
| `ping` | none | Receive `{"type":"pong"}` |
| `transfer` | `active` boolean | Only when the handshake advertises `transfer: 1`. Signal that the phone is available for a separate transfer connection. |

Line breaks in a `text` payload (LF, CRLF, or CR) are sent as Shift+Enter, separately from the explicit `key: enter` command. Line breaks require a target editor that supports this shortcut.

Successful text injection receives `{"type":"textAck","id":"..."}`. This confirms Windows accepted the input, not that the target application stored it. Validation or input errors receive `{"type":"error","message":"..."}`. Text is never automatically retried after an ambiguous failure.

Send an application `ping` every 2 seconds. Incomplete or silent sessions time out after 10 seconds and release all held buttons. Abrupt disconnect also releases buttons. Maximum message size is 65535 bytes; messages above 500 per second close the session.

## File and clipboard transfers

The Windows user companion reads the active controller IP and transfer flag from the local receiver at `http://127.0.0.1:45832/receiver/state`. For a 1.0.4 service, which has no transfer flag, it tries the active controller while connected. It stops when the session locks or the controller disconnects. No transfer payloads or credentials use the control WebSocket.

Android listens on TCP 45833 only during an action and accepts the selected PC's IP. The Windows companion connects as TCP client and acts as the TLS server. Each connection carries one operation. The phone displays the first 12 hex digits of the SHA-256 certificate fingerprint for comparison during initial pairing. Credentials are keyed by the full fingerprint. A one-use 6-digit code exchanges for a random 32-byte token, encoded as uppercase hex. The PC keeps the token hash and protects its certificate with user-level DPAPI. The phone wraps the token using Android Keystore.

Each control frame contains a big-endian 32-bit byte count followed by UTF-8 JSON. Requests have a 16 KiB limit and replies have a 1 MiB limit. A request contains `action` and the paired phone's `token` when available. Errors return `error` or `paired: false`. File size is limited to 200 MiB.

| Action | Request | Reply |
| --- | --- | --- |
| `status` | Optional token for the presented certificate | `paired` |
| `pair` | `code` after checking the PC fingerprint | `token` |
| `list` | Slash-separated logical `path` (empty for roots), zero-based `offset` | `items` with name, folder and size, plus `more` |
| `get` | Logical file `path` | `name`, `size`, followed by exactly that many raw bytes |
| `put` | Single-component `name`, `size` or -1 for unknown | After `ready: true`, send length-prefixed raw chunks up to 64 KiB and a zero length. PC returns the actual saved `name`. |
| `clipboard` | No extra fields | Current plain `text` |
| `watch` | Optional `previous` clipboard sequence | Current `sequence` and, only on change, new `text`. Without `previous` it establishes a baseline without reading text. |
