import Cocoa
import ApplicationServices

enum SnappedWindowSlot: Equatable {
    case leftHalf
    case rightHalf
    case topLeft
    case bottomLeft
    case topRight
    case bottomRight
    case maximized
}

struct SnappedWindowState {
    let slot: SnappedWindowSlot
    let displayID: CGDirectDisplayID
    let frame: CGRect
    let assignedAt: TimeInterval
    let element: AXUIElement
    let pid: pid_t
}

struct SnappedWindowGroup {
    let element: AXUIElement
    let pid: pid_t
    let windowID: CGWindowID
    let windowKey: CFHashCode
    var displayID: CGDirectDisplayID
    var slot: SnappedWindowSlot
    var frame: CGRect
}

enum SnapDividerAxis: Hashable {
    case vertical
    case horizontal
}

struct SnapDividerPairKey: Hashable {
    let displayID: CGDirectDisplayID
    let axis: SnapDividerAxis
    let leadingWindowIDs: [CGWindowID]
    let trailingWindowIDs: [CGWindowID]
}

struct SnapDividerSeam {
    let id: String
    let displayID: CGDirectDisplayID
    let axis: SnapDividerAxis
    let isUnoccluded: Bool
    var position: CGFloat
    let spanStart: CGFloat
    let spanEnd: CGFloat
    let leadingWindowIDs: [CGWindowID]
    let trailingWindowIDs: [CGWindowID]

    var pairKey: SnapDividerPairKey {
        SnapDividerPairKey(displayID: displayID,
                           axis: axis,
                           leadingWindowIDs: leadingWindowIDs.sorted(),
                           trailingWindowIDs: trailingWindowIDs.sorted())
    }

    var windowFrame: CGRect {
        let length = max(spanEnd - spanStart, 64)
        switch axis {
        case .vertical:
            return CGRect(x: position - 14,
                          y: (spanStart + spanEnd - length) / 2,
                          width: 28,
                          height: length)
        case .horizontal:
            return CGRect(x: (spanStart + spanEnd - length) / 2,
                          y: position - 14,
                          width: length,
                          height: 28)
        }
    }

    var pillFrame: CGRect {
        switch axis {
        case .vertical:
            return CGRect(x: position - 4.5,
                          y: (spanStart + spanEnd) / 2 - 26,
                          width: 9,
                          height: 52)
        case .horizontal:
            return CGRect(x: (spanStart + spanEnd) / 2 - 26,
                          y: position - 4.5,
                          width: 52,
                          height: 9)
        }
    }
}

private final class SnapDividerPanel: NSPanel {
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
}

private final class SnapDividerHandleView: NSView {
    var seam: SnapDividerSeam
    var onDragStarted: (SnapDividerSeam) -> Void
    var onDrag: (SnapDividerSeam, CGFloat, Bool) -> Void
    var onDragEnded: (SnapDividerPairKey) -> Void
    private let capsuleView = NSView()
    private let shadowView = NSView()
    private let glowView = NSView()
    private let tintView = NSView()
    private let specularView = NSView()
    private let indicatorView = NSView()
    private var visualEffectView: NSVisualEffectView?
    private var specularGradient: CAGradientLayer?
    private var trackingArea: NSTrackingArea?
    private var isHovered = false
    private var isDragging = false
    private var dragOffset: CGFloat = 0

