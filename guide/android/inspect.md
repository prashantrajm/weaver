# Inspect traffic on Android

## Browse by app or domain

The **Traffic** tab lists the sources of captured traffic. Switch between
**Apps** and **Domains** at the top. Long-press a source to pin it to the top.

Search with **Search apps, hosts, URLs or headers**. While capture runs, the
live view shows the latest 1,000 connections; stop capture to search the whole
history.

Tap a source to see its requests. There you can:

- Search URLs, headers and hosts
- Filter with **All**, **JSON**, **Images**, **WebSocket**, **4xx**, **5xx**,
  **Failed**, **Encrypted**, **HTTPS**, **HTTP**, **TCP** and **UDP**
- Pin the source to the top
- Clear that app's or domain's history from the menu

On a tablet or a large screen, the list and the request open side by side.

## Request details

Tap a request to open it. The tabs are:

- **Overview:** URL, status, timing, sizes and how the connection was handled
- **Request:** headers and body
- **Response:** headers and body
- **Messages:** WebSocket messages, for connections that upgraded to WebSocket

Bodies can be shown as **Raw**, **Formatted** (JSON, XML and form data),
**Hex** or **Image**. Weaver keeps up to 1 MB of each body.

## Copy and share

- **Copy as cURL** copies the request as a `curl` command.
- **Share request** shares it through the Android share sheet.

Both leave out cookies and authorization headers (`Authorization`,
`Proxy-Authorization`, `Cookie`, `Set-Cookie` and `X-API-Key`). URLs and bodies
can still contain private data, so check before you share.

## How a connection was handled

Each connection carries a label:

| Label | Meaning |
|---|---|
| **Decrypted** | Weaver read the full request and response |
| **Passthrough** | Forwarded without decryption, for example because the host is on your never-decrypt list |
| **Certificate rejected** | The app refused Weaver's certificate |
| **Possible certificate pinning** | The app closed the connection right after the handshake. Pinning is one likely cause |
| **Passed through · app trusts only built-in certificates** | The app only trusts system certificates, so Weaver lets its traffic through untouched to keep it working |
| **Passed through · app rejected the certificate earlier** | Weaver learned that this app or host refuses its certificate. See [Learned passthrough](rules-and-settings.md#learned-passthrough) |
| **QUIC blocked · app uses TCP** | Weaver blocked HTTP/3 and the app retried over TCP |
| **Invalid server certificate** | The server's own certificate isn't trusted by Android's built-in certificates |
| **Protocol error** | The connection broke in a way Weaver couldn't parse |

## Export

- **Settings › History › Save HAR 1.2** saves your history as `Weaver.har` for
  browsers' developer tools and other debugging tools. Cookies and authorization
  headers are left out.
