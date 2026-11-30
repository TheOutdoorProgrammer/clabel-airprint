import SwiftUI
import UIKit

final class ShareViewController: UIViewController, UIPrintInteractionControllerDelegate {
    private var selectedPageSize = CGSize.zero

    override func viewDidLoad() {
        super.viewDidLoad()
        let items = extensionContext?.inputItems.compactMap { $0 as? NSExtensionItem } ?? []
        let preview = LabelPreview(
            items: items,
            onCancel: { [weak self] in
                self?.extensionContext?.completeRequest(returningItems: [])
            },
            onPrint: { [weak self] pdf, stock, completion in
                self?.presentPrintDialog(pdf: pdf, stock: stock, completion: completion)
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

    private func presentPrintDialog(
        pdf: Data,
        stock: LabelStock,
        completion: @escaping (PrintOutcome) -> Void
    ) {
        guard UIPrintInteractionController.isPrintingAvailable, UIPrintInteractionController.canPrint(pdf) else {
            completion(.unavailable)
            return
        }

        selectedPageSize = stock.pageBounds.size
        let printInfo = UIPrintInfo(dictionary: nil)
        printInfo.jobName = "Inventory label"
        printInfo.outputType = .grayscale
        printInfo.duplex = .none
        printInfo.orientation = selectedPageSize.width > selectedPageSize.height ? .landscape : .portrait

        let controller = UIPrintInteractionController.shared
        controller.delegate = self
        controller.printInfo = printInfo
        controller.printingItem = pdf
        controller.showsPaperSelectionForLoadedPapers = true
        controller.showsPaperOrientation = false
        let finished: UIPrintInteractionController.CompletionHandler = { [weak self] controller, completed, error in
            self?.releasePrintJob(controller)
            if error != nil {
                completion(.failed)
            } else if completed {
                completion(.submitted)
                self?.extensionContext?.completeRequest(returningItems: [])
            } else {
                completion(.cancelled)
            }
        }
        // The anchor gives PrintKit the extension's hosted window scene.
        let anchor = CGRect(x: view.bounds.midX, y: view.bounds.maxY - 30, width: 1, height: 1)
        let presented = controller.present(from: anchor, in: view, animated: true, completionHandler: finished)
        if !presented {
            releasePrintJob(controller)
            completion(.unavailable)
        }
    }

    private func releasePrintJob(_ controller: UIPrintInteractionController) {
        controller.printingItem = nil
        controller.printInfo = nil
        controller.delegate = nil
    }

    func printInteractionControllerParentViewController(
        _ printInteractionController: UIPrintInteractionController
    ) -> UIViewController? {
        self
    }

    func printInteractionController(
        _ printInteractionController: UIPrintInteractionController,
        choosePaper paperList: [UIPrintPaper]
    ) -> UIPrintPaper {
        UIPrintPaper.bestPaper(forPageSize: selectedPageSize, withPapersFrom: paperList)
    }
}
