import SwiftUI

@main
struct LabelPrintApp: App {
    var body: some Scene {
        WindowGroup {
            NavigationStack {
                List {
                    Section {
                        VStack(alignment: .leading, spacing: 14) {
                            Image(systemName: "tag")
                                .font(.system(size: 42, weight: .semibold))
                                .foregroundStyle(Color.accentColor)
                                .accessibilityHidden(true)
                            Text("Print from Safari")
                                .font(.largeTitle.bold())
                                .accessibilityAddTraits(.isHeader)
                            Text("Open a Homebox label, then use Print Label in the Safari share sheet.")
                                .foregroundStyle(.secondary)
                        }
                        .padding(.vertical, 20)
                        .listRowBackground(Color.clear)
                    }
                    Section("In Safari") {
                        Label("Open a label in Homebox", systemImage: "safari")
                        Label("Tap Share, then Print Label", systemImage: "square.and.arrow.up")
                        Label("Choose your label stock and printer", systemImage: "printer")
                    }
                    Section {
                        Text("If Print Label is missing, swipe across the share apps and look under More.")
                            .foregroundStyle(.secondary)
                    }
                }
                .navigationTitle("Print Label")
                .navigationBarTitleDisplayMode(.inline)
            }
        }
    }
}
