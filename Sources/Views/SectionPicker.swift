import SwiftUI

/// Keep the native segments within the panel inset even after a selection change.
struct SectionPicker: NSViewRepresentable {
  private static let tabs = SectionTab.allCases.filter { $0 != .home }
  @Binding var selection: SectionTab

  func makeCoordinator() -> Coordinator { Coordinator($selection) }

  func makeNSView(context: Context) -> NSSegmentedControl {
    let control = Self.makeControl()
    control.target = context.coordinator
    control.action = #selector(Coordinator.selectSection(_:))
    return control
  }

  static func makeControl() -> NSSegmentedControl {
    let control = NSSegmentedControl(
      labels: SectionPicker.tabs.map(\.rawValue), trackingMode: .selectOne,
      target: nil, action: nil)
    control.segmentDistribution = .fillProportionally
    control.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
    control.setAccessibilityLabel("View")
    return control
  }

  func sizeThatFits(
    _ proposal: ProposedViewSize, nsView: NSSegmentedControl, context: Context
  ) -> CGSize? {
    guard let width = proposal.width, width.isFinite else { return nil }
    return CGSize(width: width, height: nsView.intrinsicContentSize.height)
  }

  func updateNSView(_ control: NSSegmentedControl, context: Context) {
    context.coordinator.selection = $selection
    control.selectedSegment = SectionPicker.tabs.firstIndex(of: selection) ?? -1
  }

  @MainActor final class Coordinator: NSObject {
    var selection: Binding<SectionTab>
    init(_ selection: Binding<SectionTab>) { self.selection = selection }

    @objc func selectSection(_ sender: NSSegmentedControl) {
      let index = sender.selectedSegment
      guard SectionPicker.tabs.indices.contains(index) else { return }
      selection.wrappedValue = SectionPicker.tabs[index]
    }
  }
}
