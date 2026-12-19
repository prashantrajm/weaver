# Inspect and change traffic on iOS

The iOS app has the same inspector and tools as the Mac app, laid out for a
touch screen. This page covers where things are; the
[macOS pages](../macos/inspect.md) describe each feature in more depth.

## Traffic

**Traffic** groups requests by host. Each host shows its request count, failures
and the time of the last request. **Marked** at the top collects requests you've
pinned, highlighted or annotated. iOS doesn't report which app opened a
connection, so traffic isn't grouped by app.

The chips under the title narrow by kind: **All**, **HTTP**, **HTTPS**,
**WebSocket**, **GraphQL**, **gRPC**, **SSE**, **JSON**, **Form**, **XML**,
**JS**, **CSS**, **Document** and **Media**. **Filters** narrows by method,
status (including codes and ranges such as `401, 500-503`), response content
type, size and duration.

Tap the search button in the dock to search. While searching, pick a scope:
**URL**, **Headers**, **Body** or **All**.

The **More** menu (⋯) has **Recording**, **Block HTTP/3 (keep capturable)**,
**Open Session or HAR…**, **Save Session**, **Export HAR** and **Clear
Traffic**.

### A host's requests

Tap a host to see its requests. Swipe right to pin one. Long-press for:

- **Save Request…**
- **Pin to Top**, **Highlight**, **Add Note…**
- **Resend**, **Edit and Resend…**
- **Copy URL**, and **Copy as** cURL, JavaScript (`fetch`), Python
  (`requests`), Swift (`URLSession`) or Go (`net/http`)
- **Block** the host, or **Capture Only** it

## Request details

Switch between **Request** and **Response**. Each shows the sections that apply:

- **Query**, **Headers** (as rows or raw), **Cookies**, **Form** and **Body**
- **Authorization**, decoded. JWTs show their header, payload and times
  (decoded, not verified). Basic credentials show the username and a hidden
  password
- **GraphQL**: operation, variables and extensions, and **GraphQL Errors** in
  the response
- **gRPC Status** and **Trailers**
- **Events** for Server-Sent Events, with a filter
- **Messages** for WebSocket, live, with a direction filter and payload search

Long-press any row to copy its value, name or both.

The body shows its first lines or a preview. Choose **View Body** for the full
viewer, with **Body**, **Tree** (JSON and XML) and **Raw** modes, search, and
**Expand All** / **Collapse All** in the tree. Previews cover images, SVG, HTML
(with scripts, remote images and styles off), audio, video, fonts and Rive
animations.

The bar at the bottom moves to the **Previous Request** or **Next Request**,
pins, and resends. The ⋯ menu adds **Share URL**, **Save Request…**, **Map
Local…**, **Breakpoint** and the copy options.

## Compose, edit and resend

Choose **New Request** on Traffic to write a request, or **Edit and Resend** on
any request. Edit the method, URL, **Query**, **Headers** and **Body**, then tap
**Send**. Tap a header's circle to keep it without sending it. JSON bodies can
be formatted or minified. **Reset** returns to the original.

Requests you send are listed like captured ones, marked **Sent from Weaver**.

## Saved requests

**Save Request…** keeps a request after traffic is cleared. Give it a name and
optionally a folder. The **Saved** section lists them, with **New Folder**,
search, **Rename or Move…** and **Delete…**. Saved requests stay on the device
and can contain passwords and tokens.

Pins, highlights and notes are kept between launches on iOS.

## Sessions and HAR

From the Traffic **More** menu:

- **Save Session** saves the capture as a `.weaversession` file.
- **Open Session or HAR…** opens a session or a HAR file from a browser or
  another tool. Live capture is hidden while it's open; choose **Close** in the
  banner to return.
- **Export HAR** shares the capture as HAR. It's also in **Settings › Tools ›
  Export Session as HAR**.

## Host rules

Open the lists in **Settings › Tools**. Enter a host or `*.example.com`.

| List | Effect |
|---|---|
| **Bypass List** | Passed through without decryption. Use it for apps that pin certificates |
| **Block List** | Refused, so the request never leaves the device. Requests that use the system proxy are listed as blocked |
| **Allow List** | When it isn't empty, only these hosts are captured. Everything else passes through unlisted |

## Map Local

**Settings › Tools › Map Local** answers matching URLs with your own response.
The easiest start is a captured request: open it and choose **Map Local…** from
its ⋯ menu to start from its response. A rule has a URL pattern, method,
status, content type and body, or **Use a File…** to serve a file. Text bodies
up to 1 MB can be edited in place. Rules are checked top to bottom.

URL patterns work as on the Mac: `*` matches anything, a pattern without a
scheme matches http and https, and one without a query matches any query. See
[URL patterns](../macos/change-traffic.md#url-patterns).

## Breakpoints

**Settings › Tools › Breakpoints**, or **Breakpoint** in a request's ⋯ menu,
pauses matching requests before they're sent, responses before the app gets
them, or both.

While something is paused, a bar shows how many, with **Review**. If Weaver is
in the background, a notification appears instead. In the editor, change the
method, URL or status, the headers (one per line) and the body, then choose:

- **Resume**, or **Send Edited** after changes
- **Revert** to undo your edits
- **Drop** to answer the app with an error and send nothing on
- **Resume All** to release everything

Closing the editor leaves the request paused. The app keeps waiting meanwhile
and may give up after its own timeout.

## Settings

| Panel | Contents |
|---|---|
| **Capture** | **Capture**, **Recording**, **Block HTTP/3**, **Skip Apple Services**, **Show Other Connections** |
| **Tools** | Setup Guide, Certificates, Bypass List, Block List, Allow List, Map Local, Breakpoints, Wi-Fi Proxy, Export Session as HAR |
| **Appearance** | **Theme**: System, Light or Dark (Dark by default) |
| **About** | Version and capture backend |
