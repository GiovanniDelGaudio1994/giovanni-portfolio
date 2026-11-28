import AppKit
import LocalAuthentication
import QuartzCore
import SwiftUI

@main
struct DynamicNotchApp: App {
    @NSApplicationDelegateAdaptor(NotchController.self) private var controller

    var body: some Scene {
        MenuBarExtra("Dynamic Notch", systemImage: "rectangle.topthird.inset.filled") {
            Button("Mostra o nascondi la notch") { controller.toggleVisibility() }
            Button("Apri o chiudi i controlli") { controller.toggleExpanded() }
            Menu("Utility") {
                Button("Calcolatrice") { controller.openCalculator() }
                Button("Documenti") { controller.openFolder(.documentDirectory) }
                Button("Download") { controller.openFolder(.downloadsDirectory) }
            }
            Menu("Posizione pannello") {
                Button("Display con tacca, se presente") { controller.setPlacement(.automatic) }
                Button("Display principale") { controller.setPlacement(.primary) }
            }
            Divider()
            Button("Esci") { NSApp.terminate(nil) }
                .keyboardShortcut("q")
        }
    }
}

enum PanelPlacement: String {
    case automatic
    case primary
}

@MainActor
final class NotchController: NSObject, NSApplicationDelegate, ObservableObject {
    @Published private(set) var expanded = false
    @Published private(set) var cameraInset: CGFloat = 0
    @Published private(set) var compactWidth: CGFloat = 170
    @Published private(set) var deadline: Date?
    @Published private(set) var faceStatus: FaceStatus?
    var scanning: Bool { faceStatus == .scanning }
    @Published private(set) var authenticating = false
    @Published private(set) var message = ""
    private var panel: NSPanel?
    private var placement = PanelPlacement(
        rawValue: UserDefaults.standard.string(forKey: "panelPlacement") ?? ""
    ) ?? .automatic
    private var timerTask: Task<Void, Never>?
    private var hoverTask: Task<Void, Never>?
    private var feedbackTask: Task<Void, Never>?
    private var pointerInside = false
    private let camera = FaceScan()

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.accessory)
        let panel = NSPanel(contentRect: .zero,
                            styleMask: [.borderless, .nonactivatingPanel],
                            backing: .buffered, defer: false)
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.level = .floating
        panel.collectionBehavior = [.canJoinAllSpaces, .ignoresCycle]
        let hostingView = NSHostingView(rootView: NotchView(model: self))
        hostingView.sizingOptions = []
        panel.contentView = hostingView
        self.panel = panel
        position()
        panel.orderFrontRegardless()
    }

    func applicationDidChangeScreenParameters(_ notification: Notification) {
        position()
    }

    func toggleVisibility() {
        guard let panel else { return }
        if panel.isVisible {
            hoverTask?.cancel()
            pointerInside = false
            setExpanded(false, animated: false)
            panel.orderOut(nil)
        } else {
            position()
            panel.orderFrontRegardless()
        }
    }

    func setPlacement(_ placement: PanelPlacement) {
        self.placement = placement
        UserDefaults.standard.set(placement.rawValue, forKey: "panelPlacement")
        position()
    }

    func toggleExpanded() {
        hoverTask?.cancel()
        guard let panel else { return }
        if !panel.isVisible {
            setExpanded(true, animated: false)
            panel.orderFrontRegardless()
        } else {
            setExpanded(!expanded)
        }
    }

    func pointerChanged(_ inside: Bool) {
        pointerInside = inside
        hoverTask?.cancel()
        guard inside || (faceStatus == nil && !authenticating) else { return }
        let delay: UInt64 = inside ? 90_000_000 : 320_000_000
        hoverTask = Task { [weak self] in
            do {
                try await Task.sleep(nanoseconds: delay)
            } catch {
                return
            }
            guard let self, self.panel?.isVisible == true,
                  self.pointerInside == inside else { return }
            self.setExpanded(inside)
        }
    }

    private func setExpanded(_ expanded: Bool, animated: Bool = true) {
        guard expanded != self.expanded else { return }
        self.expanded = expanded
        position(animated: animated)
    }

    private func position(animated: Bool = false) {
        let preferredScreen = placement == .automatic
            ? NSScreen.screens.first(where: { $0.safeAreaInsets.top > 0 })
            : NSScreen.screens.first
        guard let panel, let screen = preferredScreen ?? NSScreen.main else { return }

        let left = screen.auxiliaryTopLeftArea?.maxX
        let right = screen.auxiliaryTopRightArea?.minX
        let center = left.flatMap { x in right.map { (x + $0) / 2 } } ?? screen.frame.midX
        let notchWidth = left.flatMap { x in right.map { $0 - x } } ?? 170
        let inset = left != nil && right != nil ? screen.safeAreaInsets.top : 0
        let compactWidth = max(140, notchWidth)
        let width = min(screen.frame.width, expanded ? max(298, compactWidth) : compactWidth)
        let height = inset + (expanded ? 119 : 18)
        // Il margine superiore resta fisso durante l'intera animazione.
        let top = inset > 0 ? screen.frame.maxY : screen.visibleFrame.maxY
        let frame = NSRect(x: center - width / 2, y: top - height, width: width, height: height)
        self.cameraInset = inset
        self.compactWidth = compactWidth

        guard animated, !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion else {
            panel.setFrame(frame, display: true)
            return
        }
        NSAnimationContext.runAnimationGroup { context in
            context.duration = expanded ? 0.24 : 0.20
            context.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
            panel.animator().setFrame(frame, display: true)
        }
    }

    func toggleTimer() {
        if deadline != nil {
            timerTask?.cancel()
            timerTask = nil
            deadline = nil
            message = "Timer annullato."
            return
        }
        let duration: UInt64 = 25 * 60
        deadline = Date().addingTimeInterval(TimeInterval(duration))
        message = ""
        timerTask = Task { [weak self] in
            do {
                try await Task.sleep(nanoseconds: duration * 1_000_000_000)
            } catch {
                return
            }
            guard let self else { return }
            self.deadline = nil
            self.timerTask = nil
            self.message = "Sessione focus conclusa."
            NSSound.beep()
        }
    }

    func scanFace() {
        guard !scanning else { return }
        hoverTask?.cancel()
        feedbackTask?.cancel()
        faceStatus = .scanning
        camera.scan { [weak self] result in
            Task { @MainActor in
                guard let self else { return }
                self.faceStatus = result
                self.feedbackTask = Task { [weak self] in
                    do {
                        try await Task.sleep(nanoseconds: 1_600_000_000)
                    } catch {
                        return
                    }
                    guard let self else { return }
                    self.faceStatus = nil
                    if !self.pointerInside { self.pointerChanged(false) }
                }
            }
        }
    }

    func authenticate() {
        guard !authenticating else { return }
        hoverTask?.cancel()
        authenticating = true
        let context = LAContext()
        Task {
            defer {
                authenticating = false
                if !pointerInside { pointerChanged(false) }
            }
            do {
                let verified = try await context.evaluatePolicy(
                    .deviceOwnerAuthentication,
                    localizedReason: "Conferma la tua identità nella Dynamic Notch"
                )
                message = verified ? "Identità verificata da macOS." : "Verifica annullata."
            } catch {
                message = "Verifica macOS non completata."
            }
        }
    }

    func openFolder(_ folder: FileManager.SearchPathDirectory) {
        guard let url = FileManager.default.urls(for: folder, in: .userDomainMask).first,
              NSWorkspace.shared.open(url) else {
            message = "Impossibile aprire la cartella."
            return
        }
    }

    func openCalculator() {
        guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.apple.calculator"),
              NSWorkspace.shared.open(url) else {
            message = "Calcolatrice non disponibile."
            return
        }
    }
}

