import AppKit
import SwiftUI

@MainActor
final class OverlayController {
    private var panel: OverlayPanel?
    private var store: LauncherStore?
    private var outsideClickMonitor: Any?
    private var localClickMonitor: Any?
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
            let root = OverlayView(store: store, onDismiss: { [weak self] in
                self?.hide()
            }, onBlankClick: { [weak self, weak panel] in
                if panel?.acceptsBlankClick == true { self?.hide() }
            })
            let hosting = NSHostingView(rootView: root)
            hosting.sizingOptions = []
            hosting.autoresizingMask = [.width, .height]
            hosting.wantsLayer = true
            hosting.layer?.backgroundColor = NSColor.clear.cgColor
            panel.contentView = hosting
            panel.onEscape = { [weak self] in
                self?.hide()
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
        if outsideClickMonitor == nil {
            outsideClickMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak self] _ in
                self?.hide()
            }
            localClickMonitor = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak self, weak panel] event in
                if let panel, let window = event.window, window !== panel,
                   !panel.frame.contains(window.convertPoint(toScreen: event.locationInWindow)) {
                    self?.hide()
                }
                return event
            }
        }
        store?.requestSearchFocus()
        DispatchQueue.main.async { [weak self, weak panel] in
            guard let self, self.presentationID == token, self.store?.isVisible == true,
                  let panel, panel.isKeyWindow, NSEvent.pressedMouseButtons == 0 else { return }
            panel.focusSearchField()
        }
    }

    func hide() {
        presentationID += 1
        if let outsideClickMonitor {
            NSEvent.removeMonitor(outsideClickMonitor)
            self.outsideClickMonitor = nil
        }
        if let localClickMonitor {
            NSEvent.removeMonitor(localClickMonitor)
            self.localClickMonitor = nil
        }
        panel?.orderOut(nil)
        store?.hide()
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
    private(set) var acceptsBlankClick = false
    private var pressLocation = NSPoint.zero
    private var lastScrollTime = -Double.infinity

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

    override func sendEvent(_ event: NSEvent) {
        // Only a fresh press can dismiss the background. Some trackpads synthesize a
        // tap at lift-off. This gate applies only to the blank-area action.
        switch event.type {
        case .leftMouseDown:
            pressLocation = event.locationInWindow
            acceptsBlankClick = event.timestamp - lastScrollTime > 0.12
        case .scrollWheel, .swipe, .beginGesture, .endGesture:
            acceptsBlankClick = false
            lastScrollTime = event.timestamp
        case .leftMouseDragged:
            let point = event.locationInWindow
            if hypot(point.x - pressLocation.x, point.y - pressLocation.y) > 4 { acceptsBlankClick = false }
        default:
            break
        }
        // The search field editor otherwise consumes the first Escape.
        if event.type == .keyDown, event.keyCode == 53 {
            onEscape?()
            return
        }
        super.sendEvent(event)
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
