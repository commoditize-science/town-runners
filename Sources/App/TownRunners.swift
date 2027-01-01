import SwiftUI

@main
struct TownRunners: App {
  @NSApplicationDelegateAdaptor(MenuController.self) private var menu
  var body: some Scene {
    Settings { EmptyView() }
  }
}

private final class MenuPanel: NSPanel {
  override var canBecomeKey: Bool { true }
  override func cancelOperation(_ sender: Any?) { performClose(sender) }
}

@MainActor
private final class MenuController: NSObject, NSApplicationDelegate, NSWindowDelegate {
  private let store = Store()
  private var item: NSStatusItem?
  private var panel: MenuPanel?
  private var outsideClick: Any?

  func applicationDidFinishLaunching(_ notification: Notification) {
    let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
    self.item = item
    item.button?.image = NSImage(
      systemSymbolName: "server.rack", accessibilityDescription: "Town Runners")
    item.button?.target = self
    item.button?.action = #selector(toggle)
  }

  @objc private func toggle() {
    if let panel {
      panel.close()
      return
    }
    guard let button = item?.button, let window = button.window,
      let screen = window.screen
    else { return }
    let anchor = window.convertToScreen(button.convert(button.bounds, to: nil))
    let panel = MenuPanel(
      contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel, .closable],
      backing: .buffered, defer: false)
    self.panel = panel
    panel.delegate = self
    panel.isReleasedWhenClosed = false
    panel.isOpaque = false
    panel.backgroundColor = .clear
    panel.hasShadow = true
    // Browsers may activate even when Launch Services requests a background tab.
    panel.hidesOnDeactivate = false
    panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary]
    panel.level = .popUpMenu
    let frame = screen.frame
    let content = Panel(store: store)
      .fixedSize()
      .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
      .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).strokeBorder(.separator))
      .onGeometryChange(for: CGSize.self) {
        $0.size
      } action: { [weak panel] size in
        guard let panel, size.width > 0, size.height > 0 else { return }
        let x = min(max(frame.minX + 6, anchor.midX - size.width / 2), frame.maxX - size.width - 6)
        let y = max(frame.minY, anchor.minY - size.height - 5)
        panel.setFrame(NSRect(origin: NSPoint(x: x, y: y), size: size).integral, display: true)
      }
    let host = NSHostingView(rootView: content)
    panel.contentView = host
    panel.setContentSize(host.fittingSize)
    panel.makeKeyAndOrderFront(nil)
    outsideClick = NSEvent.addGlobalMonitorForEvents(
      matching: [.leftMouseDown, .rightMouseDown, .otherMouseDown]
    ) { [weak panel] _ in panel?.close() }
  }

  func windowWillClose(_ notification: Notification) {
    if let outsideClick { NSEvent.removeMonitor(outsideClick) }
    outsideClick = nil
    panel = nil
  }
}
