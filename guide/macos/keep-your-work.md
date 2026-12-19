# Keep your work on macOS

## Pin, highlight and annotate

Right-click a request:

- **Pin to Top** keeps it at the top of the list.
- **Highlight** colours its row red, orange, yellow, green, blue or purple.
- **Add Note…** attaches a note. Notes are searchable and shown in the URL
  column.

Everything you've marked is collected under **Marked** in the sidebar. Marks
last until you clear the traffic or quit; save a session to keep them.

## Saved requests

Save a request to keep it after the traffic is cleared. Choose **Save Request…**
from the right-click menu or the bookmark button in the summary bar, give it a
name and optionally a folder.

The **Saved** view in the sidebar lists them. From there you can:

- Create folders with **New Folder**
- Right-click a request to **Rename or Move…** or **Delete…**
- Right-click a folder to **Rename…** or **Delete Folder, Keep Requests**
- Search saved requests, and resend or edit them like any other request

Saved requests stay on your Mac in
`~/Library/Application Support/Weaver/Saved Requests` until you delete them.
They include full headers and bodies, so they may contain passwords and tokens.

## Sessions

A session file keeps a whole capture, including pins, highlights and notes.

- **File › Save Session…** (**⌘S**) writes a `.weaversession` file.
- **File › Open Session or HAR…** (**⌘O**) opens a session or a HAR file.

While a file is open, a banner shows its name and live capture carries on in
the background. Choose **Close Session** to return to live traffic.

## HAR

HAR (HTTP Archive) files work with browsers' developer tools and most other
debugging tools.

- **Export HAR…** in the toolbar's **More** menu exports the current list as
  HAR 1.2. Notes are exported as HAR comments.
- **Open Session or HAR…** (**⌘O**) imports a HAR file from a browser or another
  tool. Entries that can't be read are skipped and counted in the banner.

Session and HAR files contain full requests and responses. Treat them like
passwords before you share them.
