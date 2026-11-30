import SwiftUI
import UIKit

final class ShareViewController: UIViewController {
    private let printPresenter = LabelPrintPresenter()

    override func viewDidLoad() {
        super.viewDidLoad()
        printPresenter.parent = self
        let items = extensionContext?.inputItems.compactMap { $0 as? NSExtensionItem } ?? []
        let preview = LabelPreview(
            items: items,
            onCancel: { [weak self] in
                self?.extensionContext?.completeRequest(returningItems: [])
            },
            onPrint: { [weak self] pdf, stock, completion in
                self?.printPresenter.present(pdf: pdf, stock: stock, jobName: "Inventory label") { outcome in
                    completion(outcome)
                    if case .submitted = outcome {
                        self?.extensionContext?.completeRequest(returningItems: [])
                    }
                }
            }
        )
        let hosting = UIHostingController(rootView: preview)
        addChild(hosting)
        view.addSubview(hosting.view)
        hosting.view.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            hosting.view.topAnchor.constraint(equalTo: view.topAnchor),
            hosting.view.bottomAnchor.constraint(equalTo: view.bottomAnchor),
            hosting.view.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            hosting.view.trailingAnchor.constraint(equalTo: view.trailingAnchor)
        ])
        hosting.didMove(toParent: self)
    }
}
