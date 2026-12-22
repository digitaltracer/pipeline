import PipelineKit
import SwiftUI
import UIKit
import UniformTypeIdentifiers

/// The share sheet's entry point: collects what was shared and hosts the panel.
final class ShareViewController: UIViewController {
    private var model: SharePanelModel?

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .clear

        let queue = SharedJobQueue.shared
        let settings = queue.flatMap(SharePanelSettings.load(from:))
        settings?.applyToExtensionDefaults()
        switch settings?.appearanceMode {
        case AppearanceMode.light.rawValue: overrideUserInterfaceStyle = .light
        case AppearanceMode.dark.rawValue: overrideUserInterfaceStyle = .dark
        default: break
        }

        var storeURL = SharedContainer.resolvedStoreURL()
        var apiKeys: (AIProvider) -> [String] = { (try? KeychainService.shared.getAPIKeys(for: $0)) ?? [] }
        #if DEBUG && targetEnvironment(simulator)
        if let tour = SharePanelTour.current {
            CannedAI.install()
            storeURL = tour.storeURL
            apiKeys = { _ in [tour.apiKey] }
        }
        #endif

        let model = SharePanelModel(queue: queue, storeURL: storeURL, apiKeys: apiKeys)
        self.model = model
        host(SharePanelView(model: model) { [weak self] in self?.close() })
        Task { model.start(with: await sharedJob()) }
    }

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        clearSheetBackground()
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        clearSheetBackground()
    }

    /// iOS gives an extension a full-height sheet and no say in its size. With its background cleared, the app the user
    /// came from stays visible above the panel; if a later iOS ignores this, the panel sits on a plain sheet.
    private func clearSheetBackground() {
        var ancestor = view.superview
        while let current = ancestor {
            if current.backgroundColor != nil { current.backgroundColor = .clear }
            ancestor = current.superview
        }
    }

    override func viewDidDisappear(_ animated: Bool) {
        super.viewDidDisappear(animated)
        model?.close()
    }

    private func close() {
        model?.close()
        extensionContext?.completeRequest(returningItems: nil)
    }

    private func host(_ panel: some View) {
        let host = UIHostingController(rootView: panel)
        host.view.backgroundColor = .clear
        addChild(host)
        host.view.frame = view.bounds
        host.view.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        view.addSubview(host.view)
        host.didMove(toParent: self)
    }

    // MARK: - What was shared

    private func sharedJob() async -> SharedJobCapture? {
        var link: URL?
        var text: String?
        for item in (extensionContext?.inputItems ?? []).compactMap({ $0 as? NSExtensionItem }) {
            for provider in item.attachments ?? [] {
                if let page = await safariPage(from: provider) {
                    link = link ?? page.link
                    text = text ?? page.text
                } else if provider.hasItemConformingToTypeIdentifier(UTType.url.identifier) {
                    let url = try? await provider.loadItem(forTypeIdentifier: UTType.url.identifier) as? URL
                    link = link ?? url
                } else if provider.hasItemConformingToTypeIdentifier(UTType.plainText.identifier) {
                    let string = try? await provider.loadItem(forTypeIdentifier: UTType.plainText.identifier) as? String
                    text = text ?? string
                }
            }
            // The message that goes with a link, such as LinkedIn's "Check out this job at Acme".
            text = text ?? item.attributedContentText?.string
        }
        return SharedJobCapture.make(link: link, text: text)
    }

    private func safariPage(from provider: NSItemProvider) async -> (link: URL?, text: String?)? {
        let type = UTType.propertyList.identifier
        guard provider.hasItemConformingToTypeIdentifier(type),
              let list = try? await provider.loadItem(forTypeIdentifier: type) as? NSDictionary,
              let page = list[NSExtensionJavaScriptPreprocessingResultsKey] as? NSDictionary else { return nil }
        return ((page["url"] as? String).flatMap(URL.init(string:)), page["text"] as? String)
    }
}
