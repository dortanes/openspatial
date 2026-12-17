import SafariServices
import ServiceManagement
import SwiftUI

enum SettingsPane: String, Identifiable {
    case general, sound, effects, speakers, room, head, headTracking, permissions, about

    /// The sidebar in the order sound travels: the app, what it does to the sound, the space it is heard in, the system.
    static let groups: [[SettingsPane]] = [[.general], [.sound, .effects, .speakers], [.room, .head, .headTracking], [.permissions, .about]]

    var id: Self { self }

    var title: LocalizedStringKey {
        switch self {
        case .general: "settings.general"
        case .sound: "settings.sound"
        case .effects: "settings.effects"
        case .speakers: "settings.speakers"
        case .room: "settings.sound.room"
        case .head: "settings.head"
        case .headTracking: "settings.tracking"
        case .permissions: "settings.permissions"
        case .about: "settings.about"
        }
    }

    var symbol: String {
        switch self {
        case .general: "gearshape"
        case .sound: "speaker.wave.2"
        case .effects: "slider.horizontal.3"
        case .speakers: "hifispeaker.2"
        case .room: "cube.transparent"
        case .head: "ear"
        case .headTracking: "face.smiling"
        case .permissions: "hand.raised"
        case .about: "info.circle"
        }
    }
}

/// Settings grouped by category: the categories on the left, the chosen one on the right.
struct SettingsView: View {
    static let windowID = "settings"

    @ObservedObject var model: Model
    /// Not observed here: only the panes that show live values redraw with them.
    let live: LiveState
    @AppStorage("settingsPane") private var pane = SettingsPane.sound.rawValue

    var body: some View {
        // The panes are reached only through the sidebar, so it stays open.
        NavigationSplitView(columnVisibility: .constant(.all)) {
            List(selection: selection) {
                ForEach(SettingsPane.groups, id: \.self) { group in
                    Section {
                        ForEach(group) { Label($0.title, systemImage: $0.symbol).tag($0) }
                    }
                }
            }
            .navigationSplitViewColumnWidth(min: 170, ideal: 190)
            .toolbar(removing: .sidebarToggle)
        } detail: {
            switch SettingsPane(rawValue: pane) ?? .sound {
            case .general: GeneralPane()
            case .sound: SoundPane(model: model)
            case .effects: EffectsPane(model: model)
            case .speakers: SpeakersPane(model: model, live: live)
            case .room: RoomPane(model: model)
            case .head: HeadPane(model: model, live: live)
            case .headTracking: HeadTrackingPane(model: model, live: live)
            case .permissions: PermissionsPane()
            case .about: AboutPane()
            }
        }
        .frame(minWidth: 680, minHeight: 480)
        .showsInDock()
    }

    private var selection: Binding<SettingsPane?> {
        Binding(get: { SettingsPane(rawValue: pane) }, set: { pane = ($0 ?? .sound).rawValue })
    }
}

private struct GeneralPane: View {
    /// Owned by macOS: the user can also change it in System Settings > General > Login Items.
    @State private var launch = SMAppService.mainApp.status
    @State private var launchError: String?

    var body: some View {
        Form {
            Section {
                Toggle(isOn: Binding(get: { launch == .enabled || launch == .requiresApproval }, set: setLaunch)) {
                    Text("settings.general.launch")
                    if let launchError {
                        Text(verbatim: launchError).foregroundStyle(.orange)
                    } else if launch == .requiresApproval {
                        Text("settings.general.launch.approval")
                    } else {
                        Text("settings.general.launch.detail")
                    }
                }
                if launch == .requiresApproval {
                    Button("settings.general.launch.openSettings") { SMAppService.openSystemSettingsLoginItems() }
                }
            }
        }
        .formStyle(.grouped)
        .navigationTitle(SettingsPane.general.title)
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            launch = SMAppService.mainApp.status
        }
    }

    private func setLaunch(_ on: Bool) {
        do {
            if on {
                try SMAppService.mainApp.register()
            } else {
                try SMAppService.mainApp.unregister()
            }
            launchError = nil
        } catch {
            launchError = error.localizedDescription
        }
        launch = SMAppService.mainApp.status
    }
}

