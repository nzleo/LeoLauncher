import AppKit
import SwiftUI

@MainActor
final class OverlayController {
    private var panel: OverlayPanel?
    private var store: LauncherStore?
    private var presentationID = 0
    private var dismissedForLaunch: Int?

    func bind(store: LauncherStore) {
        self.store = store
        store.onDismissOverlay = { [weak self] in
            guard let self else { return }
            self.hide()
            self.dismissedForLaunch = self.presentationID
        }
        store.onLaunchFailure = { [weak self] in
            guard let self, self.dismissedForLaunch == self.presentationID else { return }
            self.show()
        }
        if panel == nil {
            let panel = OverlayPanel()
            let root = OverlayRootView(store: store) { [weak self] in
                self?.hide()
            }
            let hosting = NSHostingView(rootView: root)
            hosting.sizingOptions = []
            hosting.autoresizingMask = [.width, .height]
            hosting.wantsLayer = true
            hosting.layer?.backgroundColor = NSColor.clear.cgColor
            panel.contentView = hosting
            panel.onEscape = { [weak self] in
                self?.handleEscape()
            }
            self.panel = panel
        }
    }

    func toggle(focusSearch: Bool = false) {
        if store?.isVisible == true {
            hide()
        } else {
            show(focusSearch: focusSearch)
        }
    }

    func show(focusSearch: Bool = false) {
        guard let panel, let screen = screenForMouse() else { return }
        presentationID += 1
        let token = presentationID
        store?.isVisible = true
        store?.rotateQuote()
        store?.screenInsets = ScreenChromeInsets.matching(screen)
        if panel.frame != screen.frame {
            panel.setFrame(screen.frame, display: false)
        }
        panel.level = OverlayPanel.overlayLevel
        NSApp.activate(ignoringOtherApps: true)
        panel.makeKeyAndOrderFront(nil)
        panel.orderFrontRegardless()
        store?.requestSearchFocus()
        DispatchQueue.main.async { [weak self, weak panel] in
            guard let self, self.presentationID == token, self.store?.isVisible == true,
                  let panel, panel.isKeyWindow, NSEvent.pressedMouseButtons == 0 else { return }
            panel.focusSearchField()
        }
    }

    func hide() {
        presentationID += 1
        panel?.orderOut(nil)
        store?.hide()
    }

    func handleEscape() {
        if let query = store?.query, !query.isEmpty {
            store?.query = ""
            store?.requestSearchFocus()
        } else {
            hide()
        }
    }

    private func screenForMouse() -> NSScreen? {
        let point = NSEvent.mouseLocation
        return NSScreen.screens.first { NSMouseInRect(point, $0.frame, false) } ?? NSScreen.main
    }
}

final class OverlayPanel: NSPanel {
    init() {
        super.init(
            contentRect: NSRect(x: 0, y: 0, width: 800, height: 600),
            styleMask: [.borderless, .fullSizeContentView],
            backing: .buffered,
            defer: false
        )
        isOpaque = false
        backgroundColor = .clear
        hasShadow = false
        level = OverlayPanel.overlayLevel
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary]
        isFloatingPanel = true
        becomesKeyOnlyIfNeeded = false
        hidesOnDeactivate = false
        animationBehavior = .none
        titleVisibility = .hidden
        titlebarAppearsTransparent = true
        isMovable = false
        appearance = NSAppearance(named: .darkAqua)
    }

    static var overlayLevel: NSWindow.Level {
        let dock = Int(CGWindowLevelForKey(.dockWindow))
        let popup = Int(CGWindowLevelForKey(.popUpMenuWindow))
        let overlay = Int(CGWindowLevelForKey(.overlayWindow))
        let status = Int(CGWindowLevelForKey(.statusWindow))
        return NSWindow.Level(rawValue: max(dock + 2, popup, overlay, status + 1))
    }

    var onEscape: (() -> Void)?

    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { true }

    func focusSearchField() {
        // SwiftUI's focus value can already be true after an index button took the field editor.
        guard !(firstResponder is NSTextView), let contentView else { return }
        func editableField(in view: NSView) -> NSTextField? {
            if let field = view as? NSTextField, field.isEditable { return field }
            for child in view.subviews {
                if let field = editableField(in: child) { return field }
            }
            return nil
        }
        if let field = editableField(in: contentView) { makeFirstResponder(field) }
    }

    override func cancelOperation(_ sender: Any?) {
        onEscape?()
    }

    override func keyDown(with event: NSEvent) {
        if event.keyCode == 53 {
            onEscape?()
            return
        }
        super.keyDown(with: event)
    }
}

struct ScreenChromeInsets: Equatable, Sendable {
    var top: CGFloat
    var leading: CGFloat
    var bottom: CGFloat
    var trailing: CGFloat

    static let zero = ScreenChromeInsets(top: 0, leading: 0, bottom: 0, trailing: 0)

    static func matching(_ screen: NSScreen) -> ScreenChromeInsets {
        let frame = screen.frame
        let visible = screen.visibleFrame
        return ScreenChromeInsets(
            top: max(0, frame.maxY - visible.maxY),
            leading: max(0, visible.minX - frame.minX),
            bottom: max(0, visible.minY - frame.minY),
            trailing: max(0, frame.maxX - visible.maxX)
        )
    }
}

struct OverlayRootView: View {
    @Bindable var store: LauncherStore
    var onDismiss: () -> Void

    var body: some View {
        OverlayView(store: store, onDismiss: onDismiss)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}
