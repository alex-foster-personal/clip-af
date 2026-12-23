# Security

Please report a vulnerability privately: open this repository's **Security** tab and choose
**Report a vulnerability**. Do not put the details in a public issue, and never attach your own
clipboard history.

## What to know about this app

- It records what you copy. The history is stored unencrypted in your user's Library folder,
  readable by your user account only. Anything running as you can read it.
- Copies marked concealed or transient (see nspasteboard.org) are not recorded. An app that does
  not mark its secrets is recorded like any other. Pause recording, or remove the entry.
- Pasting and "Copy selection" need the Accessibility permission, which is powerful.
- Other local processes can ask the running app to show or hide its panel and to re-read its
  settings, through macOS distributed notifications. They cannot ask it to paste or copy.
- It makes no network connections.
