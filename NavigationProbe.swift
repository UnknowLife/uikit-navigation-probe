import Darwin
import UIKit

private let labels = ["One", "Two", "Three", "Four"]
private let symbols = ["circle", "square", "triangle", "diamond"]
private let probeActionID = "uikit-probe-plus"

@main
final class AppDelegate: UIResponder, UIApplicationDelegate {
    func application(_ application: UIApplication,
                     configurationForConnecting session: UISceneSession,
                     options: UIScene.ConnectionOptions) -> UISceneConfiguration {
        let config = UISceneConfiguration(name: nil, sessionRole: session.role)
        config.delegateClass = SceneDelegate.self
        return config
    }
}

// Test fixture only: records public model and presentation geometry; never changes the tab.
private final class PressGeometryProbeWindow: UIWindow {
    private var displayLink: CADisplayLink?
    private var origin: CFTimeInterval = 0
    private var ends: CFTimeInterval = 0
    private var snapshots: [String] = []
    private var sampleIndex = 0

    override func sendEvent(_ event: UIEvent) {
        if event.type == .touches,
           let controller = rootViewController as? UITabBarController,
           let tab = controller.tab(forIdentifier: probeActionID),
           let frame = tab.frame(in: self),
           !frame.isNull, !frame.isEmpty {
            if event.allTouches?.contains(where: {
                $0.phase == .began && frame.contains($0.location(in: self))
            }) == true {
                finish()
                origin = CACurrentMediaTime()
                ends = origin + 2.5
                sampleIndex = 0
                let anchored = ProcessInfo.processInfo.arguments.contains("--anchored")
                snapshots = ["MODE=\(anchored ? "circle" : "system") anchor=\(frame)"]
                sample()
                let link = CADisplayLink(target: self, selector: #selector(sample))
                displayLink = link
                link.add(to: .main, forMode: .common)
            }
            if displayLink != nil, event.allTouches?.contains(where: {
                $0.phase == .ended || $0.phase == .cancelled
            }) == true {
                snapshots.append("LIFT \(CACurrentMediaTime() - origin)")
                ends = min(ends, CACurrentMediaTime() + 0.35)
            }
        }
        super.sendEvent(event)
    }

    @objc private func sample() {
        let now = CACurrentMediaTime()
        guard now < ends, let controller = rootViewController as? UITabBarController,
              let root = controller.viewIfLoaded,
              let tab = controller.tab(forIdentifier: probeActionID),
              let anchor = tab.frame(in: root),
              !anchor.isEmpty, !anchor.isNull else {
            finish()
            return
        }
        sampleIndex += 1
        let cx = anchor.midX, cy = anchor.midY
        var entries: [String] = []
        func report(_ layer: CALayer, path: String, depth: Int) {
            guard depth < 22, !layer.isHidden else { return }
            let model = layer.convert(layer.bounds, to: root.layer)
            let presentation = layer.presentation().flatMap { visible in
                root.layer.presentation().map { visible.convert(visible.bounds, to: $0) }
            } ?? model
            if (model.contains(CGPoint(x: cx, y: cy)) || presentation.contains(CGPoint(x: cx, y: cy))),
               model.width > anchor.width * 0.6, model.width < anchor.width * 1.6,
               model.height > anchor.height * 0.6, model.height < anchor.height * 1.6 {
                entries.append(String(format: "%@ M %.1f %.1f %.1f %.1f P %.1f %.1f %.1f %.1f radius %.1f opacity %.2f",
                    path, model.minX, model.minY, model.width, model.height,
                    presentation.minX, presentation.minY, presentation.width, presentation.height,
                    layer.cornerRadius, layer.opacity))
            }
            for (i, child) in (layer.sublayers ?? []).enumerated() {
                report(child, path: "\(path).\(i)", depth: depth + 1)
            }
        }
        report(root.layer, path: "root", depth: 0)
        if sampleIndex <= 2 || sampleIndex.isMultiple(of: 3) {
            snapshots.append("S \(now - origin) anchor=\(anchor.width)×\(anchor.height) " + entries.joined(separator: " | "))
        }
    }

    private func finish() {
        displayLink?.invalidate()
        displayLink = nil
        guard !snapshots.isEmpty else { return }
        let url = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("press-geometry.log")
        let bytes = Data((snapshots.joined(separator: "\n") + "\nEND\n").utf8)
        snapshots.removeAll()
        do {
            if !FileManager.default.fileExists(atPath: url.path) { try bytes.write(to: url) }
            else {
                let file = try FileHandle(forWritingTo: url)
                defer { try? file.close() }
                try file.seekToEnd()
                try file.write(contentsOf: bytes)
            }
        } catch { print("PRESS_TRACE_ERROR \(error.localizedDescription)") }
    }
}

final class SceneDelegate: UIResponder, UIWindowSceneDelegate {
    var window: UIWindow?

