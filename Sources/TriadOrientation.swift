import SwiftUI
import UIKit

/// Scene-scoped rotation. A request is made only after UIKit attaches the probe to
/// the actual window, and after all relevant controllers invalidate cached masks.
@MainActor final class TriadOrientationState: ObservableObject {
    static let shared = TriadOrientationState()
    @Published private(set) var failure: String?
    private var desired: UIInterfaceOrientationMask = .portrait
    private weak var attachedWindow: UIWindow?
    private var work: Task<Void, Never>?
    private var revision = UUID()

    func request(_ mask: UIInterfaceOrientationMask, window: UIWindow? = nil) {
        if let window { attachedWindow = window }
        desired = mask
        PocketOrientationDelegate.allowed = mask
        revision = UUID(); let token = revision
        work?.cancel()
        failure = nil
        work = Task { @MainActor [weak self] in
            guard let self else { return }
            // A bounded foreground retry covers window attachment and a sheet's
            // final dismissal transaction; it never continues in the background.
            let delays: [UInt64] = [0, 180_000_000, 400_000_000, 800_000_000]
            for delay in delays {
                if delay > 0 { try? await Task.sleep(nanoseconds: delay) }
                guard !Task.isCancelled, self.revision == token,
                      UIApplication.shared.applicationState != .background else { return }
                guard let window = self.windowForRequest(), let scene = window.windowScene,
                      scene.activationState == .foregroundActive else { continue }
                self.invalidateControllers(in: window)
                if self.matches(scene.interfaceOrientation, mask: mask) { self.failure = nil; self.work = nil; return }
                if #available(iOS 16.0, *) {
                    scene.requestGeometryUpdate(.iOS(interfaceOrientations: mask)) { [weak self] error in
                        Task { @MainActor in
                            guard let self, self.revision == token else { return }
                            self.failure = "屏幕方向切换暂未完成，点此重试。"
                            // Only a local UIKit domain/code is logged, never user data.
                            let ns = error as NSError
                            LaunchGuard.mark("方向请求失败：" + ns.domain + " / " + String(ns.code))
                        }
                    }
                } else {
                    UIViewController.attemptRotationToDeviceOrientation()
                }
            }
            try? await Task.sleep(nanoseconds: 220_000_000)
            guard !Task.isCancelled, self.revision == token else { return }
            if let scene = self.windowForRequest()?.windowScene,
               self.matches(scene.interfaceOrientation, mask: mask) { self.failure = nil }
            else { self.failure = mask == .portrait ? "竖屏恢复暂未完成。" : "横屏切换暂未完成，点此重试。" }
            self.work = nil
        }
    }

    func attached(to window: UIWindow) {
        attachedWindow = window
        request(desired, window: window)
    }

    func retry() { request(desired) }

    private func windowForRequest() -> UIWindow? {
        if let window = attachedWindow, !window.isHidden, window.windowScene != nil { return window }
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
            .filter { $0.activationState == .foregroundActive }
        return scenes.flatMap(\.windows).first(where: { $0.isKeyWindow })
    }

    private func matches(_ orientation: UIInterfaceOrientation, mask: UIInterfaceOrientationMask) -> Bool {
        switch orientation {
        case .portrait: return mask.contains(.portrait)
        case .portraitUpsideDown: return mask.contains(.portraitUpsideDown)
        case .landscapeLeft: return mask.contains(.landscapeLeft)
        case .landscapeRight: return mask.contains(.landscapeRight)
        default: return false
        }
    }

    private func invalidateControllers(in window: UIWindow) {
        guard #available(iOS 16.0, *) else { return }
        var seen = Set<ObjectIdentifier>()
        func update(_ controller: UIViewController) {
            guard seen.insert(ObjectIdentifier(controller)).inserted else { return }
            controller.setNeedsUpdateOfSupportedInterfaceOrientations()
            for child in controller.children { update(child) }
            if let presented = controller.presentedViewController { update(presented) }
        }
        if let root = window.rootViewController { update(root) }
    }
}

@MainActor enum TriadOrientation {
    static func request(_ mask: UIInterfaceOrientationMask) { TriadOrientationState.shared.request(mask) }
}

/// A transparent UIKit attachment point, not another modal presentation.
@MainActor struct TriadOrientationAnchor: UIViewControllerRepresentable {
    func makeUIViewController(context: Context) -> Controller { Controller() }
    func updateUIViewController(_ controller: Controller, context: Context) { }
    final class Controller: UIViewController {
        private weak var observedWindow: UIWindow?
        override func loadView() { view = UIView(); view.backgroundColor = .clear; view.isUserInteractionEnabled = false }
        override func viewDidAppear(_ animated: Bool) { super.viewDidAppear(animated); updateWindow() }
        override func viewDidLayoutSubviews() { super.viewDidLayoutSubviews(); updateWindow() }
        private func updateWindow() {
            guard let window = view.window, observedWindow !== window else { return }
            observedWindow = window
            TriadOrientationState.shared.attached(to: window)
        }
    }
}
