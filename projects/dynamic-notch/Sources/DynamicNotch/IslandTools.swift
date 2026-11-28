import AppKit
import FanSensors
import AVFoundation
import PDFKit
import SwiftUI
import UniformTypeIdentifiers
import UserNotifications

enum IslandTool: String, CaseIterable {
    case mirror = "Specchio", convert = "Converti", reminder = "Promemoria"
    case media = "Musica", system = "Sistema"
}

struct IslandToolView: View {
    let tool: IslandTool
    @Binding var status: String
    @State private var player = "com.apple.Music"
    @State private var lyrics = ""
    @State private var minutes = 10
    @State private var format = "TXT"
    @State private var reading = ""
    @State private var converting = false
    private let players = [("Musica", "com.apple.Music"), ("Spotify", "com.spotify.client")]

    var body: some View {
        VStack(spacing: 6) {
            switch tool {
            case .mirror:
                MirrorCamera().frame(height: 85)
            case .convert:
                HStack {
                    Picker("Destinazione", selection: $format) {
                        ForEach(["TXT", "PDF", "MP4"], id: \.self) { Text($0) }
                    }
                    Button(converting ? "Conversione…" : "Scegli file…") { convert() }
                        .disabled(converting)
                }
            case .reminder:
                HStack {
                    Stepper("Tra \(minutes) min", value: $minutes, in: 1...180)
                    Button("Ricordami una pausa") { scheduleReminder() }
                }
            case .media:
                let installed = players.filter { NSWorkspace.shared.urlForApplication(withBundleIdentifier: $0.1) != nil }
                HStack {
                    Picker("Lettore", selection: $player) {
                        ForEach(installed, id: \.1) { item in Text(item.0).tag(item.1) }
                    }
                    Button("Play / Pausa") { send("playpause") }
                    Button("Testo") { send("get lyrics of current track") }
                        .disabled(player != "com.apple.Music")
                }
                .disabled(installed.isEmpty)
                .onAppear {
                    if !installed.contains(where: { $0.1 == player }), let first = installed.first {
                        player = first.1
                    }
                }
                .onChange(of: player) { _, _ in lyrics = "" }
                if !lyrics.isEmpty { ScrollView { Text(lyrics).font(.caption) }.frame(height: 46) }
            case .system:
                Text(reading).font(.caption.monospacedDigit())
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .task {
                        var previous = IslandMetrics.cpuTicks()
                        while !Task.isCancelled {
                            let current = IslandMetrics.cpuTicks()
                            let total = current.0 - previous.0
                            let cpu = total > 0 ? String(format: "%.0f%%", 100 * (1 - (current.1 - previous.1) / total)) : "…"
                            previous = current
                            let disk = try? URL(fileURLWithPath: NSHomeDirectory()).resourceValues(forKeys: [.volumeAvailableCapacityKey])
                            let free = disk?.volumeAvailableCapacity.map { ByteCountFormatter.string(fromByteCount: Int64($0), countStyle: .file) } ?? "n/d"
                            let ram = ByteCountFormatter.string(fromByteCount: Int64(ProcessInfo.processInfo.physicalMemory), countStyle: .memory)
                            let fans = (0..<2).compactMap { index -> String? in
                                let rpm = notch_fan_rpm(UInt32(index))
                                return rpm < 0 ? nil : "F" + String(index + 1) + " " + String(Int(rpm)) + " RPM"
                            }
                            let fanLabel = fans.isEmpty ? "RPM non disponibili" : fans.joined(separator: " · ")
                            reading = "CPU \(cpu)   ·   RAM attiva \(IslandMetrics.activeRAM()) / \(ram)\nDisco libero \(free)   ·   \(fanLabel)"
                            do { try await Task.sleep(for: .seconds(2)) } catch { return }
                        }
                    }
                Button("Apri Monitoraggio Attività") {
                    if let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.apple.ActivityMonitor") {
                        NSWorkspace.shared.open(url)
                    }
                }
            }
        }
        .font(.caption)
    }

    private func send(_ command: String) {
        guard players.contains(where: { $0.1 == player }) else { return }
        let source = "tell application id \"\(player)\" to \(command)"
        var error: NSDictionary?
        let result = NSAppleScript(source: source)?.executeAndReturnError(&error)
        if command.hasPrefix("get") {
            let text = result?.stringValue ?? ""
            lyrics = text.isEmpty || text == "missing value" ? "Testo non disponibile per questo brano." : text
        }
        status = error == nil ? "" : "Controlla il lettore e i permessi di Automazione."
    }

    private func scheduleReminder() {
        let delay = Double(minutes * 60)
        Task {
            do {
                let center = UNUserNotificationCenter.current()
                guard try await center.requestAuthorization(options: [.alert, .sound]) else {
                    status = "Consenti le notifiche nelle impostazioni."; return
                }
                let content = UNMutableNotificationContent()
                content.title = "Dynamic Notch"
                content.body = "È il momento della tua pausa."
                content.sound = .default
                let trigger = UNTimeIntervalNotificationTrigger(timeInterval: delay, repeats: false)
                try await center.add(UNNotificationRequest(identifier: UUID().uuidString, content: content, trigger: trigger))
                status = "Pausa programmata tra \(Int(delay / 60)) min."
            } catch { status = error.localizedDescription }
        }
    }

    private func convert() {
        let target = format
        let panel = NSOpenPanel()
        panel.allowedContentTypes = target == "MP4" ? [.movie] : target == "PDF" ? [.image] : [.pdf, .rtf, .plainText]
        guard panel.runModal() == .OK, let source = panel.url else { return }
        let save = NSSavePanel()
        save.allowedContentTypes = [target == "MP4" ? .mpeg4Movie : target == "PDF" ? .pdf : .plainText]
        save.nameFieldStringValue = source.deletingPathExtension().lastPathComponent + "-convertito." + target.lowercased()
        guard save.runModal() == .OK, let destination = save.url,
              source.standardizedFileURL != destination.standardizedFileURL else { return }
        converting = true
        Task {
            defer { converting = false }
            do {
                try await Task.detached(priority: .utility) {
                    switch target {
                    case "MP4":
                        let asset = AVURLAsset(url: source)
                        guard let exporter = AVAssetExportSession(asset: asset, presetName: AVAssetExportPresetHighestQuality),
                              exporter.supportedFileTypes.contains(.mp4) else { throw CocoaError(.fileReadUnsupportedScheme) }
                        let temporary = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".mp4")
                        defer { try? FileManager.default.removeItem(at: temporary) }
                        exporter.outputURL = temporary
                        exporter.outputFileType = .mp4
                        await exporter.export()
                        guard exporter.status == .completed else { throw exporter.error ?? CocoaError(.fileWriteUnknown) }
                        try Data(contentsOf: temporary, options: .mappedIfSafe).write(to: destination, options: .atomic)
                    case "PDF":
                        guard let image = NSImage(contentsOf: source), let page = PDFPage(image: image) else { throw CocoaError(.fileReadCorruptFile) }
                        let doc = PDFDocument()
                        doc.insert(page, at: 0)
                        guard let bytes = doc.dataRepresentation() else { throw CocoaError(.fileWriteUnknown) }
                        try bytes.write(to: destination, options: .atomic)
                    default:
                        let text: String
                        if source.pathExtension.lowercased() == "pdf" {
                            guard let value = PDFDocument(url: source)?.string, !value.isEmpty else { throw CocoaError(.fileReadCorruptFile) }
                            text = value
                        } else {
                            text = try NSAttributedString(url: source, options: [:], documentAttributes: nil).string
                        }
                        try Data(text.utf8).write(to: destination, options: .atomic)
                    }
                }.value
                status = "Salvato: " + destination.lastPathComponent
            } catch { status = "Conversione: " + error.localizedDescription }
        }
    }
}