    func scene(_ scene: UIScene, willConnectTo session: UISceneSession,
               options: UIScene.ConnectionOptions) {
        guard let scene = scene as? UIWindowScene else { return }
        let window = PressGeometryProbeWindow(windowScene: scene)
        let arguments = ProcessInfo.processInfo.arguments
        let controller = ReferenceController(recolorProminent: arguments.contains("--anchored"))
        print("UIKIT_SETUP loadedAfterInit=\(controller.isViewLoaded) recolorRequested=\(controller.recolorProminent)")
        fflush(nil)
        window.rootViewController = controller
        self.window = window
        window.makeKeyAndVisible()
    }
}

@MainActor
private func showPlus(from controller: UIViewController, onClose: (() -> Void)? = nil) {
    print("UIKIT_PROBE action=plus")
    let sheet = UIAlertController(title: "Add", message: nil, preferredStyle: .alert)
    if ProcessInfo.processInfo.arguments.contains("--interaction-check") {
        sheet.addTextField { field in
            field.placeholder = "Probe text"
            field.autocorrectionType = .no
        }
    }
    sheet.addAction(UIAlertAction(title: "Close", style: .cancel) { _ in onClose?() })
    controller.present(sheet, animated: true)
}

@MainActor
private func makeTabs() -> [UITab] {
    zip(labels, symbols).enumerated().map { index, item in
        let (title, symbol) = item
        return UITab(title: title, image: UIImage(systemName: symbol), identifier: "tab-\(index)") { _ in
            ProbeSceneController(title: title)
        }
    }
}

@MainActor
private func captureMarker() -> UIColor? {
    let args = ProcessInfo.processInfo.arguments
    guard args.contains("--mark-capture") else { return nil }
    let rgb: (CGFloat, CGFloat, CGFloat)
    if args.contains("--render-compare") { rgb = (0.12, 0.76, 0.36) }
    else if args.contains("--diagnostic-scene") { rgb = (0.12, 0.76, 0.36) }
    else if args.contains("--diagnostic-paint") { rgb = (0.86, 0.22, 0.12) }
    else if args.contains("--anchored") { rgb = (0.68, 0.15, 0.82) }
    else { rgb = (0.12, 0.56, 0.86) }
    return UIColor(red: rgb.0, green: rgb.1, blue: rgb.2, alpha: 1)
}

private final class ProbeSceneController: UIViewController {
    let scroll = UIScrollView()
    private(set) var markerLabel: UILabel?
    private(set) var sampleLabel: UILabel?

    init(title: String) {
        super.init(nibName: nil, bundle: nil)
        self.title = title
    }

    required init?(coder: NSCoder) { return nil }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .systemBackground
        scroll.translatesAutoresizingMaskIntoConstraints = false
        scroll.accessibilityIdentifier = "uikit-probe-scene"
        view.addSubview(scroll)
        setContentScrollView(scroll, for: .bottom)

