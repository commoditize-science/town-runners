import SwiftUI

struct UsageView: View {
  let usage: Usage?
  var body: some View {
    VStack(alignment: .trailing, spacing: 3) {
      Text("RAM " + (usage?.ramText ?? "—"))
      Text("CPU " + (usage?.cpuText ?? "—")).foregroundStyle(.secondary)
    }
    .font(.caption.monospacedDigit())
    .fixedSize()
    .frame(width: 88, alignment: .trailing)
    .help("Estimated memory in use. 100% CPU means one full core.")
  }
}
