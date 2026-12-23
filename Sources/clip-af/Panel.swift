import AppKit
import Carbon.HIToolbox
import SwiftUI

/// A panel that takes the keyboard WITHOUT activating this app, so the app the user was
/// typing in stays frontmost and a posted Cmd+V lands there.
final class KeyPanel: NSPanel {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }
}

@MainActor
final class PanelController: NSObject, NSWindowDelegate {
    static let size = CGSize(width: 960, height: 700)
    let model = ClipModel()
    private(set) var panel: KeyPanel!
    private var monitor: Any?
    /// Set while a screenshot run drives the panel, so losing key does not hide it.
    var pinnedOpen = false

    /// Built once at launch: showing it later is a single orderFront, not a view build.
    func build() {
        panel = KeyPanel(contentRect: CGRect(origin: .zero, size: Self.size),
                         styleMask: [.nonactivatingPanel, .borderless, .fullSizeContentView],
                         backing: .buffered, defer: false)
        panel.level = .floating
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.hidesOnDeactivate = false
        panel.isMovableByWindowBackground = true
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        panel.delegate = self
        panel.appearance = NSAppearance(named: .darkAqua)
        panel.contentView = NSHostingView(rootView: PanelView(model: model))
        model.close = { [weak self] in self?.hide() }
        model.reopen = { [weak self] in self?.show(.clipboard) }
        model.comeBack = { [weak self] in self?.panel.makeKeyAndOrderFront(nil) }
        model.resize = { [weak self] _ in self?.place() }
        model.reload()
        monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard let self, self.panel.isKeyWindow else { return event }
            return self.handle(event) ? nil : event
        }
    }

    func toggle(_ tab: Tab) {
        if panel.isVisible && model.tab == tab { hide() } else { show(tab) }
    }

    func show(_ tab: Tab) {
        model.open(tab)
        place()
        panel.makeKeyAndOrderFront(nil)
    }

    /// Normal or expanded, never larger than the screen the pointer is on.
    static func frame(expanded: Bool, in visible: CGRect) -> CGRect {
        let want = expanded ? CGSize(width: visible.width * 0.88, height: visible.height * 0.88) : size
        let w = min(want.width, visible.width - 40), h = min(want.height, visible.height - 40)
        let lift = expanded ? 0 : min(visible.height * 0.04, (visible.height - h) / 2)
        return CGRect(x: visible.midX - w / 2, y: visible.midY - h / 2 + lift, width: w, height: h)
    }

    private func place() {
        let screen = NSScreen.screens.first { NSMouseInRect(NSEvent.mouseLocation, $0.frame, false) } ?? NSScreen.main
        guard let visible = screen?.visibleFrame else { return }
        panel.setFrame(Self.frame(expanded: model.config.expanded, in: visible), display: true)
    }

    func hide() { panel.orderOut(nil) }

    func windowDidResignKey(_ notification: Notification) {
        if !pinnedOpen { hide() }
    }

    /// The whole keyboard contract. Returns true when the key was ours.
    private func handle(_ event: NSEvent) -> Bool {
        let flags = event.modifierFlags.intersection([.command, .option, .control, .shift])
        let key = Int(event.keyCode)
        if let slot = model.recording {
            if key == kVK_Escape { model.recording = nil } else { model.setHotkey(Hotkey(key: key, modifiers: Hotkeys.carbon(flags)), for: slot) }
            return true
        }
        if key == kVK_ANSI_Comma && flags == .command { model.toggleSettings(); return true }
        if model.showSettings {
            if key == kVK_Escape { model.toggleSettings(); return true }
            return false
        }
        if model.isEditing {
            if key == kVK_Escape { model.cancelEdit(); return true }
            if flags == .command && (key == kVK_Return || key == kVK_ANSI_S) { model.saveEdit(); return true }
            // A snippet: Tab and Shift+Tab move between its name and its text. A file being
            // edited has no name field, so there Tab is a real tab.
            if key == kVK_Tab && (flags.isEmpty || flags == .shift) && model.editing?.file == nil {
                if (panel.firstResponder as? NSTextView)?.isFieldEditor == true { model.focusBody += 1 } else { model.focusTitle += 1 }
                return true
            }
            return false
        }
        switch (key, flags) {
        case (kVK_Escape, []): hide()
        case (kVK_DownArrow, []): model.move(1, extend: false)
        case (kVK_UpArrow, []): model.move(-1, extend: false)
        case (kVK_DownArrow, .shift): model.move(1, extend: true)
        case (kVK_UpArrow, .shift): model.move(-1, extend: true)
        case (kVK_Return, []): model.paste(keepOpen: false)
        case (kVK_Return, .option): model.paste(keepOpen: true)
        case (kVK_Return, .command): model.copyOnly()
        case (kVK_Tab, []): model.step(1)
        case (kVK_Tab, .shift): model.step(-1)
        case (kVK_ANSI_R, .command): model.refresh()
        case (kVK_ANSI_C, [.command, .shift]): model.copySelection()
        // While the search has text, ⌘←/→ and ⌘⌫ edit it (line start/end, delete to start).
        case (kVK_RightArrow, .command) where model.tab == .ai && model.query.isEmpty: model.cycleGroup(1)
        case (kVK_LeftArrow, .command) where model.tab == .ai && model.query.isEmpty: model.cycleGroup(-1)
        case (kVK_ANSI_E, .command): model.beginEdit()
        case (kVK_ANSI_N, .command): model.newSnippet()
        case (kVK_ANSI_P, .command): model.pinSelected()
        case (kVK_Delete, .command) where model.query.isEmpty: model.removeSelected()
        case (kVK_ANSI_1, .command): model.setTab(.clipboard)
        case (kVK_ANSI_2, .command): model.setTab(.snippets)
        case (kVK_ANSI_3, .command): model.setTab(.ai)
        default: return false
        }
        return true
    }
}