struct NotchView: View {
    @ObservedObject var model: NotchController
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        VStack(spacing: 0) {
            Color.clear.frame(height: model.cameraInset)
            Button(action: model.toggleExpanded) {
                Group {
                    if let deadline = model.deadline {
                        Text(timerInterval: min(Date(), deadline)...deadline, countsDown: true)
                            .monospacedDigit()
                            .font(.caption2)
                    } else {
                        Capsule().fill(.white.opacity(0.48)).frame(width: 21, height: 2)
                    }
                }
                .frame(maxWidth: .infinity)
                .frame(height: 18)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(model.expanded ? "Chiudi i controlli" : "Apri i controlli")

            if model.expanded {
                Group {
                    if let status = model.faceStatus {
                        scanFeedback(status)
                    } else {
                        VStack(spacing: 5) {
                            HStack(spacing: 7) {
                                tile(model.deadline == nil ? "Focus" : "Ferma",
                                     icon: "timer", action: model.toggleTimer)
                                tile("Volto", icon: "viewfinder", action: model.scanFace)
                                tile("Verifica", icon: "lock.shield", action: model.authenticate)
                                    .disabled(model.authenticating)
                                tile("File", icon: "arrow.down.to.line") {
                                    model.openFolder(.downloadsDirectory)
                                }
                            }
                            if !model.message.isEmpty {
                                Text(model.message)
                                    .font(.caption2)
                                    .foregroundStyle(.secondary)
                                    .lineLimit(1)
                            }
                        }
                    }
                }
                .padding(.horizontal, 11)
                .padding(.top, 8)
                .transition(reduceMotion ? .identity : .opacity.combined(with: .offset(y: -4)))
            }
        }
        .foregroundStyle(.white)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .background {
            LinearGradient(colors: [.black, Color(red: 0.055, green: 0.065, blue: 0.10)],
                           startPoint: .top, endPoint: .bottom)
        }
        .clipShape(NotchSilhouette(cameraInset: model.cameraInset, compactWidth: model.compactWidth))
        .contentShape(NotchSilhouette(cameraInset: model.cameraInset, compactWidth: model.compactWidth))
        .onHover(perform: model.pointerChanged)
        .ignoresSafeArea()
        .preferredColorScheme(.dark)
        .animation(reduceMotion ? nil : .easeOut(duration: 0.16), value: model.expanded)
    }