        let rows = UIStackView()
        rows.translatesAutoresizingMaskIntoConstraints = false
        rows.axis = .vertical
        rows.spacing = UIStackView.spacingUseSystem
        for index in 1...35 {
            let label = UILabel()
            label.font = .preferredFont(forTextStyle: .body)
            label.adjustsFontForContentSizeCategory = true
            label.numberOfLines = 0
            label.text = "\(title ?? "") • Row \(index)"
            label.backgroundColor = index.isMultiple(of: 2) ? .systemGray5 : .systemBackground
            if index == 2, let marker = captureMarker() {
                label.backgroundColor = marker
                markerLabel = label
            }
            if index == 4 {
                sampleLabel = label
            }
            rows.addArrangedSubview(label)
        }
        scroll.addSubview(rows)
        NSLayoutConstraint.activate([
            scroll.topAnchor.constraint(equalTo: view.topAnchor),
            scroll.bottomAnchor.constraint(equalTo: view.bottomAnchor),
            scroll.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            scroll.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            rows.topAnchor.constraint(equalTo: scroll.contentLayoutGuide.topAnchor),
            rows.bottomAnchor.constraint(equalTo: scroll.contentLayoutGuide.bottomAnchor),
            rows.leadingAnchor.constraint(equalTo: scroll.contentLayoutGuide.leadingAnchor),
            rows.trailingAnchor.constraint(equalTo: scroll.contentLayoutGuide.trailingAnchor),
            rows.widthAnchor.constraint(equalTo: scroll.frameLayoutGuide.widthAnchor),
        ])
    }
}

private final class ReferenceController: UITabBarController, UITabBarControllerDelegate {
    let recolorProminent: Bool

    init(recolorProminent: Bool) {
        // UIKit can load the tab controller's view from its initializer.
        self.recolorProminent = recolorProminent
        super.init(nibName: nil, bundle: nil)
    }

