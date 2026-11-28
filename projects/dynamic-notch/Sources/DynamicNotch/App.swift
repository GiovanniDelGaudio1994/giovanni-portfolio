import AppKit
import LocalAuthentication
import QuartzCore
import UserNotifications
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
final class NotchController: NSObject, NSApplicationDelegate, UNUserNotificationCenterDelegate, ObservableObject {
    @Published private(set) var expanded = false
    @Published private(set) var pinned = false
    @Published private(set) var cameraInset: CGFloat = 0
    @Published private(set) var hardwareWidth: CGFloat = 0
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
        UNUserNotificationCenter.current().delegate = self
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
        guard inside || (!pinned && faceStatus == nil && !authenticating) else { return }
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

    func togglePin() {
        hoverTask?.cancel()
        pinned.toggle()
        if !pinned && !pointerInside { pointerChanged(false) }
    }

    private func setExpanded(_ expanded: Bool, animated: Bool = true) {
        guard expanded != self.expanded else { return }
        self.expanded = expanded
        if !expanded { pinned = false }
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
        let compactWidth = inset > 0 ? notchWidth + 86 : 122
        let width = min(screen.frame.width, expanded ? max(855, compactWidth) : compactWidth)
        let height = expanded ? max(30, inset + 9) + 163 : max(30, inset + 9)
        // Il margine superiore resta fisso durante l'intera animazione.
        let top = inset > 0 ? screen.frame.maxY : screen.visibleFrame.maxY
        let frame = NSRect(x: center - width / 2, y: top - height, width: width, height: height)
        self.cameraInset = inset
        self.hardwareWidth = inset > 0 ? notchWidth : 0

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

    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter,
                                            willPresent notification: UNNotification,
                                            withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void) {
        completionHandler([.banner, .sound])
    }

    func startPomodoro() {
        guard deadline == nil else { return }
        timerTask = Task { [weak self] in
            guard let self else { return }
            for phase in 0..<7 {
                let work = phase.isMultiple(of: 2)
                let minutes = work ? 25 : 5
                self.message = work ? "Pomodoro " + String(phase / 2 + 1) + " di 4" : "Pausa breve"
                self.deadline = Date().addingTimeInterval(Double(minutes * 60))
                do { try await Task.sleep(for: .seconds(minutes * 60)) } catch { return }
                NSSound.beep()
            }
            self.deadline = nil
            self.message = "Quattro Pomodori completati."
            self.timerTask = nil
        }
    }