    private func scanFeedback(_ status: FaceStatus) -> some View {
        VStack(spacing: 7) {
            ZStack {
                Circle().strokeBorder(status.tint.opacity(0.55), lineWidth: 1)
                if status == .scanning && !reduceMotion {
                    ProgressView()
                        .controlSize(.small)
                        .tint(status.tint)
                        .offset(x: 42)
                }
                Image(systemName: status.icon)
                    .font(.system(size: 21, weight: .medium))
                    .foregroundStyle(status.tint)
            }
            .frame(width: 50, height: 50)
            Text(status.label)
                .font(.caption2)
                .multilineTextAlignment(.center)
                .lineLimit(2)
        }
        .frame(maxWidth: .infinity)
        .accessibilityElement(children: .combine)
    }

    private func tile(_ title: String, icon: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(spacing: 5) {
                Image(systemName: icon).font(.system(size: 15))
                Text(title).font(.caption2)
            }
            .frame(maxWidth: .infinity)
            .frame(height: 57)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .modifier(GlassTile())
    }
}

private extension FaceStatus {
    var tint: Color {
        switch self {
        case .scanning: .cyan
        case .detected: .green
        default: .white
        }
    }

    var icon: String {
        switch self {
        case .scanning: "viewfinder"
        case .detected: "checkmark"
        default: "camera"
        }
    }

    var label: String {
        switch self {
        case .scanning: "Inquadra il viso"
        case .detected: "Volto rilevato"
        case .noFace: "Nessun volto centrato. Riprova."
        case .permissionDenied: "Consenti la fotocamera nelle impostazioni."
        case .unavailable: "Fotocamera non disponibile."
        case .interrupted: "Scansione interrotta."
        }
    }
}

private struct NotchSilhouette: Shape {
    let cameraInset: CGFloat
    let compactWidth: CGFloat

    func path(in rect: CGRect) -> Path {
        guard cameraInset > 0 else {
            return UnevenRoundedRectangle(bottomLeadingRadius: 16, bottomTrailingRadius: 16)
                .path(in: rect)
        }

        let stemHalfWidth = min(rect.width, compactWidth) / 2
        let stemLeft = rect.midX - stemHalfWidth
        let stemRight = rect.midX + stemHalfWidth
        let shoulderY = rect.minY + cameraInset
        let bottomRadius = min(18, max(0, rect.maxY - shoulderY) / 2)
        let right = rect.maxX
        let left = rect.minX
        let bottom = rect.maxY

        return Path { path in
            path.move(to: CGPoint(x: stemLeft, y: rect.minY))
            path.addLine(to: CGPoint(x: stemRight, y: rect.minY))
            path.addLine(to: CGPoint(x: stemRight, y: shoulderY))
            path.addQuadCurve(to: CGPoint(x: right, y: shoulderY + 12),
                              control: CGPoint(x: right, y: shoulderY))
            path.addLine(to: CGPoint(x: right, y: bottom - bottomRadius))
            path.addQuadCurve(to: CGPoint(x: right - bottomRadius, y: bottom),
                              control: CGPoint(x: right, y: bottom))
            path.addLine(to: CGPoint(x: left + bottomRadius, y: bottom))
            path.addQuadCurve(to: CGPoint(x: left, y: bottom - bottomRadius),
                              control: CGPoint(x: left, y: bottom))
            path.addLine(to: CGPoint(x: left, y: shoulderY + 12))
            path.addQuadCurve(to: CGPoint(x: stemLeft, y: shoulderY),
                              control: CGPoint(x: left, y: shoulderY))
            path.closeSubpath()
        }
    }
}

private struct GlassTile: ViewModifier {
    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: 13)
        if #available(macOS 26.0, *) {
            content.glassEffect(.regular.interactive(), in: shape)
        } else {
            content.background(.ultraThinMaterial, in: shape)
                .overlay(shape.strokeBorder(.white.opacity(0.15)))
        }
    }
}
