import SwiftUI

@main
struct LabelPrintApp: App {
    var body: some Scene {
        WindowGroup {
            LabelMakerHost().ignoresSafeArea()
        }
    }
}

private struct LabelMakerHost: UIViewControllerRepresentable {
    func makeCoordinator() -> LabelPrintPresenter {
        LabelPrintPresenter()
    }

    func makeUIViewController(context: Context) -> UIHostingController<LabelMakerView> {
        let presenter = context.coordinator
        let controller = UIHostingController(rootView: LabelMakerView { pdf, stock, completion in
            presenter.present(pdf: pdf, stock: stock, jobName: "Label", completion: completion)
        })
        presenter.parent = controller
        return controller
    }

    func updateUIViewController(_ controller: UIHostingController<LabelMakerView>, context: Context) {}
}
