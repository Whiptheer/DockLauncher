import Cocoa
import ApplicationServices

enum SnappedWindowSlot: Equatable {
    case leftHalf
    case rightHalf
    case topLeft
    case bottomLeft
    case topRight
    case bottomRight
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

enum SnapDividerAxis: Equatable {
    case vertical
    case horizontal
}

struct SnapDividerSeam {
    let id: String
    let displayID: CGDirectDisplayID
    let axis: SnapDividerAxis
    var position: CGFloat
    let spanStart: CGFloat
    let spanEnd: CGFloat
    let leadingWindowIDs: [CGWindowID]
    let trailingWindowIDs: [CGWindowID]

    var windowFrame: CGRect {
        switch axis {
        case .vertical:
            return CGRect(x: position - 4,
                          y: spanStart,
                          width: 8,
                          height: spanEnd - spanStart)
        case .horizontal:
            return CGRect(x: spanStart,
                          y: position - 4,
                          width: spanEnd - spanStart,
                          height: 8)
        }
    }
}

private final class SnapDividerPanel: NSPanel {
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
}

private final class SnapDividerHandleView: NSView {
    var seam: SnapDividerSeam
    var onDragStarted: (String) -> Void
    var onDrag: (SnapDividerSeam, CGFloat, Bool) -> Void
    var onDragEnded: (String) -> Void
    private var trackingArea: NSTrackingArea?
    private var isHovered = false
    private var isDragging = false

    init(seam: SnapDividerSeam,
         onDragStarted: @escaping (String) -> Void,
         onDrag: @escaping (SnapDividerSeam, CGFloat, Bool) -> Void,
         onDragEnded: @escaping (String) -> Void) {
        self.seam = seam
        self.onDragStarted = onDragStarted
        self.onDrag = onDrag
        self.onDragEnded = onDragEnded
        super.init(frame: seam.windowFrame)
        setAccessibilityLabel("Resize snapped windows")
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
        let area = NSTrackingArea(rect: bounds,
                                  options: [.mouseEnteredAndExited, .mouseMoved, .activeAlways, .inVisibleRect],
                                  owner: self,
                                  userInfo: nil)
        addTrackingArea(area)
        trackingArea = area
        super.updateTrackingAreas()
    }

    override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)
        guard isHovered || isDragging else { return }

        let pillSize: NSSize
        switch seam.axis {
        case .vertical:
            pillSize = NSSize(width: 4, height: 36)
        case .horizontal:
            pillSize = NSSize(width: 36, height: 4)
        }
        let pillRect = CGRect(x: bounds.midX - pillSize.width / 2,
                              y: bounds.midY - pillSize.height / 2,
                              width: pillSize.width,
                              height: pillSize.height)
        NSColor.white.withAlphaComponent(isDragging ? 0.72 : 0.52).setFill()
        NSBezierPath(roundedRect: pillRect,
                     xRadius: pillSize.width / 2,
                     yRadius: pillSize.height / 2).fill()
    }

    override func mouseEntered(with event: NSEvent) {
        isHovered = true
        updateCursor()
        needsDisplay = true
    }

    override func mouseMoved(with event: NSEvent) {
        updateCursor()
    }

    override func mouseExited(with event: NSEvent) {
        isHovered = false
        if !isDragging { NSCursor.arrow.set() }
        needsDisplay = true
    }

    override func mouseDown(with event: NSEvent) {
        isDragging = true
        isHovered = true
        onDragStarted(seam.id)
        updateCursor()
        needsDisplay = true
        sendDrag(event, final: false)
    }

    override func mouseDragged(with event: NSEvent) {
        sendDrag(event, final: false)
    }

    override func mouseUp(with event: NSEvent) {
        sendDrag(event, final: true)
        isDragging = false
        isHovered = bounds.contains(convert(event.locationInWindow, from: nil))
        onDragEnded(seam.id)
        if !isHovered { NSCursor.arrow.set() }
        needsDisplay = true
    }

    private func sendDrag(_ event: NSEvent, final: Bool) {
        guard let window else { return }
        let location = window.convertPoint(toScreen: event.locationInWindow)
        let position = seam.axis == .vertical ? location.x : location.y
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
    private struct Handle {
        var seam: SnapDividerSeam
        let window: SnapDividerPanel
        let view: SnapDividerHandleView
    }

    private var handles: [String: Handle] = [:]
    private var draggingSeamID: String?
    private let onDragBegan: (String) -> Void
    private let onDrag: (SnapDividerSeam, CGFloat, Bool) -> Void
    private let onDragEnded: (String) -> Void

    var isDragging: Bool { draggingSeamID != nil }

    init(onDragStarted: @escaping (String) -> Void,
         onDrag: @escaping (SnapDividerSeam, CGFloat, Bool) -> Void,
         onDragEnded: @escaping (String) -> Void) {
        self.onDragBegan = onDragStarted
        self.onDrag = onDrag
        self.onDragEnded = onDragEnded
    }

    func update(seams: [SnapDividerSeam]) {
        guard !isDragging else { return }
        let seamIDs = Set(seams.map(\.id))
        for id in handles.keys.filter({ !seamIDs.contains($0) }) {
            removeHandle(id)
        }

        for seam in seams {
            if var handle = handles[seam.id] {
                handle.seam = seam
                handle.view.seam = seam
                handle.window.setFrame(seam.windowFrame, display: true)
                handle.view.needsDisplay = true
                handle.window.orderFrontRegardless()
                handles[seam.id] = handle
            } else {
                createHandle(for: seam)
            }
        }
    }

    func hideAll() {
        Array(handles.keys).forEach(removeHandle)
        draggingSeamID = nil
    }

    private func createHandle(for seam: SnapDividerSeam) {
        let view = SnapDividerHandleView(seam: seam,
                                         onDragStarted: beginDrag,
                                         onDrag: handleDrag,
                                         onDragEnded: handleDragEnded)
        view.autoresizingMask = [.width, .height]
        let window = SnapDividerPanel(contentRect: seam.windowFrame,
                                      styleMask: [.borderless, .nonactivatingPanel],
                                      backing: .buffered,
                                      defer: false)
        window.level = .floating
        window.isFloatingPanel = true
        window.hidesOnDeactivate = false
        window.isOpaque = false
        window.backgroundColor = .clear
        window.hasShadow = false
        window.ignoresMouseEvents = false
        window.collectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle]
        window.contentView = view
        window.setFrame(seam.windowFrame, display: true)
        window.orderFrontRegardless()
        handles[seam.id] = Handle(seam: seam, window: window, view: view)
    }

    private func handleDrag(_ seam: SnapDividerSeam, _ position: CGFloat, _ final: Bool) {
        guard var handle = handles[seam.id] else { return }
        var updatedSeam = seam
        updatedSeam.position = position
        handle.seam = updatedSeam
        handle.view.seam = updatedSeam
        handle.window.setFrame(updatedSeam.windowFrame, display: true)
        handle.view.needsDisplay = true
        handles[seam.id] = handle
        onDrag(updatedSeam, position, final)
    }

    private func handleDragEnded(_ id: String) {
        draggingSeamID = nil
        onDragEnded(id)
    }

    private func removeHandle(_ id: String) {
        handles.removeValue(forKey: id)?.window.close()
        if draggingSeamID == id { draggingSeamID = nil }
    }

    private func beginDrag(_ id: String) {
        draggingSeamID = id
        onDragBegan(id)
    }
}