private struct SoundPane: View {
    @ObservedObject var model: Model

    var body: some View {
        Form {
            Section {
                Picker("settings.sound.output", selection: $model.outputDeviceID) {
                    ForEach(model.outputDevices) { Text(verbatim: $0.name).tag($0.id) }
                }
                if model.driverDeviceID == 0 {
                    Text("notice.noDriver").foregroundStyle(.secondary)
                }
            }
            Section {
                NetflixRow()
            }
            Section {
                Toggle(isOn: $model.fillSpeakers) {
                    Text("settings.sound.fill")
                    Text("settings.sound.fill.detail")
                }
                Toggle(isOn: $model.separateStems) {
                    Text(Image(systemName: "sparkles")).foregroundStyle(AIStyle.gradient) + Text(verbatim: " ") + Text("settings.sound.separate")
                    separationDetail
                }
                .disabled(!model.fillSpeakers)
                if model.separateStems {
                    Picker(selection: $model.separationDelay) {
                        ForEach(SeparationDelay.allCases, id: \.self) { Text($0.title).tag($0) }
                    } label: {
                        Text("settings.sound.separate.delay")
                        Text("settings.sound.separate.delay.detail")
                    }
                    .pickerStyle(.segmented)
                    .disabled(!model.fillSpeakers)
                }
            }
        }
        .formStyle(.grouped)
        .navigationTitle(SettingsPane.sound.title)
    }

    private var separationDetail: Text {
        switch model.separation {
        case .off, .on: Text("settings.sound.separate.detail")
        case .downloading(let fraction): Text("settings.sound.separate.downloading \(Int(fraction * 100))")
        case .starting: Text("settings.sound.separate.starting")
        case .failed(let message): Text(verbatim: message).foregroundStyle(.orange)
        }
    }
}

/// Effects in the order they process the sound: loudness and voice first, then tone, then volume and its ceiling.
private struct EffectsPane: View {
    @ObservedObject var model: Model

    var body: some View {
        Form {
            Section {
                Toggle(isOn: $model.stabilizer) {
                    Text("settings.effects.stabilizer")
                    Text("settings.effects.stabilizer.detail")
                }
                Toggle(isOn: $model.voiceBooster) {
                    Text("settings.effects.voiceBooster")
                    Text("settings.effects.voiceBooster.detail")
                }
                if model.voiceBooster {
                    Picker("settings.effects.voiceBooster.level", selection: $model.voiceBoostAutomatic) {
                        Text("settings.effects.voiceBooster.automatic").tag(true)
                        Text("settings.effects.voiceBooster.manual").tag(false)
                    }
                    .pickerStyle(.segmented)
                    if !model.voiceBoostAutomatic {
                        LabeledContent("settings.effects.voiceBooster.boost \(model.voiceBoost, specifier: "%+.1f")") {
                            Slider(value: $model.voiceBoost, in: 0...12, step: 0.5)
                        }
                    }
                }
            }
            Section {
                Toggle(isOn: $model.toneShaping) {
                    Text("settings.tone.enabled")
                    Text("settings.tone.detail")
                }
                if model.toneShaping {
                    BandControls(title: "settings.tone.upper", band: $model.upperBand, range: 1000...12000)
                    BandControls(title: "settings.tone.lower", band: $model.lowerBand, range: 150...1500)
                }
            }
            Section {
                LabeledContent {
                    Slider(value: $model.gain, in: 0...12, step: 0.5)
                } label: {
                    Text("settings.effects.gain \(model.gain, specifier: "%+.1f")")
                    Text("settings.effects.gain.detail")
                }
                Toggle(isOn: $model.limiter) {
                    Text("settings.effects.limiter")
                    Text("settings.effects.limiter.detail")
                }
            }
        }
        .formStyle(.grouped)
        .navigationTitle(SettingsPane.effects.title)
    }
}

private struct RoomPane: View {
    @ObservedObject var model: Model

