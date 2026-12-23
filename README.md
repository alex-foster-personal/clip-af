# clip-af

A macOS clipboard manager: one hotkey opens a panel over whatever you are doing, with clipboard history, snippets, search filters, group paste and a tab listing your AI coding tools' skills, commands and scripts. It is for people who live on the keyboard and want their history to stay on their own Mac.

Started Tue 13 Oct 2026 as a private tool. This public copy was cleaned up and published, with a fresh history, on Wed 23 Dec 2026.

![The panel opens over a note, a search narrows the history to today's links, three of them are selected and pasted together, then the AI tab previews a skill and recording is paused](docs/demo.gif)

## Requirements

- macOS 14 or later.
- Swift 5.10 or later (Xcode or the Command Line Tools) to build it.
- No third-party dependencies.

## Install

```sh
git clone https://github.com/alex-foster-personal/clip-af.git
cd clip-af
./build.sh
mkdir -p ~/Applications
cp -R build/clip-af.app ~/Applications/
open ~/Applications/clip-af.app
```

There is no Dock or menu bar icon. To start it at login, add it under System Settings > General > Login Items.

**Permissions.** The hotkeys need none. Pasting straight into the app underneath, and "Copy selection", need Accessibility: the app asks at first launch (Privacy & Security > Accessibility). Without it, Return copies and you press Cmd+V yourself. If macOS asks whether clip-af may read what other apps copy, it needs that to record history.

By default the app is signed ad hoc, so macOS forgets the Accessibility permission after a rebuild. If you have a code signing certificate, `CLIP_AF_SIGN_IDENTITY="name of certificate" ./build.sh` keeps it.

## Use

| key | does |
|:--|:--|
| Ctrl+Cmd+V | open on **Clipboard**: what you copied in the last 30 days, with snippets placed among the copies by when each was last used or edited |
| Opt+Shift+Cmd+H | open on **Snippets**: text, files and folders you keep |
| Tab / Shift+Tab, Cmd+1 / 2 / 3 | move between Clipboard, Snippets and **AI** |
| Cmd+Left / Cmd+Right | change section on the AI tab (when the search box is empty) |
| Return / Option+Return / Cmd+Return | paste and close / paste and come straight back / copy only |
| Shift+Up / Shift+Down, Shift+click | select several rows and paste them together |
| Cmd+E | edit the selected text (a clipboard row is saved as a new snippet; on the AI tab the file is edited in place) |
| Cmd+N / Cmd+P | new snippet / save the selected rows as snippets |
| Cmd+Delete | remove the selected snippets or history entries (when the search box is empty) |
| Cmd+Shift+C, or Ctrl+Shift+Cmd+C anywhere | copy the selection from the app in front, for when its own copy will not work |
| Cmd+R | refresh |
| Cmd+, | settings: hotkeys, delimiter, pause, window size, quit |
| Esc | close, or discard the edit |

Files and folders can be dragged onto the panel to keep them as snippets. A half-typed snippet is kept on disk, so it survives closing the panel.

### Search

Plain words must all match. Filters mix freely with them:

| type | finds |
|:--|:--|
| `image:` `file:` `text:` `link:` `snippet:` | that kind of row. Two of them widen each other. `link:example` adds a word |
| `>1h ago`, `>2d` | copied more than that long ago (`m`, `h`, `d`, `w`) |
| `<30m`, `<2d` | copied within that long |
| `today`, `yesterday` | copied on that day. `"today"` in quotes searches for the word |

A search on the Clipboard tab also reaches the AI tab's rows. The checkboxes by Snippets and AI turn either off.

### Group paste

Select several rows and press Return. Texts are joined by the delimiter (new line by default), files go as files, and apps that take no files get their paths.

### The AI tab

It lists what is already on your Mac and copies nothing:

| section | read from | pressing Return pastes |
|:--|:--|:--|
| Skills | `~/.claude/skills`, `~/.codex/skills`, `~/.agents/skills` | the `SKILL.md` file |
| Agents | `~/.claude/agents`, `~/.codex/agents` | the name |
| Commands | `~/.claude/commands` | `/name` |
| Workflows | `~/.claude/workflows` | the name |
| MCP | `~/.claude.json`, `~/.codex/config.toml` | the server's name |
| Scripts | executables in `~/.local/bin` | the path |

To include project folders, or other script folders:

```sh
clip-af() { ~/Applications/clip-af.app/Contents/MacOS/clip-af "$@"; }
clip-af --config set projectsDir ~/code
clip-af --config set scriptDirs '~/.local/bin:~/bin'
```

`projectsDir` is empty by default. When set, each git checkout directly inside it is read for its `.claude` and `.agents` folders.

### From a script

With the shell function above:

```sh
clip-af --list clipboard --search 'link: <1d'    # id, title, subtitle
clip-af --copy ID1 ID2                           # copy one row, or several joined
clip-af --pin-text 'help@example.com' --name Support
clip-af --pin-file ~/Documents/template.txt
clip-af --import-raycast snippets.json           # Raycast's "Export Snippets" file
clip-af --pause ; clip-af --resume
clip-af --clear-history
clip-af --config set clipboard ctrl+cmd+b
clip-af --show ai                                # drive the running app
clip-af --help
```

## How it works

- While the app runs, it checks the clipboard's change count every 0.4 s and appends each new copy (text, link, image or file) to `history.jsonl`. Images are saved as PNG beside it. Copied files are remembered by path, not duplicated.
- Copies marked concealed, transient or auto-generated, which password managers and similar apps use, are not recorded.
- The pause button stops recording. What you copy while paused is not picked up later.
- Limits: 1 MB per text, 20 MB per image, 100 files per copy, 5,000 entries, 500 MB in total, 30 days. Old entries are deleted when the app starts and once an hour.
- Everything is in `~/Library/Application Support/io.github.alex-foster-personal.clip-af/`, in folders that only your user can open. The files clip-af writes there are readable by you only; a file you keep as a snippet keeps its original permissions inside those folders. Nothing is encrypted. `CLIP_AF_HOME` moves it for a command-line run.
- A log with counts, app names and errors, never copied content, is in `~/Library/Logs/io.github.alex-foster-personal.clip-af.log`.
- Nothing is sent anywhere.

## Test

```sh
./build.sh
build/clip-af.app/Contents/MacOS/clip-af --selftest
```

The checks use temporary folders and private named pasteboards, not your clipboard or your data. `--screenshots DIR` draws the panel from made-up rows into PNG files without showing a window. The picture at the top is made from them, with a drawn stand-in for the note.

## Uninstall

Quit it from Settings (Cmd+,), then:

```sh
rm -rf ~/Applications/clip-af.app
rm -rf ~/Library/Application\ Support/io.github.alex-foster-personal.clip-af
rm -f ~/Library/Logs/io.github.alex-foster-personal.clip-af.log
```

Remove clip-af from Login Items and from Privacy & Security > Accessibility if you added it.

## Known gaps

- The selftest covers the recorder, the rules and the files on disk. It does not press keys or use the panel, so hotkeys, pasting into another app, "Copy selection", drag and drop, and the permission prompts have no automated test.
- A secret from an app that does not mark it as concealed is recorded. Pause first, or remove it afterwards.
- A copy replaced within 0.4 s by another one can be missed.
- Rich text is kept as plain text.
- A history row for a file stops working if the file is moved or deleted. Save it as a snippet to keep a copy.
- Hotkeys need Cmd or Ctrl. Key names are shown as on a US keyboard layout.
- With Universal Clipboard, what you copy on another device may be recorded when it reaches this Mac.
- The AI tab reads only the folders listed above, so skills that come inside plugins are not shown.
- No signed or notarised download: you build it yourself.
- Developed with Swift 6.4 on macOS 27. The declared minimums (Swift 5.10, macOS 14) have not been tried.
- macOS only.

## Licence

Apache-2.0, see [LICENSE](LICENSE) and [NOTICE](NOTICE). Copyright 2026 Alex Foster.
