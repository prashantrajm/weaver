# macOS settings reference

Open Settings with **⌘,** or the **Settings** button in the sidebar. Press
**Esc** to return to the traffic.

## General

| Setting | Default | Effect |
|---|---|---|
| **Capture This Mac** | On | Routes this Mac's traffic through Weaver while capture runs. Same as **This Mac** in the sidebar |
| **Skip Apple services** | On | Lets Spotlight, iCloud and similar Apple services go around Weaver |
| **Block HTTP/3** | On | Keeps apps on TCP so their traffic can be decrypted. Turns back on at every launch |
| **Port** | 9090 | The proxy port. It can't be changed |
| **Status** | | Whether capture is running |

## Certificate

Shows whether this Mac trusts Weaver's certificate.

- **Trust Certificate…** adds and trusts the certificate.
- **Remove Certificate…** removes it. See
  [Removing the certificate](../certificates-and-privacy.md#removing-the-certificate).
- **Show in Finder** reveals the public certificate file.
- **Check Again** re-reads the trust state.

## Devices

The proxy address to enter on a phone or tablet, with step-by-step setup,
**Share Certificate…** and **Show in Finder**. See
[Capture an iPhone, iPad or another computer](capture.md#capture-an-iphone-ipad-or-another-computer).

## Host Rules, Map Local, Breakpoints

The same editors as the toolbar buttons. See [Change traffic](change-traffic.md).

## AI Assistants

Lets AI assistants such as Claude Code, Codex, Claude Desktop and Cursor read
the traffic Weaver captures, over the Model Context Protocol (MCP). It's off
until you turn it on.

| Setting | Default | Effect |
|---|---|---|
| **Allow AI assistants** | Off | Runs an MCP server on this Mac while Weaver is open |
| **Hide credentials** | On | Authorization headers, cookies and API keys reach assistants as `[hidden]` |
| **Allow assistants to take actions** | Off | Lets assistants resend captured requests, with changes, and route this Mac's traffic through Weaver |
| **Port** | 9190 | The server's port. Change it if another app uses 9190 |
| **Status** | | Where the server listens, or why it couldn't start |

To connect an assistant, pick it under **Connect an Assistant** and copy the
command or config shown. Claude Code, Codex and Claude Desktop launch
`weaver-mcp` from inside Weaver.app, which finds the server by itself. Other
clients connect to `http://127.0.0.1:9190/mcp` with the token shown.

With **Start Weaver in the background when it's closed** ticked, the setup adds
`--headless`. Then, when Weaver isn't open, the assistant's first request for
traffic starts it in the background: no window and no Dock icon. It captures
only apps you point at its proxy (`127.0.0.1:9090`) and leaves this Mac's proxy
settings alone. It quits when the assistant does. If Weaver is already open, the
assistant uses that instead. Starting in the background only works after you
turn on **Allow AI assistants**. **This Mac** shows off during a background
run, whatever you chose; your choice applies again the next time you open
Weaver yourself.

Assistants can list and search requests, read headers and bodies, read
WebSocket messages, and copy a request as cURL or code. They can also show
Weaver's window, which keeps the traffic captured in the background, and quit a
Weaver they started. With **Allow assistants to take actions** on, they can
resend a captured request with a different method, path, query, headers or
body. A resent request goes to the same server as the original, keeps its
hidden credentials, and appears in the traffic list as a replay. They can also
route this Mac's traffic through Weaver, which asks for your password the first
time. Assistants can't change rules or your settings.

The server listens on `127.0.0.1` only, so other devices can't reach it, and it
turns away requests from web pages. **New Token…** replaces the token; clients
set up with the URL and token then need the new one.

## About

The version, and links to the source code, releases and issue tracker.

## Keyboard shortcuts

| Shortcut | Action |
|---|---|
| **⌘,** | Settings |
| **⌘N** | New request |
| **⌘O** | Open session or HAR |
| **⌘S** | Save session |
| **⌘F** | Search |
| **Esc** | Clear search, or leave Settings |
| **⌘↩** | Send in the request editor, save in the note editor |