    var body: some View {
        Form {
            Section {
                Picker(selection: $model.room) {
                    ForEach(Room.allCases, id: \.self) { Text($0.title).tag($0) }
                } label: {
                    Text("settings.sound.room")
                    roomDetail
                }
                LabeledContent("settings.sound.roomReverb \(Int((model.roomReverb * 100).rounded()))") {
                    Slider(value: $model.roomReverb, in: 0...1)
                }
                .disabled(model.room == .none)
            }
        }
        .formStyle(.grouped)
        .navigationTitle(SettingsPane.room.title)
    }

    private var roomDetail: Text {
        switch model.roomStatus {
        case .ready: Text("settings.sound.room.detail")
        case .downloading(let fraction): Text("settings.sound.room.downloading \(Int(fraction * 100))")
        case .loading: Text("settings.sound.room.loading")
        case .failed(let message): Text(verbatim: message).foregroundStyle(.orange)
        }
    }
}

/// Choosing whose ears the speakers are heard with: a test sound walks around the listener while they switch heads,
/// and the radio list moves with the arrow keys, so heads compare without leaving the keyboard.
private struct HeadPane: View {
    @ObservedObject var model: Model
    @ObservedObject var live: LiveState

    var body: some View {
        Form {
            Section {
                LabeledContent {
                    Button(model.testSignal ? "settings.head.test.stop" : "settings.head.test.play") {
                        model.testSignal.toggle()
                    }
                } label: {
                    Text("settings.head.test")
                    if model.testSignal, let speaker = live.testSpeaker {
                        Text("settings.head.test.playing \(speaker.title)")
                    } else {
                        Text("settings.head.test.detail")
                    }
                }
            }
            Section {
                Picker(selection: $model.head) {
                    ForEach(Head.allCases, id: \.self) { head in
                        HeadRow(head: head, isAvailable: model.availableHeads.contains(head)).tag(head)
                    }
                } label: {
                    Text("settings.head.list")
                    statusDetail
                }
                .pickerStyle(.radioGroup)
                if model.availableHeads.contains(where: { $0 != .standard && $0 != model.head }) {
                    Button("settings.head.removeDownloads") {
                        for head in model.availableHeads where head != .standard && head != model.head {
                            model.remove(head)
                        }
                    }
                }
            }
        }
        .formStyle(.grouped)
        .navigationTitle(SettingsPane.head.title)
        // The test replaces the apps' sound, so it never outlives the pane that started it.
        .onDisappear { model.testSignal = false }
    }

    private var statusDetail: Text {
        switch model.headStatus {
        case .ready: Text("settings.head.list.detail")
        case .downloading(let fraction): Text("settings.head.downloading \(Int(fraction * 100))")
        case .loading: Text("settings.head.loading")
        case .failed(let message): Text(verbatim: message).foregroundStyle(.orange)
        }
    }
}

private struct HeadRow: View {
    let head: Head
    let isAvailable: Bool

    var body: some View {
        HStack(spacing: 6) {
            Text(verbatim: head.title)
            Text(width).foregroundStyle(.secondary)
            if !isAvailable {
                Image(systemName: "arrow.down.circle")
                    .foregroundStyle(.secondary)
                    .help("settings.head.notDownloaded")
                    .accessibilityLabel("settings.head.notDownloaded")
            }
        }
    }

    private var width: LocalizedStringKey {
        switch head.width {
        case nil: "head.width.standard"
        case .narrow: "head.width.narrow"
        case .average: "head.width.average"
        case .wide: "head.width.wide"
        }
    }
}

/// Whether the Safari extension the app carries, which asks Netflix for surround sound, is on.
private struct NetflixRow: View {
    private static let extensionID = Bundle.main.bundleIdentifier! + ".safari"
    @State private var enabled: Result<Bool, any Error>?

    var body: some View {
        LabeledContent {
            HStack {
                if case .success(true) = enabled {
                    Text("settings.netflix.on").foregroundStyle(.secondary)
                }
                Button("settings.netflix.open") { Task { await open() } }
            }
        } label: {
            Text("settings.netflix")
            if case .failure(let error) = enabled {
                Text(verbatim: error.localizedDescription).foregroundStyle(.orange)
            } else {
                Text("settings.netflix.detail")
            }
        }
        .task { await refresh() }
        // The extension is turned on in Safari, so its state changes while the app is in the background.
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            Task { await refresh() }
        }
    }

    private func refresh() async {
        do {
            enabled = .success(try await SFSafariExtensionManager.stateOfSafariExtension(withIdentifier: Self.extensionID).isEnabled)
        } catch {
            enabled = .failure(error)
        }
    }

    private func open() async {
        do {
            try await SFSafariApplication.showPreferencesForExtension(withIdentifier: Self.extensionID)
        } catch {
            enabled = .failure(error)
        }
    }
}

