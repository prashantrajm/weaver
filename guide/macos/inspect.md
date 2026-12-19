# Inspect requests on macOS

## The sidebar

- **All Traffic** lists everything captured.
- **Marked** collects requests you've pinned, highlighted or annotated.
- **Saved** holds requests you've saved. See [Keep your work](keep-your-work.md).
- **Apps** groups traffic by the app that sent it. Right-click an app to clear
  its requests or choose **Capture Only** it.
- **Domains** groups traffic by host. A red dot marks hosts with failed
  requests. Right-click a domain to clear, bypass, block or capture only it.

## The traffic list

Each row shows an outcome icon, **Method**, **URL**, **Client**, **Status**,
**Duration**, **Size** and **Proto** (H1, H2, WS or gRPC). The URL column wraps
the full endpoint and shows a note or highlight colour if you've added one. An
open lock marks a request sent without encryption.

The **Status** column also shows how a request ended when it didn't get a normal
response: **BYPASS**, **BLOCKED**, **PAUSED**, **PINNED** (the app rejected
Weaver's certificate) or **ERR**. gRPC calls show their gRPC status, such as
`NOT_FOUND`.

**Clear** in the toolbar empties the list.

### Type tabs

Narrow the list by kind: **All**, **HTTP**, **HTTPS**, **WebSocket**,
**GraphQL**, **gRPC**, **SSE**, **JSON**, **Form**, **XML**, **JS**, **CSS**,
**Document** and **Media**.

### Filters

**Filters** in the toolbar narrows by:

- **Method**
- **Status**: 1xx to 5xx, Failed, or specific codes and ranges such as
  `401, 500-503`
- **Response content type**
- **Response size (KB)**, minimum and maximum
- **Duration (ms)**, minimum and maximum

The button shows how many filters are active. **Reset** clears them.

### Search

Press **⌘F** to search. The scope menu picks what to search: **URL** (also
matches method and status), **Headers**, **Body** or **All**. Search combines
with the type tab and filters. **Esc** clears it.

## The inspector

Select a request to open it. The summary bar shows the method, status, URL,
sizes and timing, with buttons to copy the URL, save, resend, set a breakpoint,
map the response to a local file and copy the request as cURL.

The request and response sit side by side. Each side shows only the tabs that
apply:

| Tab | Shows |
|---|---|
| **Header** | Headers, and gRPC trailers |
| **Query** | Query parameters, decoded |
| **Auth** | The Authorization header, decoded. JWTs show the header, payload and issue and expiry times (decoded, not verified). Basic credentials show the username and a hidden password |
| **Cookies** | Request cookies and `Set-Cookie` attributes |
| **Form** | URL-encoded and multipart fields, including file uploads |
| **GraphQL** | The operation, variables and extensions. Batches show each operation, and response `errors` are called out |
| **Events** | Server-Sent Events, listed as they arrive |
| **Body** | The body with syntax highlighting for JSON, XML, HTML and more, and **Find in body** |
| **Tree** | JSON or XML as a collapsible tree, with search, **Expand All** and **Collapse All**. Right-click a node to copy its value, path or key |
| **Raw** | The body exactly as sent |
| **Preview** | Images, SVG, video, audio, fonts, HTML pages and Rive animations |

Compressed bodies (gzip, deflate, Brotli) are decoded for display, and the
compressed and decoded sizes are shown.

HTML previews run with scripts, remote images and styles turned off, so
previewing a page never sends a request.

### GraphQL

GraphQL requests are labelled by operation in the list, for example
`query GetUser`. Search finds them by operation name, and the **GraphQL** type
tab lists only them. Persisted queries are recognised.

### gRPC and gRPC-Web

Unary and streaming calls pass through live. Each message is decoded without a
`.proto` file, so fields are shown by number. The response shows the call's real
gRPC status and trailers.

### WebSocket

A WebSocket connection shows its handshake beside a live message table (**Time**,
**Type**, **Size**, **Payload**). Filter by **All**, **Sent** or **Received**, or
search payloads. Each message can be viewed as text, a tree, GraphQL or raw.
GraphQL subscriptions over WebSocket are decoded.

### Server-Sent Events

An event stream lists each event as it arrives, with its type, ID and data. Each
event can be viewed as text, a tree or raw.

### Requests Weaver couldn't read

- **Tunnelled without decryption:** the host is on your bypass list.
- **Blocked:** the host is on your block list.
- **Couldn't decrypt:** the app refused Weaver's certificate, usually because of
  certificate pinning. See
  [What Weaver can't decrypt](../certificates-and-privacy.md#what-weaver-cant-decrypt).

## Copy a request as code

Right-click a request and choose **Copy as**, or use the **cURL** button in the
summary bar:

- cURL
- JavaScript (`fetch`)
- Python (`requests`)
- Swift (`URLSession`)
- Go (`net/http`)

## Size limits

Weaver always forwards traffic in full. For display it keeps up to 50 MB of each
body, 4 MB of each direction of a gRPC call and 5,000 messages per WebSocket.
