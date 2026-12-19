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