private struct SpeakersPane: View {
    @ObservedObject var model: Model
    @ObservedObject var live: LiveState

    var body: some View {
        Form {
            Section {
                ForEach(Array(SurroundChannel.allCases.enumerated()), id: \.offset) { index, channel in
                    HStack(spacing: 12) {
                        Text(verbatim: channel.title).frame(width: 90, alignment: .leading)
                        LevelBar(level: live.speakerLevels.first { $0.id == index }?.level ?? 0)
                        Slider(value: $model.speakerLevels[index], in: -12...12, step: 0.5)
                            .frame(width: 140)
                        Text("settings.speakers.level \(model.speakerLevels[index], specifier: "%+.1f")")
                            .monospacedDigit()
                            .frame(width: 64, alignment: .trailing)
                        Toggle("settings.speakers.solo", isOn: Binding(
                            get: { model.soloSpeaker == index },
                            set: { model.soloSpeaker = $0 ? index : nil }
                        ))
                        .toggleStyle(.button)
                        .controlSize(.small)
                        .help(Text("settings.speakers.solo.help"))
                        Toggle("settings.speakers.mute", isOn: Binding(
                            get: { model.mutedSpeakers.contains(index) },
                            set: { muted in
                                if muted {
                                    model.mutedSpeakers.insert(index)
                                } else {
                                    model.mutedSpeakers.remove(index)
                                }
                            }
                        ))
                        .toggleStyle(.button)
                        .controlSize(.small)
                        .help(Text("settings.speakers.mute.help"))
                    }
                }
                Button("settings.speakers.reset") { model.resetSpeakerLevels() }
            }
            Section("settings.subwoofer") {
                LabeledContent {
                    Slider(
                        value: Binding(get: { Double(model.crossover) }, set: { model.crossover = Int($0) }),
                        in: Double(BassCrossover.frequencies.lowerBound)...Double(BassCrossover.frequencies.upperBound),
                        step: 10
                    )
                } label: {
                    Text("settings.subwoofer.crossover \(model.crossover)")
                    Text("settings.subwoofer.crossover.detail")
                }
                Picker(selection: $model.subwooferInverted) {
                    Text("settings.subwoofer.phase.normal").tag(false)
                    Text("settings.subwoofer.phase.inverted").tag(true)
                } label: {
                    Text("settings.subwoofer.phase")
                    Text("settings.subwoofer.phase.detail")
                }
                .pickerStyle(.segmented)
            }
            Section("settings.speakers.deviceChannels") {
                Picker(selection: $model.channelLayout) {
                    Text("settings.speakers.layout.mac").tag(ChannelLayout.mac)
                    Text("settings.speakers.layout.windows").tag(ChannelLayout.windows)
                } label: {
                    Text("settings.speakers.layout")
                    Text("settings.speakers.layout.detail")
                }
                .pickerStyle(.segmented)
                ForEach(live.deviceLevels) { channel in
                    LabeledContent {
                        LevelBar(level: channel.level)
                    } label: {
                        Text(verbatim: channel.name)
                    }
                }
            }
        }
        .formStyle(.grouped)
        .navigationTitle(SettingsPane.speakers.title)
    }
}

private struct HeadTrackingPane: View {
    @ObservedObject var model: Model
    @ObservedObject var live: LiveState

