# Change traffic on macOS

## Resend a request

Right-click a request and choose **Resend**, or use **Resend** in the summary
bar. The reply is listed and inspected like any captured request.

## Edit and resend

Choose **Edit and Resend…** to open the request editor with the request filled
in. Change the method, URL, query parameters, headers or body, then press
**Send** (**⌘↩**).

## Write a new request

Choose **New Request** in the sidebar or press **⌘N**.

- **Query:** add parameters with **Add Parameter**.
- **Headers:** add headers with **Add Header**, which suggests common ones
  (Accept, Authorization, Content-Type, Cookie, User-Agent and more). Turn off
  **Send this header** to keep a header without sending it.
- **Body:** pick a **Content Type** (JSON, Form, Text, XML and others). JSON
  bodies can be formatted or minified.

**Reset** returns to the original request. While a reply is still arriving, the
summary bar's **Stop** button ends it, which is useful for long streams.

Resend and editing aren't available for gRPC, WebSocket, bypassed, blocked or
pinned requests.

## URL patterns

Map Local and breakpoints match requests by URL pattern:

- `*` matches any run of characters.
- Matching ignores case.
- A pattern without a scheme matches both `http` and `https`.
- A pattern without `?` ignores the query string.
- A bare host such as `example.com` matches only its root path. Use
  `example.com/*` for every path.

Examples: `https://api.example.com/v1/*`, `*/graphql`, `example.com/users/*`.

## Map Local

Map Local answers matching requests with a file on your Mac instead of the
server's response. Use it to test an app against a response you control.

**Create a rule from a captured response:** select a request and choose **Map
Local** in the summary bar, or right-click and choose **Map Local…**. Weaver
saves the response to a file and fills in the rule.

**Create a rule from scratch:** choose **Map Local** in the toolbar or open
**Settings › Map Local**, then add a rule.

| Field | Meaning |
|---|---|
| **Method** | **Any**, or one method |
| **URL** | The URL pattern to match |
| **File** | The file to serve. **Open** edits it, **Show in Finder** reveals it |
| **Status** | The status code to return |
| **Content-Type** | Leave empty to use the file's extension |
| **Enabled** | Turns the rule on or off |

The file is read again for every request, so edits take effect immediately. The
first matching rule wins; drag rules to reorder them. Mapped requests carry a
**Local** badge. Files created from captured responses are kept in
`~/Library/Application Support/Weaver/Map Local/`.

## Breakpoints

A breakpoint pauses a matching request before it reaches the server, or a
response before it reaches the app, so you can change it.

**Set a breakpoint from a request:** right-click and choose **Breakpoint ›
Pause Requests to This URL…**, **Pause Responses from This URL…** or **Pause
Both…**.

**Set one from scratch:** choose **Breakpoints** in the toolbar or open
**Settings › Breakpoints**. A rule has a **Method**, a **URL** pattern, a
**Pause** choice (**Request**, **Response** or both) and **Enabled**.

When something is paused, a banner says so. Choose **Review** to open the pause
editor, where you can change:

- For a request: the method, URL, headers and body
- For a response: the status, headers and body

Then choose:

- **Resume** (or **Send Edited** after changes) to continue
- **Revert** to undo your edits
- **Later** to leave it paused and close the editor
- **Drop** to fail the request
- **Resume All** to release everything that's paused

Apps have their own timeouts, so a request left paused too long may fail on the
app's side. Bodies over 32 MB can't be held: a large request goes through
without pausing, and a large response fails. Breakpoints don't apply to gRPC,
WebSocket, bypassed or blocked traffic.

## Host rules

Choose **Host Rules** in the toolbar, or open **Settings › Host Rules**. Enter
an exact host (`api.example.com`) or a domain with its subdomains
(`*.example.com`, which also matches `example.com`).

| List | Effect |
|---|---|
| **Bypass** | Traffic passes through without decryption. Use it for apps that pin certificates, so they keep working. This list lasts until Weaver quits |
| **Block** | Requests are answered with `403 Forbidden` and listed as blocked |
| **Allow** | When the list isn't empty, only these hosts and apps are captured. Everything else passes through unrecorded. Apps match by name or bundle ID, for apps on this Mac |

Block and allow lists are kept between launches.

You can also add hosts from the traffic list: right-click a request or domain
and choose **Bypass**, **Block** or **Capture Only**.