// ----------------------------------------------------------------------------- global hotkeys

/// Carbon hotkeys: system-wide, and they need no privacy permission.
enum Hotkeys {
    nonisolated(unsafe) static var onPress: (HotkeySlot) -> Void = { _ in }
    nonisolated(unsafe) private static var refs: [EventHotKeyRef] = []
    nonisolated(unsafe) private static var installed = false

    static func carbon(_ flags: NSEvent.ModifierFlags) -> Int {
        (flags.contains(.command) ? Hotkey.cmd : 0) | (flags.contains(.shift) ? Hotkey.shift : 0)
            | (flags.contains(.option) ? Hotkey.option : 0) | (flags.contains(.control) ? Hotkey.control : 0)
    }

    /// Drops whatever was registered and registers the config's hotkeys. Returns the
    /// labels that could not be registered (already taken by another app).
    static func apply(_ config: Config) -> [String] {
        if !installed {
            installed = true
            var handlerSpec = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
            InstallEventHandler(GetApplicationEventTarget(), { _, event, _ in
                var hotKey = EventHotKeyID()
                GetEventParameter(event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID), nil,
                                  MemoryLayout<EventHotKeyID>.size, nil, &hotKey)
                let all = HotkeySlot.allCases
                let slot = all[max(0, min(all.count - 1, Int(hotKey.id) - 1))]
                DispatchQueue.main.async { Hotkeys.onPress(slot) }
                return noErr
            }, 1, &handlerSpec, nil, nil)
        }
        refs.forEach { UnregisterEventHotKey($0) }
        refs = []
        var failed: [String] = []
        for (i, slot) in HotkeySlot.allCases.enumerated() {
            let id = UInt32(i + 1), hotkey = config[slot]
            var ref: EventHotKeyRef?
            let hotKeyID = EventHotKeyID(signature: OSType(0x434C4146), id: id)  // 'CLAF'
            let status = RegisterEventHotKey(UInt32(hotkey.key), UInt32(hotkey.modifiers), hotKeyID, GetApplicationEventTarget(), 0, &ref)
            if status == noErr, let ref { refs.append(ref) } else { failed.append(hotkey.label) }
        }
        return failed
    }
}

// ----------------------------------------------------------------------------- edit menu

/// clip-af has no menu bar of its own (it is an accessory app), but macOS delivers ⌘A, ⌘C, ⌘V,
/// ⌘X and ⌘Z to a text field through the Edit menu's key equivalents. Without this menu those
/// keys did nothing in the search box or the snippet editor. It is never shown.
enum EditMenu {
    static func make() -> NSMenu {
        let main = NSMenu()
        let appItem = NSMenuItem()   // macOS treats the first item as the app menu; no ⌘Q here on purpose
        appItem.submenu = NSMenu()
        main.addItem(appItem)
        let editItem = NSMenuItem()
        let edit = NSMenu(title: "Edit")
        edit.addItem(withTitle: "Undo", action: Selector(("undo:")), keyEquivalent: "z")
        let redo = edit.addItem(withTitle: "Redo", action: Selector(("redo:")), keyEquivalent: "z")
        redo.keyEquivalentModifierMask = [.command, .shift]
        edit.addItem(.separator())
        edit.addItem(withTitle: "Cut", action: #selector(NSText.cut(_:)), keyEquivalent: "x")
        edit.addItem(withTitle: "Copy", action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        edit.addItem(withTitle: "Paste", action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        edit.addItem(withTitle: "Select All", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
        editItem.submenu = edit
        main.addItem(editItem)
        return main
    }
}
