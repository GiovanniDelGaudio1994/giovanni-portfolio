import AppKit
import LocalAuthentication
import SwiftUI

@main
struct DynamicNotchApp: App {
    @NSApplicationDelegateAdaptor(NotchController.self) private var controller

    var body: some Scene {
        MenuBarExtra("Dynamic Notch", systemImage: "rectangle.topthird.inset.filled") {
            Button("Mostra o nascondi la notch") { controller.toggleVisibility() }
            Divider()
            Button("Esci") { NSApp.terminate(nil) }
                .keyboardShortcut("q")
        }
    }
}

@MainActor
final class NotchController: NSObject, NSApplicationDelegate, ObservableObject {
    @Published private(set) var expanded = false
    @Published private(set) var deadline: Date?
    @Published private(set) var scanning = false
    @Published private(set) var authenticating = false
    @Published private(set) var message = ""
    private var panel: NSPanel?
    private var timerTask: Task<Void, Never>?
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
        panel.contentView = NSHostingView(rootView: NotchView(model: self))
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
            collapse()
            panel.orderOut(nil)
        } else {
            position()
            panel.orderFrontRegardless()
        }
    }

    func toggleExpanded() {
        if expanded {
            collapse()
        } else {
            expanded = true
            position()
        }
    }

    private func collapse() {
        expanded = false
        position()
    }

    private func position() {
        guard let panel,
              let screen = NSScreen.screens.first(where: { $0.safeAreaInsets.top > 0 })
                ?? NSScreen.main else { return }

        let left = screen.auxiliaryTopLeftArea?.maxX
        let right = screen.auxiliaryTopRightArea?.minX
        let center = left.flatMap { x in right.map { (x + $0) / 2 } } ?? screen.frame.midX
        let notchWidth = left.flatMap { x in right.map { $0 - x } } ?? 170
        let width = expanded ? max(348, notchWidth) : max(140, notchWidth)
        let height: CGFloat = expanded ? 216 : 26
        let top = screen.frame.maxY - max(screen.safeAreaInsets.top,
                                           screen.frame.maxY - screen.visibleFrame.maxY)
        panel.setFrame(NSRect(x: center - width / 2, y: top - height,
                              width: width, height: height), display: true)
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
        scanning = true
        message = "Scansione in corso…"
        camera.scan { [weak self] result in
            Task { @MainActor in
                self?.scanning = false
                self?.message = result
            }
        }
    }

    func authenticate() {
        guard !authenticating else { return }
        authenticating = true
        let context = LAContext()
        Task {
            defer { authenticating = false }
            do {
                let verified = try await context.evaluatePolicy(
                    .deviceOwnerAuthenticationWithBiometrics,
                    localizedReason: "Verifica la biometria nella Dynamic Notch"
                )
                message = verified ? "Touch ID verificato." : "Verifica annullata."
            } catch {
                message = "Touch ID non disponibile o verifica interrotta."
            }
        }
    }

    func openDownloads() {
        guard let url = FileManager.default.urls(for: .downloadsDirectory, in: .userDomainMask).first,
              NSWorkspace.shared.open(url) else {
            message = "Impossibile aprire Download."
            return
        }
    }
}

struct NotchView: View {
    @ObservedObject var model: NotchController
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        VStack(spacing: 0) {
            Button {
                model.toggleExpanded()
            } label: {
                HStack(spacing: 8) {
                    Image(systemName: model.scanning ? "camera.fill" : "chevron.compact.down")
                        .rotationEffect(.degrees(model.expanded && !model.scanning ? 180 : 0))
                    if let deadline = model.deadline {
                        Text(timerInterval: min(Date(), deadline)...deadline, countsDown: true)
                            .monospacedDigit()
                    }
                }
                .font(.caption.weight(.semibold))
                .frame(maxWidth: .infinity)
                .frame(height: 26)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(model.expanded ? "Chiudi la notch" : "Apri la notch")

            if model.expanded {
                VStack(alignment: .leading, spacing: 10) {
                    Text("Azioni rapide").font(.headline)
                    HStack(spacing: 8) {
                        tile(model.deadline == nil ? "Focus 25 min" : "Ferma timer",
                             icon: "timer", action: model.toggleTimer)
                        tile("Volto", icon: "viewfinder", action: model.scanFace)
                            .disabled(model.scanning)
                        tile("Touch ID", icon: "touchid", action: model.authenticate)
                            .disabled(model.authenticating)
                        tile("Download", icon: "folder", action: model.openDownloads)
                    }
                    Text(model.message.isEmpty ? "Volto · rilevamento locale" : model.message)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(2)
                }
                .padding(14)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                .transition(.opacity)
            }
        }
        .foregroundStyle(.white)
        .background {
            RoundedRectangle(cornerRadius: model.expanded ? 22 : 11)
                .fill(.black.opacity(model.expanded ? 0.82 : 1))
        }
        .preferredColorScheme(.dark)
        .animation(reduceMotion ? nil : .easeOut(duration: 0.18), value: model.expanded)
    }

    private func tile(_ title: String, icon: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(spacing: 7) {
                Image(systemName: icon).font(.system(size: 17))
                Text(title).font(.caption2)
            }
            .frame(maxWidth: .infinity)
            .frame(height: 64)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .modifier(GlassTile())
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