    init(seam: SnapDividerSeam,
         onDragStarted: @escaping (SnapDividerSeam) -> Void,
         onDrag: @escaping (SnapDividerSeam, CGFloat, Bool) -> Void,
         onDragEnded: @escaping (SnapDividerPairKey) -> Void) {
        self.seam = seam
        self.onDragStarted = onDragStarted
        self.onDrag = onDrag
        self.onDragEnded = onDragEnded
        super.init(frame: CGRect(origin: .zero, size: seam.windowFrame.size))
        configurePill()
        layoutPill(animated: false)
        setAccessibilityLabel(tr("Resize snapped windows"))
        setAccessibilityRole(.slider)
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func updateTrackingAreas() {
        if let trackingArea {
            removeTrackingArea(trackingArea)
        }
        let area = NSTrackingArea(rect: mouseCaptureFrame,
                                  options: [.mouseEnteredAndExited, .mouseMoved, .activeAlways],
                                  owner: self,
                                  userInfo: nil)
        addTrackingArea(area)
        trackingArea = area
        super.updateTrackingAreas()
    }

    override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)
    }

    override func hitTest(_ point: NSPoint) -> NSView? {
        mouseCaptureFrame.contains(point) ? self : nil
    }

    private var mouseCaptureFrame: CGRect {
        switch seam.axis {
        case .vertical:
            return CGRect(x: bounds.midX - 10, y: bounds.midY - 32, width: 20, height: 64)
        case .horizontal:
            return CGRect(x: bounds.midX - 32, y: bounds.midY - 10, width: 64, height: 20)
        }
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        layoutPill(animated: false)
    }

    private func configurePill() {
        capsuleView.wantsLayer = true
        capsuleView.layer?.backgroundColor = NSColor.clear.cgColor
        addSubview(capsuleView)

        shadowView.wantsLayer = true
        shadowView.layer?.backgroundColor = NSColor.clear.cgColor
        shadowView.layer?.shadowColor = NSColor.black.withAlphaComponent(0.35).cgColor
        shadowView.layer?.shadowOpacity = 1
        shadowView.layer?.shadowRadius = 4
        shadowView.layer?.shadowOffset = CGSize(width: 0, height: 1)
        capsuleView.addSubview(shadowView)

        glowView.wantsLayer = true
        glowView.layer?.backgroundColor = NSColor.clear.cgColor
        glowView.layer?.shadowColor = NSColor.white.withAlphaComponent(0.7).cgColor
        glowView.layer?.shadowRadius = 6
        glowView.layer?.shadowOffset = .zero
        glowView.layer?.shadowOpacity = 0
        capsuleView.addSubview(glowView)
        specularView.wantsLayer = true

        let effectView = NSVisualEffectView(frame: .zero)
        effectView.material = .hudWindow
        effectView.blendingMode = .behindWindow
        effectView.state = .active
        effectView.wantsLayer = true
        effectView.layer?.cornerRadius = 5
        effectView.layer?.masksToBounds = true
        capsuleView.addSubview(effectView)
        visualEffectView = effectView

        tintView.wantsLayer = true
        tintView.layer?.masksToBounds = true
        capsuleView.addSubview(tintView)
        capsuleView.addSubview(specularView)

        indicatorView.wantsLayer = true
        indicatorView.layer?.backgroundColor = NSColor.white.withAlphaComponent(0.65).cgColor
        indicatorView.layer?.cornerRadius = 1
        capsuleView.addSubview(indicatorView)

        let gradient = CAGradientLayer()
        gradient.startPoint = CGPoint(x: 0.5, y: 1)
        gradient.endPoint = CGPoint(x: 0.5, y: 0)
        gradient.locations = [0, 1]
        gradient.colors = [
            NSColor.white.withAlphaComponent(0.72).cgColor,
            NSColor.white.withAlphaComponent(0.55).cgColor
        ]
        let stroke = CAShapeLayer()
        stroke.fillColor = NSColor.clear.cgColor
        stroke.strokeColor = NSColor.white.cgColor
        stroke.lineWidth = 1
        gradient.mask = stroke
        specularView.layer?.addSublayer(gradient)
        specularGradient = gradient
    }

    fileprivate func layoutPill(animated: Bool) {
        let width: CGFloat
        let height: CGFloat
        let borderOpacity: Float
        switch seam.axis {
        case .vertical:
            if isDragging {
                (width, height, borderOpacity) = (9, 52, 1)
            } else if isHovered {
                (width, height, borderOpacity) = (10, 48, 0.95)
            } else {
                (width, height, borderOpacity) = (8, 40, 0.85)
            }
        case .horizontal:
            if isDragging {
                (width, height, borderOpacity) = (52, 9, 1)
            } else if isHovered {
                (width, height, borderOpacity) = (48, 10, 0.95)
            } else {
                (width, height, borderOpacity) = (40, 8, 0.85)
            }
        }
        let capsuleWidth: CGFloat = seam.axis == .vertical ? 10 : 52
        let capsuleHeight: CGFloat = seam.axis == .vertical ? 52 : 10
        let capsuleFrame = CGRect(x: bounds.midX - capsuleWidth / 2,
                                  y: bounds.midY - capsuleHeight / 2,
                                  width: capsuleWidth,
                                  height: capsuleHeight)
        capsuleView.frame = capsuleFrame
        let capsuleBounds = capsuleView.bounds
        let radius = min(capsuleBounds.width, capsuleBounds.height) / 2
        let capsulePath = CGPath(roundedRect: capsuleBounds,
                                 cornerWidth: radius,
                                 cornerHeight: radius,
                                 transform: nil)

        for view in [shadowView, glowView] {
            view.frame = capsuleBounds
            view.layer?.shadowPath = capsulePath
        }
        visualEffectView?.frame = capsuleBounds
        visualEffectView?.layer?.cornerRadius = radius
        tintView.frame = capsuleBounds
        tintView.layer?.cornerRadius = radius
        tintView.layer?.backgroundColor = adaptiveTintColor().cgColor
        specularView.frame = capsuleBounds
        if let gradient = specularGradient, let stroke = gradient.mask as? CAShapeLayer {
            gradient.frame = capsuleBounds
            stroke.frame = capsuleBounds
            stroke.path = CGPath(roundedRect: capsuleBounds.insetBy(dx: 0.375, dy: 0.375),
                                 cornerWidth: max(radius - 0.375, 0),
                                 cornerHeight: max(radius - 0.375, 0),
                                 transform: nil)
        }
        let indicatorSize = seam.axis == .vertical
            ? CGSize(width: 2, height: 18)
            : CGSize(width: 18, height: 2)
        indicatorView.frame = CGRect(x: capsuleBounds.midX - indicatorSize.width / 2,
                                     y: capsuleBounds.midY - indicatorSize.height / 2,
                                     width: indicatorSize.width,
                                     height: indicatorSize.height)

        let scale = CGSize(width: width / capsuleWidth, height: height / capsuleHeight)
        animateCapsuleScale(scale, animated: animated)
        animateOpacity(of: specularGradient, to: borderOpacity, animated: animated)
        animateOpacity(of: glowView.layer, to: isDragging ? 0.38 : 0, animated: animated)
        shadowView.layer?.shadowOpacity = 1
    }

    private func adaptiveTintColor() -> NSColor {
        let appearance = effectiveAppearance.bestMatch(from: [.darkAqua, .aqua])
        return appearance == .darkAqua
            ? NSColor.white.withAlphaComponent(0.22)
            : NSColor.black.withAlphaComponent(0.18)
    }

    private func animateCapsuleScale(_ scale: CGSize, animated: Bool) {
        guard let layer = capsuleView.layer else { return }
        let currentTransform = layer.presentation()?.affineTransform() ?? layer.affineTransform()
        let targetTransform = CGAffineTransform(scaleX: scale.width, y: scale.height)
        layer.setAffineTransform(targetTransform)
        guard animated else {
            layer.removeAnimation(forKey: "pill-scale-x")
            layer.removeAnimation(forKey: "pill-scale-y")
            return
        }

        let xAnimation = CASpringAnimation(keyPath: "transform.scale.x")
        xAnimation.fromValue = currentTransform.a
        xAnimation.toValue = scale.width
        xAnimation.damping = 18
        xAnimation.stiffness = 280
        xAnimation.mass = 1
        xAnimation.duration = xAnimation.settlingDuration
        layer.add(xAnimation, forKey: "pill-scale-x")

        let yAnimation = CASpringAnimation(keyPath: "transform.scale.y")
        yAnimation.fromValue = currentTransform.d
        yAnimation.toValue = scale.height
        yAnimation.damping = 18
        yAnimation.stiffness = 280
        yAnimation.mass = 1
        yAnimation.duration = yAnimation.settlingDuration
        layer.add(yAnimation, forKey: "pill-scale-y")
    }

    private func animateOpacity(of layer: CALayer?, to opacity: Float, animated: Bool) {
        guard let layer else { return }
        let currentOpacity = layer.presentation()?.opacity ?? layer.opacity
        layer.opacity = opacity
        guard animated else {
            layer.removeAnimation(forKey: "pill-opacity")
            return
        }
        let animation = CABasicAnimation(keyPath: "opacity")
        animation.fromValue = currentOpacity
        animation.toValue = opacity
        animation.duration = 0.16
        animation.timingFunction = CAMediaTimingFunction(name: .easeOut)
        layer.add(animation, forKey: "pill-opacity")
    }

    override func mouseEntered(with event: NSEvent) {
        isHovered = true
        updateCursor()
        layoutPill(animated: true)
    }

    override func mouseMoved(with event: NSEvent) {
        updateCursor()
    }

    override func mouseExited(with event: NSEvent) {
        isHovered = false
        if !isDragging { NSCursor.arrow.set() }
        layoutPill(animated: true)
    }

    override func mouseDown(with event: NSEvent) {
        isDragging = true
        isHovered = true
        onDragStarted(seam)
        if let window {
            let location = window.convertPoint(toScreen: event.locationInWindow)
            let cursorPosition = seam.axis == .vertical ? location.x : location.y
            dragOffset = cursorPosition - seam.position
        }
        updateCursor()
        layoutPill(animated: true)
        window?.trackEvents(matching: [.leftMouseDragged, .leftMouseUp, .keyDown],
                            timeout: .greatestFiniteMagnitude,
                            mode: .eventTracking) { [weak self] event, stop in
            guard let self else {
                stop.pointee = true
                return
            }
            guard let event else { return }
            guard self.isDragging else {
                stop.pointee = true
                return
            }
            switch event.type {
            case .leftMouseDragged:
                self.sendDrag(event, final: false)
            case .leftMouseUp:
                self.sendDrag(event, final: true)
                self.finishDrag(isHovered: self.mouseCaptureFrame.contains(
                    self.convert(event.locationInWindow, from: nil)
                ))
                stop.pointee = true
            case .keyDown where event.keyCode == 53:
                self.finishDrag(isHovered: false)
                stop.pointee = true
            default:
                break
            }
        }
    }

    override func mouseDragged(with event: NSEvent) {
        guard isDragging else { return }
        sendDrag(event, final: false)
    }

    override func mouseUp(with event: NSEvent) {
        guard isDragging else { return }
        sendDrag(event, final: true)
        finishDrag(isHovered: bounds.contains(convert(event.locationInWindow, from: nil)))
    }

    override func cancelOperation(_ sender: Any?) {
        guard isDragging else {
            super.cancelOperation(sender)
            return
        }
        finishDrag(isHovered: false)
    }

    fileprivate func cancelDrag() {
        guard isDragging else { return }
        finishDrag(isHovered: false)
    }

    private func finishDrag(isHovered: Bool) {
        guard isDragging else { return }
        isDragging = false
        dragOffset = 0
        self.isHovered = isHovered
        onDragEnded(seam.pairKey)
        if !isHovered { NSCursor.arrow.set() }
        layoutPill(animated: true)
    }

    private func sendDrag(_ event: NSEvent, final: Bool) {
        guard let window else { return }
        let location = window.convertPoint(toScreen: event.locationInWindow)
        let position = (seam.axis == .vertical ? location.x : location.y) - dragOffset
        onDrag(seam, position, final)
    }

    private func updateCursor() {
        switch seam.axis {
        case .vertical: NSCursor.resizeLeftRight.set()
        case .horizontal: NSCursor.resizeUpDown.set()
        }
    }
}