private struct MirrorCamera: NSViewRepresentable {
    final class Coordinator {
        let session = AVCaptureSession()
        let queue = DispatchQueue(label: "DynamicNotch.mirror")
        var active = true
    }
    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeNSView(context: Context) -> NSView {
        let view = NSView()
        let camera = context.coordinator
        let preview = AVCaptureVideoPreviewLayer(session: camera.session)
        preview.videoGravity = .resizeAspect
        view.wantsLayer = true
        view.layer = preview
        AVCaptureDevice.requestAccess(for: .video) { allowed in
            camera.queue.async {
                guard allowed, camera.active, let device = AVCaptureDevice.default(for: .video),
                      let input = try? AVCaptureDeviceInput(device: device), camera.session.canAddInput(input) else { return }
                camera.session.addInput(input)
                if camera.session.canSetSessionPreset(.vga640x480) { camera.session.sessionPreset = .vga640x480 }
                if let connection = preview.connection, connection.isVideoMirroringSupported {
                    connection.automaticallyAdjustsVideoMirroring = false
                    connection.isVideoMirrored = true
                }
                camera.session.startRunning()
            }
        }
        return view
    }
    func updateNSView(_ view: NSView, context: Context) {}
    static func dismantleNSView(_ view: NSView, coordinator: Coordinator) {
        coordinator.queue.async {
            coordinator.active = false
            if coordinator.session.isRunning { coordinator.session.stopRunning() }
        }
    }
}

enum IslandMetrics {
    static func activeRAM() -> String {
        var stats = vm_statistics64_data_t()
        let capacity = MemoryLayout.size(ofValue: stats) / MemoryLayout<integer_t>.size
        var count = mach_msg_type_number_t(capacity)
        let result = withUnsafeMutablePointer(to: &stats) {
            $0.withMemoryRebound(to: integer_t.self, capacity: capacity) {
                host_statistics64(mach_host_self(), HOST_VM_INFO64, $0, &count)
            }
        }
        guard result == KERN_SUCCESS else { return "n/d" }
        let bytes = Int64(stats.active_count) * Int64(getpagesize())
        return ByteCountFormatter.string(fromByteCount: bytes, countStyle: .memory)
    }

    static func cpuTicks() -> (Double, Double) {
        var info = host_cpu_load_info_data_t()
        var count = mach_msg_type_number_t(MemoryLayout.size(ofValue: info) / MemoryLayout<integer_t>.size)
        let capacity = Int(count)
        let result = withUnsafeMutablePointer(to: &info) {
            $0.withMemoryRebound(to: integer_t.self, capacity: capacity) {
                host_statistics(mach_host_self(), HOST_CPU_LOAD_INFO, $0, &count)
            }
        }
        guard result == KERN_SUCCESS else { return (0, 0) }
        let ticks = info.cpu_ticks
        return (Double(ticks.0) + Double(ticks.1) + Double(ticks.2) + Double(ticks.3), Double(ticks.2))
    }

}
