import UIKit

enum PrintOutcome {
    case submitted
    case cancelled
    case unavailable
    case failed
}

@MainActor
final class LabelPrintPresenter: NSObject, UIPrintInteractionControllerDelegate {
    weak var parent: UIViewController?
    private var selectedPageSize = CGSize.zero

    func present(pdf: Data, stock: LabelStock, jobName: String, completion: @escaping (PrintOutcome) -> Void) {
        guard let view = parent?.viewIfLoaded, view.window != nil,
              UIPrintInteractionController.isPrintingAvailable, UIPrintInteractionController.canPrint(pdf) else {
            completion(.unavailable)
            return
        }
        let controller = UIPrintInteractionController.shared
        guard controller.delegate == nil else {
            completion(.unavailable)
            return
        }

        selectedPageSize = stock.pageBounds.size
        let info = UIPrintInfo(dictionary: nil)
        info.jobName = jobName
        info.outputType = .grayscale
        info.duplex = .none
        info.orientation = selectedPageSize.width > selectedPageSize.height ? .landscape : .portrait
        controller.delegate = self
        controller.printInfo = info
        controller.printingItem = pdf
        controller.showsPaperSelectionForLoadedPapers = true
        controller.showsPaperOrientation = false

        // An explicit anchor gives PrintKit the extension's hosted window scene.
        let anchor = CGRect(x: view.bounds.midX, y: view.bounds.maxY - 30, width: 1, height: 1)
        let presented = controller.present(from: anchor, in: view, animated: true) { controller, completed, error in
            self.releasePrintJob(controller)
            completion(error != nil ? .failed : (completed ? .submitted : .cancelled))
        }
        if !presented, controller.delegate === self {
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
        parent
    }

    func printInteractionController(
        _ printInteractionController: UIPrintInteractionController,
        choosePaper paperList: [UIPrintPaper]
    ) -> UIPrintPaper {
        UIPrintPaper.bestPaper(forPageSize: selectedPageSize, withPapersFrom: paperList)
    }
}