    required init?(coder: NSCoder) { return nil }
    private let compareRendering = ProcessInfo.processInfo.arguments.contains("--render-compare")
    private let traceLegacy = ProcessInfo.processInfo.arguments.contains("--trace-legacy")
    private var lastMetrics: String?
    private var createTab: UITab?
    private let tintView = UIView()
    private let tintGlyph = UIImageView()
    private var canShowTint = false
    private var lastTrace: String?
    // Isolated diagnostic only. This mode cannot pass acceptance.
    private let paintInScene = ProcessInfo.processInfo.arguments.contains("--diagnostic-scene")
    private var paintOnly: Bool {
        paintInScene || ProcessInfo.processInfo.arguments.contains("--diagnostic-paint")
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        let scenes = makeTabs()
        let create = UITab(title: "", image: UIImage(systemName: "plus"), identifier: probeActionID) { _ in
            UIViewController()
        }
        create.accessibilityLabel = "Add"
        createTab = create
        tabs = scenes + [create]
        prominentTabIdentifier = probeActionID
        tabBarMinimizeBehavior = .never
        delegate = self
        selectedTab = scenes[1]
        print("UIKIT_SETUP viewDidLoad recolor=\(recolorProminent) compare=\(compareRendering)")
        fflush(nil)
        if recolorProminent {
            // Keep the system selection capsule. Only the selected tab’s icon and title use this tint.
            tabBar.tintColor = UIColor { $0.userInterfaceStyle == .dark ? .white : .black }
            // Paint only. The real system tab still handles focus, touch and selection.
            tintView.isUserInteractionEnabled = false
            tintView.accessibilityElementsHidden = true
            tintView.backgroundColor = UIColor { $0.userInterfaceStyle == .dark ? .white : .black }
            tintView.isOpaque = false
            tintView.clipsToBounds = true
            tintView.isHidden = true
            tintGlyph.image = UIImage(systemName: "plus", withConfiguration:
                UIImage.SymbolConfiguration(pointSize: 23, weight: .medium))?.withRenderingMode(.alwaysTemplate)
            tintGlyph.tintColor = UIColor { $0.userInterfaceStyle == .dark ? .black : .white }
            tintGlyph.contentMode = .center
            tintGlyph.isUserInteractionEnabled = false
            tintView.addSubview(tintGlyph)
        }
    }


    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        canShowTint = true
        recordGeometryAndAppearance()
        DispatchQueue.main.async { [weak self] in
            guard let self, self.viewIfLoaded?.window != nil else { return }
            self.view.layoutIfNeeded()
            self.recordGeometryAndAppearance()
            if self.compareRendering || self.traceLegacy {
                self.captureRenderingEvidence()
            } else {
                print("UIKIT_CAPTURE_READY")
            }
        }
    }

    override func viewWillDisappear(_ animated: Bool) {
        canShowTint = false
        tintView.removeFromSuperview()
        super.viewWillDisappear(animated)
    }

    func tabBarController(_ tabBarController: UITabBarController, shouldSelectTab tab: UITab) -> Bool {
        guard tab.identifier == probeActionID else {
            print("UIKIT_PROBE mode=reference action=select tab=\(tab.identifier)")
            return true
        }
        if recolorProminent {
            canShowTint = false
            tintView.removeFromSuperview()
        }
        showPlus(from: self) { [weak self] in
            self?.canShowTint = true
            self?.recordGeometryAndAppearance()
        }
        return false
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        recordGeometryAndAppearance()
    }

    // Experimental fixture: try inheriting UIKit's original animation rather than
    // synthesizing scale or intercepting the touch. No private class names or keys.
    private func coAnimatedHost(for hit: UIView?, anchor: CGRect, root: UIView) -> UIView? {
        guard let hit, hit.isDescendant(of: root) else { return nil }
        func matches(_ layer: CALayer) -> Bool {
            let frame = layer.convert(layer.bounds, to: root.layer)
            return abs(frame.minX - anchor.minX) <= 0.5 &&
                   abs(frame.minY - anchor.minY) <= 0.5 &&
                   abs(frame.width - anchor.width) <= 0.5 &&
                   abs(frame.height - anchor.height) <= 0.5
        }
        var outer: CALayer?
        var next: CALayer? = hit.layer
        while let layer = next, layer !== root.layer {
            if matches(layer) { outer = layer }
            next = layer.superlayer
        }
        let matchesAtBoundary = (outer?.sublayers ?? []).filter { matches($0) }
        guard matchesAtBoundary.count == 1,
              let owner = matchesAtBoundary.first?.delegate as? UIView,
              owner.layer === matchesAtBoundary.first,
              owner.isDescendant(of: root) else {
            print("PRESS_HOST_UNAVAILABLE count=\(matchesAtBoundary.count) outer=\(outer != nil)")
            return nil
        }
        print("PRESS_HOST_RESOLVED")
        return (owner as? UIVisualEffectView)?.contentView ?? owner
    }

    private func recordGeometryAndAppearance() {
        guard let scene = selectedViewController?.viewIfLoaded, let window = view.window else { return }
        // UITab exposes its public popover source geometry, including the native prominent item.
        let source = createTab?.frame(in: view)
        var painted = false
        var hitPreserved = false
        if recolorProminent {
            let validAnchor = source.map {
                !$0.isEmpty && !$0.isNull && !$0.isInfinite &&
                    view.bounds.contains($0) && abs($0.width - $0.height) <= 1
            } ?? false
            let modalPresented = presentedViewController != nil
            let lifecycleReady = canShowTint && !tabBar.isHidden && !isBeingDismissed && !modalPresented
            var frameInWindow = CGRect.null
            var hitBefore = false
            var hitAfter = false
            var sameHit = false
            var attached = false
            if (lifecycleReady || paintOnly), validAnchor, let source {
                let anchor = view.convert(source, to: window)
                // Diagnostic control only: same layer, same size and same window,
                // away from the tab bar. This never changes the native geometry.
                let frame = paintInScene
                    ? CGRect(x: window.bounds.midX - anchor.width / 2,
                             y: window.bounds.midY - anchor.height / 2,
                             width: anchor.width, height: anchor.height)
                    : anchor
                let center = CGPoint(x: frame.midX, y: frame.midY)
                let originalHit = window.hitTest(center, with: nil)
                frameInWindow = frame
                hitBefore = originalHit != nil
                // Keep the original bounds in window coordinates; only move the rendering host.
                let matchedHost = ProcessInfo.processInfo.arguments.contains("--interaction-check")
                    ? coAnimatedHost(for: originalHit, anchor: source, root: view)
                    : nil
                let host: UIView = matchedHost ?? view
                tintView.frame = window.convert(frame, to: host)
                tintView.layer.cornerRadius = tintView.bounds.width / 2
                tintGlyph.frame = tintView.bounds
                if tintView.superview !== host { host.addSubview(tintView) }
                if host.subviews.last !== tintView { host.bringSubviewToFront(tintView) }
                tintView.isHidden = false
                let finalHit = window.hitTest(center, with: nil)
                hitAfter = finalHit != nil
                sameHit = originalHit === finalHit
                hitPreserved = hitBefore && sameHit
                attached = tintView.window === window && host.subviews.last === tintView
                let visibleCandidate = window.bounds.contains(frame) && attached
                // Keep the original strict gate. Only the diagnostic capture can show
                // paint independently, and its painted flag stays false by design.
                painted = !paintOnly && hitPreserved && visibleCandidate
                tintView.isHidden = !(visibleCandidate && (paintOnly || painted))
            } else {
                tintView.isHidden = true
            }
            let trace = "forced=\(paintOnly) appeared=\(canShowTint) tabBarHidden=\(tabBar.isHidden) dismissing=\(isBeingDismissed) modal=\(modalPresented) validAnchor=\(validAnchor) frame=\(frameInWindow) hitBefore=\(hitBefore) hitAfter=\(hitAfter) sameHit=\(sameHit) attached=\(attached) hidden=\(tintView.isHidden)"
            if trace != lastTrace {
                print("UIKIT_DIAGNOSTIC \(trace)")
                lastTrace = trace
            }
        }
        let mode = compareRendering ? "render-compare" : recolorProminent ? (paintInScene ? "diagnostic-scene" : (paintOnly ? "diagnostic-paint" : "anchored")) : "reference"
        let anchorInWindow = source.map { view.convert($0, to: window) }
        let info = "mode=\(mode) window=\(window.bounds) scene=\(scene.convert(scene.bounds, to: window)) sceneSafe=\(scene.safeAreaInsets) bar=\(tabBar.convert(tabBar.bounds, to: window)) source=\(String(describing: anchorInWindow)) painted=\(painted) hitPreserved=\(hitPreserved)"
        if lastMetrics != info {
            print("UIKIT_PROBE \(info)")
            if let selectedTab {
                print("UIKIT_SELECTED_FRAME \(selectedTab.frame(in: window))")
                fflush(nil)
            }
            lastMetrics = info
        }
    }


    // Diagnostics only: paired samples in the exact same simulator frame.
    private func captureRenderingEvidence() {
        guard let window = view.window, let scene = selectedViewController as? ProbeSceneController,
              let marker = scene.markerLabel else { return }
        let rootBounds = window.bounds
        var samples: [(String, UIView)] = [("marker", marker)]
        if compareRendering, let label = scene.sampleLabel, let anchor = createTab?.frame(in: window),
           !anchor.isEmpty, rootBounds.contains(anchor) {
            func sampleCircle() -> UIView {
                let circle = UIView(frame: CGRect(origin: .zero, size: anchor.size))
                circle.backgroundColor = .black
                circle.isUserInteractionEnabled = false
                circle.accessibilityElementsHidden = true
                circle.clipsToBounds = true
                circle.layer.cornerRadius = anchor.width / 2
                let glyph = UIImageView(image: UIImage(systemName: "plus", withConfiguration:
                    UIImage.SymbolConfiguration(pointSize: 23, weight: .medium))?.withRenderingMode(.alwaysTemplate))
                glyph.tintColor = .white
                glyph.contentMode = .center
                glyph.frame = circle.bounds
                circle.addSubview(glyph)
                return circle
            }
            func place(_ id: String, on parent: UIView, at windowRect: CGRect) {
                let circle = sampleCircle()
                circle.frame = window.convert(windowRect, to: parent)
                parent.addSubview(circle)
                samples.append((id, circle))
            }
            label.backgroundColor = .black
            label.textColor = .white
            samples.append(("A", label))
            var sceneRect = CGRect(origin: .zero, size: anchor.size)
            sceneRect.origin.x = rootBounds.midX - anchor.width / 2
            sceneRect.origin.y = rootBounds.height * 0.33
            place("B", on: scene.scroll, at: sceneRect)
            sceneRect.origin.y = rootBounds.height * 0.57
            place("C", on: view, at: sceneRect)
            place("D", on: view, at: anchor)
        } else if traceLegacy {
            samples.append(("legacy", tintView))
            samples.append(("legacy-glyph", tintGlyph))
        }
        let targets = samples
        func trace(_ phase: String) {
            print("UIKIT_SAMPLE_WINDOW \(phase) \(window.bounds) scale=\(window.traitCollection.displayScale)")
            for (id, sample) in targets {
                let rect = sample.convert(sample.bounds, to: window)
                print("UIKIT_SAMPLE \(phase) \(id) \(rect)")
                var ancestor: UIView? = sample
                while let item = ancestor {
                    let layer = item.layer
                    let shown = layer.presentation()
                    let childIndex = item.superview?.subviews.firstIndex(where: { $0 === item }) ?? -1
                    let layerIndex = layer.superlayer?.sublayers?.firstIndex(where: { $0 === layer }) ?? -1
                    let bg = layer.backgroundColor.map { String(describing: $0.components) } ?? "nil"
                    let pbg = shown?.backgroundColor.map { String(describing: $0.components) } ?? "nil"
                    print("UIKIT_LAYER \(phase) \(id) \(type(of: item)) inWindow=\(item.window === window) viewIndex=\(childIndex) layerIndex=\(layerIndex) frame=\(item.frame) bounds=\(item.bounds) transform=\(item.transform) layerTransform=\(layer.transform) alpha=\(item.alpha) hidden=\(item.isHidden) clipping=\(item.clipsToBounds)/\(layer.masksToBounds) z=\(layer.zPosition) modelOpacity=\(layer.opacity) modelBackground=\(bg) animations=\(layer.animationKeys() ?? []) presentationFrame=\(String(describing: shown?.frame)) presentationOpacity=\(String(describing: shown?.opacity)) presentationHidden=\(String(describing: shown?.isHidden)) presentationBackground=\(pbg)")
                    ancestor = item.superview
                }
            }
            fflush(nil)
        }
        trace("installed")
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) {
            trace("settled")
            let format = UIGraphicsImageRendererFormat()
            format.scale = window.traitCollection.displayScale
            format.opaque = true
            var complete = false
            let snapshot = UIGraphicsImageRenderer(size: rootBounds.size, format: format).image { _ in
                complete = window.drawHierarchy(in: rootBounds, afterScreenUpdates: true)
            }
            if complete, let documents = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first {
                do {
                    try snapshot.pngData()?.write(to: documents.appendingPathComponent("hierarchy.png"), options: .atomic)
                } catch {
                    print("UIKIT_HIERARCHY_ERROR \(error)")
                }
            }
            print("UIKIT_HIERARCHY_COMPLETE \(complete)")
            print("UIKIT_SAMPLE_READY")
            fflush(nil)
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.0) { trace("screenshot-window") }
        }
    }

}