final class SnapDividerController {
    private struct DividerOverlay {
        var seam: SnapDividerSeam
        let window: SnapDividerPanel
        let view: SnapDividerHandleView
        var isVisible = false
    }

    private var overlays: [SnapDividerPairKey: DividerOverlay] = [:]
    private var activeDragPairKey: SnapDividerPairKey?
    private var proximityTimer: Timer?
    private var workspaceActivationObserver: NSObjectProtocol?
    private var globalMouseUpMonitor: Any?
    private var escapeKeyMonitor: Any?
    private var didLogMissingEscapeMonitorAccess = false
    private var lastLoggedSeamCount: Int?
    private var lastLoggedOcclusionStates: [String: Bool] = [:]
    private let onDragBegan: (SnapDividerSeam) -> Void
    private let onDrag: (SnapDividerSeam, CGFloat, Bool) -> Void
    private let onDragEnded: (SnapDividerPairKey) -> Void
    private let onGlobalMouseUp: () -> Void

    var isDragging: Bool { activeDragPairKey != nil }

    init(onDragStarted: @escaping (SnapDividerSeam) -> Void,
         onDrag: @escaping (SnapDividerSeam, CGFloat, Bool) -> Void,
         onDragEnded: @escaping (SnapDividerPairKey) -> Void,
         onGlobalMouseUp: @escaping () -> Void) {
        self.onDragBegan = onDragStarted
        self.onDrag = onDrag
        self.onDragEnded = onDragEnded
        self.onGlobalMouseUp = onGlobalMouseUp
        proximityTimer = Timer.scheduledTimer(withTimeInterval: 1.0 / 30.0,
                                              repeats: true) { [weak self] _ in
            self?.updatePillVisibility()
        }
        globalMouseUpMonitor = NSEvent.addGlobalMonitorForEvents(matching: .leftMouseUp) { [weak self] _ in
            DispatchQueue.main.async { [weak self] in
                self?.onGlobalMouseUp()
            }
        }
        workspaceActivationObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didActivateApplicationNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            self?.bringVisibleHandlesForward()
        }
    }

    deinit {
        proximityTimer?.invalidate()
        if let globalMouseUpMonitor {
            NSEvent.removeMonitor(globalMouseUpMonitor)
        }
        if let workspaceActivationObserver {
            NSWorkspace.shared.notificationCenter.removeObserver(workspaceActivationObserver)
        }
        removeEscapeKeyMonitor()
    }

    func update(seams: [SnapDividerSeam]) {
        guard Thread.isMainThread else {
            DispatchQueue.main.async { [weak self] in
                self?.update(seams: seams)
            }
            return
        }
        guard activeDragPairKey == nil else { return }
        if lastLoggedSeamCount != seams.count {
            NSLog("DockLauncher divider: seam count changed to \(seams.count)")
            lastLoggedSeamCount = seams.count
        }
        let seamDiagnosticKeys = Set(seams.map(diagnosticKey(for:)))
        for seam in seams {
            let key = diagnosticKey(for: seam)
            if lastLoggedOcclusionStates[key] != seam.isUnoccluded {
                let axis = seam.axis == .vertical ? "vertical" : "horizontal"
                let near = isNear(NSEvent.mouseLocation, seam: seam)
                NSLog("DockLauncher divider: occlusion changed display=\(seam.displayID) axis=\(axis) position=\(seam.position) span=\(seam.spanStart)...\(seam.spanEnd) unoccluded=\(seam.isUnoccluded) near=\(near)")
                lastLoggedOcclusionStates[key] = seam.isUnoccluded
            }
        }
        lastLoggedOcclusionStates = lastLoggedOcclusionStates.filter {
            seamDiagnosticKeys.contains($0.key)
        }

        let pairKeys = Set(seams.map(\.pairKey))
        for key in overlays.keys.filter({ !pairKeys.contains($0) }) {
            removeOverlay(key)
        }

        for seam in seams {
            guard seam.windowFrame.width > 0, seam.windowFrame.height > 0 else { continue }
            let key = seam.pairKey
            if var overlay = overlays[key] {
                overlay.seam = seam
                overlay.view.seam = seam
                overlay.window.setFrame(seam.windowFrame, display: true)
                overlay.view.frame = CGRect(origin: .zero, size: seam.windowFrame.size)
                overlay.view.needsDisplay = true
                overlay.window.level = .floating
                if overlay.isVisible {
                    overlay.window.orderFrontRegardless()
                }
                overlays[key] = overlay
            } else {
                createOverlay(for: seam)
            }
        }
        updatePillVisibility()
    }

    private func diagnosticKey(for seam: SnapDividerSeam) -> String {
        let axis = seam.axis == .vertical ? "v" : "h"
        let windows = (seam.leadingWindowIDs + seam.trailingWindowIDs)
            .sorted()
            .map { String($0) }
            .joined(separator: ",")
        return "\(seam.displayID)-\(axis)-\(windows)"
    }

    func hideAll() {
        guard Thread.isMainThread else {
            DispatchQueue.main.async { [weak self] in
                self?.hideAll()
            }
            return
        }
        Array(overlays.keys).forEach(removeOverlay)
        activeDragPairKey = nil
        NSCursor.arrow.set()
    }

    func cancelDragIfTargetsAreUnavailable(using areTargetsAvailable: (SnapDividerSeam) -> Bool) {
        guard let activeDragPairKey,
              let overlay = overlays[activeDragPairKey],
              !areTargetsAvailable(overlay.seam) else {
            return
        }
        overlay.view.cancelDrag()
    }

    func setPosition(_ position: CGFloat, for pairKey: SnapDividerPairKey) {
        guard Thread.isMainThread else {
            DispatchQueue.main.async { [weak self] in
                self?.setPosition(position, for: pairKey)
            }
            return
        }
        guard var overlay = overlays[pairKey] else { return }
        overlay.seam.position = position
        overlay.view.seam = overlay.seam
        overlay.window.setFrame(overlay.seam.windowFrame, display: true)
        overlay.window.level = .floating
        overlay.view.layoutPill(animated: false)
        if overlay.isVisible {
            overlay.window.orderFrontRegardless()
        }
        overlays[pairKey] = overlay
        updatePillVisibility()
    }

    private func createOverlay(for seam: SnapDividerSeam) {
        let frame = seam.windowFrame
        guard frame.width > 0, frame.height > 0 else { return }
        let view = SnapDividerHandleView(seam: seam,
                                         onDragStarted: { [weak self] in self?.beginDrag($0) },
                                         onDrag: { [weak self] in self?.handleDrag($0, $1, $2) },
                                         onDragEnded: { [weak self] in self?.handleDragEnded($0) })
        view.autoresizingMask = [.width, .height]
        let window = SnapDividerPanel(contentRect: frame,
                                      styleMask: [.borderless, .nonactivatingPanel],
                                      backing: .buffered,
                                      defer: false)
        window.level = .floating
        window.isFloatingPanel = true
        window.hidesOnDeactivate = false
        window.isOpaque = false
        window.backgroundColor = .clear
        window.alphaValue = 0
        window.hasShadow = false
        window.ignoresMouseEvents = false
        window.acceptsMouseMovedEvents = true
        window.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
        window.contentView = view
        window.setFrame(frame, display: true)
        view.frame = CGRect(origin: .zero, size: frame.size)
        window.ignoresMouseEvents = true
        window.orderOut(nil)
        overlays[seam.pairKey] = DividerOverlay(seam: seam, window: window, view: view)
    }

    private func handleDrag(_ seam: SnapDividerSeam, _ position: CGFloat, _ final: Bool) {
        guard overlays[seam.pairKey] != nil,
              activeDragPairKey == seam.pairKey else { return }
        onDrag(seam, position, final)
    }

    private func handleDragEnded(_ pairKey: SnapDividerPairKey) {
        removeEscapeKeyMonitor()
        activeDragPairKey = nil
        onDragEnded(pairKey)
        updatePillVisibility()
    }

    private func removeOverlay(_ pairKey: SnapDividerPairKey) {
        if activeDragPairKey == pairKey {
            overlays[pairKey]?.view.cancelDrag()
        }
        overlays.removeValue(forKey: pairKey)?.window.close()
    }

    private func cancelDrag() {
        guard let activeDragPairKey else { return }
        overlays[activeDragPairKey]?.view.cancelDrag()
    }

    private func beginDrag(_ seam: SnapDividerSeam) {
        guard activeDragPairKey == nil else { return }
        activeDragPairKey = seam.pairKey
        installEscapeKeyMonitor()
        onDragBegan(seam)
        updatePillVisibility()
    }

    private func installEscapeKeyMonitor() {
        removeEscapeKeyMonitor()
        guard CGPreflightListenEventAccess() else {
            if !didLogMissingEscapeMonitorAccess {
                NSLog("DockLauncher divider: Escape monitoring unavailable without existing Input Monitoring access")
                didLogMissingEscapeMonitorAccess = true
            }
            return
        }
        escapeKeyMonitor = NSEvent.addGlobalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard event.keyCode == 53 else { return }
            DispatchQueue.main.async { [weak self] in
                self?.cancelDrag()
            }
        }
    }

    private func removeEscapeKeyMonitor() {
        guard let escapeKeyMonitor else { return }
        NSEvent.removeMonitor(escapeKeyMonitor)
        self.escapeKeyMonitor = nil
    }

    private func updatePillVisibility() {
        guard Thread.isMainThread else {
            DispatchQueue.main.async { [weak self] in self?.updatePillVisibility() }
            return
        }
        let mouseLocation = NSEvent.mouseLocation
        for key in Array(overlays.keys) {
            guard var overlay = overlays[key] else { continue }
            let near = isNear(mouseLocation, seam: overlay.seam)
            let shouldShow = overlay.seam.isUnoccluded
                && (activeDragPairKey == key || near)
            if shouldShow == overlay.isVisible {
                if shouldShow {
                    overlay.window.level = .floating
                    overlay.window.orderFrontRegardless()
                }
                continue
            }
            let axis = overlay.seam.axis == .vertical ? "vertical" : "horizontal"
            NSLog("DockLauncher divider: pill visibility changed visible=\(shouldShow) display=\(overlay.seam.displayID) axis=\(axis) position=\(overlay.seam.position) span=\(overlay.seam.spanStart)...\(overlay.seam.spanEnd) unoccluded=\(overlay.seam.isUnoccluded) near=\(near)")
            overlay.isVisible = shouldShow
            if shouldShow {
                overlay.window.level = .floating
                overlay.window.ignoresMouseEvents = false
                overlay.window.alphaValue = 0
                overlay.window.orderFrontRegardless()
                NSAnimationContext.runAnimationGroup { context in
                    context.duration = 0.16
                    overlay.window.animator().alphaValue = 1
                }
            } else {
                overlay.window.ignoresMouseEvents = true
                overlay.window.alphaValue = 0
                overlay.window.orderOut(nil)
            }
            overlays[key] = overlay
        }
    }

    private func bringVisibleHandlesForward() {
        guard Thread.isMainThread else {
            DispatchQueue.main.async { [weak self] in self?.bringVisibleHandlesForward() }
            return
        }
        for overlay in overlays.values where overlay.isVisible {
            overlay.window.level = .floating
            overlay.window.orderFrontRegardless()
        }
    }

    private func isNear(_ point: NSPoint, seam: SnapDividerSeam) -> Bool {
        let margin: CGFloat = 24
        let closest: NSPoint
        switch seam.axis {
        case .vertical:
            closest = NSPoint(x: seam.position,
                              y: min(max(point.y, seam.spanStart), seam.spanEnd))
        case .horizontal:
            closest = NSPoint(x: min(max(point.x, seam.spanStart), seam.spanEnd),
                              y: seam.position)
        }
        return hypot(point.x - closest.x, point.y - closest.y) <= margin
    }
}