    func toggleTimer(minutes: Int = 25) {
        if deadline != nil {
            timerTask?.cancel()
            timerTask = nil
            deadline = nil
            message = "Timer annullato."
            return
        }
        let duration = UInt64(minutes * 60)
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
    private enum Section { case board, actions, focus, files, calendar, stopwatch, tools }
    @State private var section: Section = .board
    @State private var files: [URL] = []
    @State private var dragActive = false
    @State private var tool: IslandTool = .mirror
    @State private var toolStatus = ""
    @State private var weekOffset = 0
    @State private var elapsed: TimeInterval = 0
    @State private var started: TimeInterval?
    @State private var focusMinutes = 25

    var body: some View {
        let topRadius: CGFloat = model.cameraInset > 0 ? 6 : 17
        let silhouette = UnevenRoundedRectangle(
            topLeadingRadius: topRadius, bottomLeadingRadius: 22,
            bottomTrailingRadius: 22, topTrailingRadius: topRadius,
            style: .continuous
        )
        return VStack(spacing: 0) {
            Button(action: model.toggleExpanded) {
                HStack(spacing: 0) {
                    Image(systemName: model.deadline == nil ? "sparkle" : "timer")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(.white.opacity(0.85))
                        .frame(maxWidth: .infinity)
                    Color.clear.frame(width: model.hardwareWidth)
                    Group {
                        if let deadline = model.deadline {
                            Text(timerInterval: min(Date(), deadline)...deadline, countsDown: true)
                                .monospacedDigit()
                                .lineLimit(1)
                                .minimumScaleFactor(0.7)
                        } else {
                            Image(systemName: model.expanded ? "chevron.up" : "chevron.down")
                        }
                    }
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(.white.opacity(0.8))
                    .frame(maxWidth: .infinity)
                }
                .padding(.horizontal, 6)
                .frame(height: max(30, model.cameraInset + 9))
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(model.expanded ? "Chiudi i controlli" : "Apri i controlli")

            if model.expanded {
                Group {
                    if let status = model.faceStatus {
                        scanFeedback(status)
                    } else {
                        VStack(alignment: .leading, spacing: 9) {
                            HStack(spacing: 6) {
                                sectionButton("Isola", selected: section == .board) { section = .board }
                                sectionButton("Azioni", selected: section == .actions) {
                                    section = .actions
                                }
                                sectionButton("Focus", selected: section == .focus) {
                                    section = .focus
                                }
                                sectionButton("File", selected: section == .files) {
                                    section = .files
                                }
                                sectionButton("Calendario", selected: section == .calendar) {
                                    section = .calendar
                                }
                                sectionButton("Crono", selected: section == .stopwatch) {
                                    section = .stopwatch
                                }
                                Menu("Utility") {
                                    ForEach(IslandTool.allCases, id: \.self) { item in
                                        Button(item.rawValue) {
                                            tool = item
                                            section = .tools
                                            toolStatus = ""
                                        }
                                    }
                                }
                                .fixedSize()
                                Spacer()
                                Button(action: model.togglePin) {
                                    Image(systemName: model.pinned ? "pin.fill" : "pin")
                                        .frame(width: 32, height: 24)
                                }
                                .buttonStyle(IslandControlStyle())
                                .accessibilityLabel(model.pinned ? "Sblocca pannello" : "Tieni aperto il pannello")
                            }
                            if section == .board {
                                WorkIsland(model: model) {
                                    tool = .system
                                    toolStatus = ""
                                    section = .tools
                                }
                            } else if section == .tools {
                                IslandToolView(tool: tool, status: $toolStatus)
                                if !toolStatus.isEmpty { Text(toolStatus).font(.caption2).lineLimit(2) }
                            } else if section == .calendar {
                                weekCalendar
                            } else if section == .stopwatch {
                                stopwatch
                            } else if section == .files {
                                fileShelf
                                Button("AirDrop dalla raccolta") {
                                    NSSharingService(named: .sendViaAirDrop)?.perform(withItems: files)
                                }
                                .disabled(files.isEmpty || NSSharingService(named: .sendViaAirDrop) == nil)
                            } else if section == .focus {
                                focusControls
                                Button("Pomodoro · 4 × 25 min") { model.startPomodoro() }
                                    .disabled(model.deadline != nil)
                            } else {
                                HStack(spacing: 7) {
                                    tile("Timer", icon: "timer") { section = .focus }
                                    tile("Volto", icon: "viewfinder", action: model.scanFace)
                                    tile("Verifica", icon: "lock.shield", action: model.authenticate)
                                        .disabled(model.authenticating)
                                    tile("Download", icon: "arrow.down.to.line") {
                                        model.openFolder(.downloadsDirectory)
                                    }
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
                .padding(.top, 3)
                .transition(reduceMotion ? .identity : .move(edge: .top).combined(with: .opacity))
            }
        }
        .foregroundStyle(.white)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .clipShape(silhouette)
        .background {
            ZStack(alignment: .top) {
                if #available(macOS 26.0, *) {
                    Color.clear.glassEffect(.regular.tint(.indigo.opacity(0.14)), in: silhouette)
                } else {
                    silhouette.fill(.ultraThinMaterial)
                }
                if model.cameraInset > 0 {
                    LinearGradient(colors: [.black, .black, .clear],
                                   startPoint: .top, endPoint: .bottom)
                        .frame(height: model.cameraInset + 8)
                }
            }
            .clipShape(silhouette)
            .allowsHitTesting(false)
        }
        .contentShape(silhouette)
        .overlay {
            if dragActive {
                silhouette.strokeBorder(.cyan.opacity(0.8), lineWidth: 2)
                    .allowsHitTesting(false)
            }
        }
        .dropDestination(for: URL.self) { urls, _ in
            let incoming = urls.filter(\.isFileURL).map(\.standardizedFileURL)
            guard !incoming.isEmpty else { return false }
            for url in incoming where !files.contains(url) { files.append(url) }
            section = .files
            if !model.expanded { model.toggleExpanded() }
            return true
        } isTargeted: { targeted in
            dragActive = targeted
            model.pointerChanged(targeted)
        }
        .onHover(perform: model.pointerChanged)
        .ignoresSafeArea()
        .preferredColorScheme(.dark)
        .animation(reduceMotion ? nil : .easeOut(duration: 0.16), value: model.expanded)
    }

    private var weekCalendar: some View {
        let calendar = Calendar.autoupdatingCurrent
        let today = Date()
        let week = calendar.date(byAdding: .weekOfYear, value: weekOffset, to: today) ?? today
        let start = calendar.dateInterval(of: .weekOfYear, for: week)?.start ?? week
        return VStack(spacing: 3) {
            HStack {
                Button { weekOffset -= 1 } label: { Image(systemName: "chevron.left") }
                    .accessibilityLabel("Settimana precedente")
                Spacer()
                Text(week.formatted(.dateTime.month(.wide).year())).font(.caption)
                Button("Oggi") { weekOffset = 0 }
                Spacer()
                Button { weekOffset += 1 } label: { Image(systemName: "chevron.right") }
                    .accessibilityLabel("Settimana successiva")
            }
            HStack {
                ForEach(0..<7, id: \.self) { offset in
                    if let day = calendar.date(byAdding: .day, value: offset, to: start) {
                        VStack(spacing: 1) {
                            Text(day.formatted(.dateTime.weekday(.abbreviated))).font(.caption2)
                            Text(day.formatted(.dateTime.day())).font(.caption.bold())
                        }
                        .frame(maxWidth: .infinity)
                        .background(calendar.isDateInToday(day) ? Color.indigo : .clear,
                                    in: RoundedRectangle(cornerRadius: 7))
                    }
                }
            }
        }
        .buttonStyle(.plain)
    }

    private var stopwatch: some View {
        HStack(spacing: 12) {
            if let started {
                TimelineView(.periodic(from: .now, by: 1)) { _ in
                    stopwatchText(elapsed + ProcessInfo.processInfo.systemUptime - started)
                }
            } else {
                stopwatchText(elapsed)
            }
            Spacer()
            Button(started == nil ? "Avvia" : "Pausa") {
                let now = ProcessInfo.processInfo.systemUptime
                if let start = started {
                    elapsed += now - start
                    started = nil
                } else {
                    started = now
                }
            }
            Button("Azzera") {
                started = nil
                elapsed = 0
            }
        }
        .frame(height: 57)
    }

    private func stopwatchText(_ seconds: TimeInterval) -> some View {
        let value = max(0, Int(seconds))
        return Text(String(format: "%02d:%02d:%02d", value / 3600, value / 60 % 60, value % 60))
            .font(.title3.monospacedDigit())
    }

    @ViewBuilder
    private var fileShelf: some View {
        if files.isEmpty {
            Label("Trascina qui file dal Finder", systemImage: "tray.and.arrow.down")
                .font(.caption)
                .foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, minHeight: 57)
        } else {
            ScrollView {
                VStack(alignment: .leading, spacing: 4) {
                    ForEach(files, id: \.self) { url in
                        HStack {
                            Button {
                                NSWorkspace.shared.activateFileViewerSelecting([url])
                            } label: {
                                Label(url.lastPathComponent, systemImage: "doc")
                                    .font(.caption)
                                    .lineLimit(1)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                            }
                            .help(url.path)
                            Button {
                                files.removeAll { $0 == url }
                            } label: {
                                Image(systemName: "minus.circle")
                            }
                            .accessibilityLabel("Rimuovi dalla raccolta")
                        }
                        .buttonStyle(.plain)
                        .padding(4)
                    }
                }
            }
            .frame(height: 57)
        }
    }

    private var focusControls: some View {
        HStack(spacing: 7) {
            ForEach([5, 15, 25], id: \.self) { minutes in
                sectionButton("\(minutes) min", selected: focusMinutes == minutes) {
                    focusMinutes = minutes
                }
                .disabled(model.deadline != nil)
            }
            Spacer()
            Button(model.deadline == nil ? "Avvia" : "Ferma") {
                model.toggleTimer(minutes: focusMinutes)
            }
            .font(.caption.weight(.semibold))
            .padding(.horizontal, 12)
            .frame(height: 34)
            .buttonStyle(IslandControlStyle())
        }
        .frame(minHeight: 57)
    }

    private func sectionButton(
        _ title: String, selected: Bool, action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            Text(title)
                .font(.caption.weight(.medium))
                .padding(.horizontal, 9)
                .frame(height: 24)
        }
        .buttonStyle(IslandControlStyle(selected: selected))
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    private func scanFeedback(_ status: FaceStatus) -> some View {
        VStack(spacing: 7) {
            ZStack {
                Circle().strokeBorder(status.tint.opacity(0.55), lineWidth: 1)
                if status == .scanning && !reduceMotion {
                    TimelineView(.animation) { tick in
                        let phase = tick.date.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: 1.2) / 1.2
                        Circle().trim(from: 0, to: 0.38)
                            .stroke(status.tint, style: StrokeStyle(lineWidth: 3, lineCap: .round))
                            .rotationEffect(.degrees(phase * 360))
                    }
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
        .buttonStyle(IslandControlStyle())
        .modifier(HoverRelief())
    }
}

private struct HoverRelief: ViewModifier {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var hovered = false
    func body(content: Content) -> some View {
        content
            .rotation3DEffect(.degrees(hovered && !reduceMotion ? 4 : 0), axis: (x: 1, y: -0.4, z: 0))
            .shadow(color: .indigo.opacity(hovered ? 0.36 : 0), radius: 4, y: 2)
            .animation(reduceMotion ? nil : .easeOut(duration: 0.14), value: hovered)
            .onHover { hovered = $0 }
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

private struct IslandControlStyle: ButtonStyle {
    var selected = false

    func makeBody(configuration: Configuration) -> some View {
        let shape = RoundedRectangle(cornerRadius: 10, style: .continuous)
        let label = configuration.label
            .background(.white.opacity(selected || configuration.isPressed ? 0.22 : 0.07), in: shape)

        if #available(macOS 26.0, *) {
            label.glassEffect(.regular.interactive(), in: shape)
        } else {
            label.overlay {
                shape.strokeBorder(.white.opacity(0.12)).allowsHitTesting(false)
            }
        }
    }
}
