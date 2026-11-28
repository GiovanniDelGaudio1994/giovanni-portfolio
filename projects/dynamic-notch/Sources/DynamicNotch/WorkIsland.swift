import AppKit
import EventKit
import IOKit.ps
import SwiftUI

struct WorkIsland: View {
    @ObservedObject var model: NotchController
    let showSystem: () -> Void
    @State private var sessionMinutes = 25
    @State private var battery: Int?
    @State private var cpu: Double?
    @State private var ram = "…"
    @State private var agenda = "Mostra impegni"
    @State private var eventStore = EKEventStore()
    @AppStorage("workIslandPlayer") private var player = "com.apple.Music"
    @State private var title = "In riproduzione"
    @State private var artist = ""
    @State private var artwork: NSImage?
    @State private var outputVolume = 0.0
    @State private var playerVolume = 0.0
    @State private var error = ""
    @State private var playerVolumeAvailable = false

    private let players = ["com.apple.Music", "com.spotify.client"]

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(alignment: .center, spacing: 12) {
                card {
                    HStack {
                        Group {
                            if let artwork {
                                Image(nsImage: artwork).resizable().scaledToFill()
                            } else {
                                Image(systemName: "music.note").font(.title2)
                            }
                        }
                        .frame(width: 44, height: 44).clipped()
                        .background(.indigo.opacity(0.28), in: RoundedRectangle(cornerRadius: 8))
                        VStack(alignment: .leading) {
                            Menu(player == "com.apple.Music" ? "Musica" : "Spotify") {
                                ForEach(players, id: \.self) { id in
                                    if NSWorkspace.shared.urlForApplication(withBundleIdentifier: id) != nil {
                                        Button(id == "com.apple.Music" ? "Musica" : "Spotify") {
                                            player = id
                                            refreshPlayer()
                                        }
                                    }
                                }
                            }
                            Text(title).font(.caption.bold()).lineLimit(1)
                            Text(artist).font(.caption2).lineLimit(1)
                        }
                    }
                    HStack {
                        transport("backward.fill", "Brano precedente", "previous track")
                        transport("playpause.fill", "Riproduci o sospendi", "playpause")
                        transport("forward.fill", "Brano successivo", "next track")
                        Button { refreshPlayer() } label: { Image(systemName: "arrow.clockwise") }
                            .help("Aggiorna brano e copertina")
                    }
                }.frame(width: 180)
                card {
                    Text("Focus").font(.caption.bold())
                    if let end = model.deadline {
                        Text(timerInterval: min(Date(), end)...end, countsDown: true)
                            .font(.title2.monospacedDigit()).foregroundStyle(.orange)
                    } else {
                        Picker("Durata", selection: $sessionMinutes) {
                            Text("25 min").tag(25)
                            Text("5 min").tag(5)
                        }.labelsHidden()
                    }
                    Button(model.deadline == nil ? "Avvia timer" : "Ferma timer") {
                        model.toggleTimer(minutes: sessionMinutes)
                    }
                }.frame(width: 105)
                card {
                    Text("Audio").font(.caption.bold())
                    volumeRow("Mac", value: $outputVolume) {
                        _ = script("set volume output volume " + String(Int(outputVolume)))
                    }
                    volumeRow("Player", value: $playerVolume) {
                        _ = command("set sound volume to " + String(Int(playerVolume)))
                    }.disabled(!playerVolumeAvailable)
                }.frame(width: 145)
                card {
                    Label("Batteria", systemImage: "battery.75percent")
                    Text(battery.map { "\($0)%" } ?? "n/d").font(.title3.monospacedDigit())
                }.frame(width: 70)
                card {
                    Button("Sistema", action: showSystem)
                    Text(cpu.map { "CPU " + String(Int($0 * 100)) + "%" } ?? "CPU …")
                    ProgressView(value: cpu ?? 0).tint(.mint)
                    Text("RAM " + ram).lineLimit(1)
                }.frame(width: 86)
                card {
                    Text(Date.now.formatted(.dateTime.weekday(.wide).day().month(.abbreviated)))
                        .font(.caption.bold())
                    Button { Task { await loadAgenda() } } label: {
                        Label(agenda, systemImage: "calendar").lineLimit(2)
                    }.help("Leggi o aggiorna il prossimo evento di oggi")
                }.frame(width: 145)
            }
            .padding(.horizontal, 3)
        }
        .overlay(alignment: .bottomLeading) {
            if !error.isEmpty {
                Button(error) { error = "" }.font(.caption2).background(.black)
            }
        }
        .task {
            if !players.contains(player) { player = players[0] }
            if let running = players.first(where: { !NSRunningApplication.runningApplications(withBundleIdentifier: $0).isEmpty }),
               NSRunningApplication.runningApplications(withBundleIdentifier: player).isEmpty { player = running }
            outputVolume = Double(script("output volume of (get volume settings)")?.int32Value ?? 0)
            var previous = IslandMetrics.cpuTicks()
            while !Task.isCancelled {
                battery = Self.batteryLevel()
                ram = IslandMetrics.activeRAM()
                do { try await Task.sleep(for: .seconds(3)) } catch { return }
                let current = IslandMetrics.cpuTicks()
                let total = current.0 - previous.0
                cpu = total > 0 ? min(1, max(0, 1 - (current.1 - previous.1) / total)) : nil
                previous = current
            }
        }
    }

    private func card<C: View>(@ViewBuilder _ content: () -> C) -> some View {
        VStack(alignment: .leading, spacing: 6, content: content)
            .frame(maxWidth: .infinity, minHeight: 89, alignment: .leading)
            .font(.caption).buttonStyle(.borderless)
    }

    private func volumeRow(_ label: String, value: Binding<Double>, commit: @escaping () -> Void) -> some View {
        HStack {
            Text(label).frame(width: 32, alignment: .leading)
            Slider(value: value, in: 0...100, onEditingChanged: { if !$0 { commit() } })
                .accessibilityLabel(label)
        }
    }

    private func transport(_ icon: String, _ label: String, _ action: String) -> some View {
        Button { if command(action) != nil { refreshPlayer() } } label: { Image(systemName: icon) }
            .accessibilityLabel(label)
    }

    private func script(_ source: String) -> NSAppleEventDescriptor? {
        var failure: NSDictionary?
        let result = NSAppleScript(source: source)?.executeAndReturnError(&failure)
        return failure == nil ? result : nil
    }

    private func command(_ action: String) -> NSAppleEventDescriptor? {
        guard players.contains(player),
              NSWorkspace.shared.urlForApplication(withBundleIdentifier: player) != nil else {
            error = "Lettore non installato"; return nil
        }
        let result = script("tell application id \"\(player)\" to " + action)
        error = result == nil ? "Controlla il lettore e i permessi Automazione" : ""
        return result
    }

    private func refreshPlayer() {
        title = command("get name of current track")?.stringValue ?? "Nessun brano"
        artist = command("get artist of current track")?.stringValue ?? ""
        let volume = command("get sound volume")
        playerVolumeAvailable = volume != nil
        playerVolume = Double(volume?.int32Value ?? 0)
        artwork = nil
        if player == "com.apple.Music", let data = script("tell application id \"com.apple.Music\" to get raw data of artwork 1 of current track")?.data {
            artwork = NSImage(data: data)
        }
    }

    private func loadAgenda() async {
        do {
            guard try await eventStore.requestFullAccessToEvents() else { agenda = "Accesso negato"; return }
            let now = Date()
            guard let end = Calendar.current.dateInterval(of: .day, for: now)?.end else { return }
            let predicate = eventStore.predicateForEvents(withStart: now, end: end, calendars: nil)
            let event = eventStore.events(matching: predicate).min { $0.startDate < $1.startDate }
            agenda = event?.title ?? "Nessun impegno oggi"
        } catch { agenda = "Calendario non disponibile" }
    }

    private static func batteryLevel() -> Int? {
        guard let snapshot = IOPSCopyPowerSourcesInfo()?.takeRetainedValue(),
              let sources = IOPSCopyPowerSourcesList(snapshot)?.takeRetainedValue() as? [CFTypeRef] else { return nil }
        for source in sources {
            guard let info = IOPSGetPowerSourceDescription(snapshot, source)?.takeUnretainedValue() as? [String: Any],
                  info["Type"] as? String == "InternalBattery",
                  let current = info["Current Capacity"] as? Int,
                  let maximum = info["Max Capacity"] as? Int, maximum > 0 else { continue }
            return current * 100 / maximum
        }
        return nil
    }
}
