# Discovery and wake (PS5)

Everything here comes from the owner's captures of the official Mac app and a PS5 on 2026-11-25
(`SOURCES.md` S-008 to S-010). Identifiers, names and credentials are redacted; examples use made-up values.

## Transport

- UDP, console port **9302** [S-010]. The client sends from an ephemeral port; the console replies to that port.
- Text, HTTP-like: a request line or status line, then `key:value` lines (no space after the colon) [S-010].
- The official app searches only when the user presses Connect. Listing a paired console sends nothing [S-009].

## Search request (client → console)

Broadcast to the subnet broadcast address (`192.0.2.255` in the capture), sent from every active interface,
repeated about once a second until a reply arrives [S-010]. Lines end in CRLF and the message ends with an
empty line (63 bytes):

```
SRCH * HTTP/1.1\r\n
device-discovery-protocol-version:00030010\r\n
\r\n
```

Nothing in the request is console-specific, so the same message can be sent unicast to a known address.
Unicast search was not observed in the captures; it is how PSSTream probes manually added consoles.

## Search response (console → client)

Sent unicast to the requester. Lines end in LF only [S-010].

```
HTTP/1.1 620 Server Standby        (rest mode)
HTTP/1.1 200 Ok                     (awake)
host-id:0A1B2C3D4E5F
host-type:PS5
host-name:Example-PS5
host-request-port:997
device-discovery-protocol-version:00030010
system-version:14230000
```

| Field | Observed value | Notes |
|---|---|---|
| status | `620 Server Standby` / `200 Ok` | Rest mode vs awake [S-010]. 620 seen before wake, 200 about 17 s after the wake message. |
| `host-id` | 12 upper-case hex characters | Stable console identifier. Redacted. |
| `host-type` | `PS5` | |
| `host-name` | the console's name from its settings | Redacted. |
| `host-request-port` | `997` | Meaning not yet known; the session itself used TCP 9295 (see `session.md`). |
| `device-discovery-protocol-version` | `00030010` | Same value as the request. |
| `system-version` | `14230000` | Console firmware version, encoded as 8 decimal digits. |

## Wake request (client → console)

Sent unicast to the console's 9302 after a `620` reply, twice 0.6 s apart [S-010]. Lines end in LF only.

```
WAKEUP * HTTP/1.1
client-type:vr
auth-type:R
model:m
app-type:r
user-credential:-1234567890
device-discovery-protocol-version:00030010
```

`user-credential` is a signed decimal number (10 digits, negative in the capture). Where it comes from is
open question D6. After the wake message the console started mDNS and SSDP announcements about 12 s
later and answered a search with `200 Ok` about 17 s later [S-010]. A TCP connection to 9295 while
resting was refused with RST [S-010].

## Pairing-time probe (UDP 9295)

Just before registration (code entry), the app broadcast a 4-byte binary probe to UDP **9295** and the
console answered with 7 bytes [S-008]:

| Direction | Bytes |
|---|---|
| client → broadcast:9295 | `53 52 43 33` ("SRC3") |
| console → client:9295 | `52 45 53 33 01 01 00` ("RES3" 01 01 00) |

Meaning of the trailing bytes is unknown. This was not seen on later connects [S-010].