    var body: some View {
        Form {
            if model.cameraDenied {
                Section {
                    Text("settings.tracking.noCamera").fixedSize(horizontal: false, vertical: true)
                    Button("permission.openSettings") { NSWorkspace.shared.open(Permission.camera.settings) }
                }
            }
            Section {
                Toggle("settings.tracking.enabled", isOn: $model.tracking)
                LabeledContent("settings.tracking.camera") { Text(verbatim: camera) }
                LabeledContent("settings.tracking.turn") {
                    Text("settings.tracking.degrees \(Int(live.yaw.rounded()))").monospacedDigit()
                }
                Button("settings.tracking.center") { model.recenter() }
            }
            .disabled(model.cameraDenied)
            Section {
                Picker(selection: $model.trackingRate) {
                    ForEach(HeadTracker.frameRates, id: \.self) { rate in
                        Text("settings.tracking.rate.value \(rate)").tag(rate)
                    }
                } label: {
                    Text("settings.tracking.rate")
                    Text("settings.tracking.rate.detail")
                }
                .pickerStyle(.segmented)
                LabeledContent {
                    Slider(value: $model.turnGain, in: 1...3)
                } label: {
                    Text("settings.tracking.amplification \(model.turnGain, specifier: "%.1f")")
                    Text("settings.tracking.amplification.detail")
                }
            }
            .disabled(model.cameraDenied)
        }
        .formStyle(.grouped)
        .navigationTitle(SettingsPane.headTracking.title)
    }

    private var camera: String {
        if model.cameraDenied { return String(localized: "status.tracking.noCamera") }
        if !model.enabled { return String(localized: "settings.tracking.camera.appOff") }
        if !model.tracking { return String(localized: "status.tracking.off") }
        if let error = model.trackingError { return error }
        return model.faceFound
            ? String(localized: "settings.tracking.camera.face \(live.framesPerSecond)")
            : String(localized: "settings.tracking.camera.noFace")
    }
}

private struct PermissionsPane: View {
    var body: some View {
        Form {
            Section {
                ForEach(Permission.allCases, id: \.self) { permission in
                    VStack(alignment: .leading, spacing: 4) {
                        Text(verbatim: permission.title).font(.headline)
                        Text(verbatim: permission.reason).fixedSize(horizontal: false, vertical: true)
                    }
                    .padding(.vertical, 4)
                }
            } footer: {
                Text("settings.permissions.detail").foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
        .navigationTitle(SettingsPane.permissions.title)
    }
}

private struct AboutPane: View {
    var body: some View {
        Form {
            Section {
                VStack(spacing: 8) {
                    Image(nsImage: NSApplication.shared.applicationIconImage)
                        .resizable()
                        .frame(width: 64, height: 64)
                    Text("app.name").font(.title2.bold())
                    Text("about.version \(version)").foregroundStyle(.secondary)
                    Text("about.summary").multilineTextAlignment(.center)
                    HStack(spacing: 16) {
                        Link("about.repository", destination: AppLinks.repository)
                        Link("about.support", destination: AppLinks.support)
                    }
                    .padding(.top, 4)
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 8)
            }
            Section("about.notices") {
                notice(
                    title: "about.notice.driver.title",
                    body: "about.notice.driver.body",
                    links: [("about.notice.driver.source", AppLinks.driverSource), ("about.notice.driver.license", AppLinks.driverLicense)]
                )
                notice(
                    title: "about.notice.room.title",
                    body: "about.notice.room.body",
                    links: [("about.notice.room.source", AppLinks.roomSource), ("about.notice.room.license", AppLinks.roomLicense)]
                )
                notice(
                    title: "about.notice.head.title",
                    body: "about.notice.head.body",
                    links: [("about.notice.room.source", AppLinks.headSource), ("about.notice.room.license", AppLinks.roomLicense)]
                )
                notice(
                    title: "about.notice.separation.title",
                    body: "about.notice.separation.body",
                    links: [("about.notice.separation.source", AppLinks.separationSource), ("about.notice.mit", AppLinks.mitLicense)]
                )
                Text("about.copyright").foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
        .navigationTitle(SettingsPane.about.title)
    }

    private var version: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? ""
    }

    private func notice(title: LocalizedStringKey, body: LocalizedStringKey, links: [(LocalizedStringKey, URL)]) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title).font(.headline)
            Text(body).fixedSize(horizontal: false, vertical: true)
            HStack(spacing: 16) {
                ForEach(links.indices, id: \.self) { index in
                    Link(links[index].0, destination: links[index].1)
                }
            }
        }
        .padding(.vertical, 4)
    }
}
