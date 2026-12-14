import SwiftUI
import Foundation
import AppKit
import UserNotifications

private enum AppDefaults {
    static let endpoint = "https://tools.npa.school/BellSchedule/api/v1/status"
    static let school = "high-school"
}

// Store wall-clock values as HH:mm. Only the editor and display use AM/PM.
private enum BellClock {
    static var military: Bool {
        get { UserDefaults.standard.object(forKey: "use24HourTime") as? Bool ?? true }
        set { UserDefaults.standard.set(newValue, forKey: "use24HourTime") }
    }

    static func display(_ value: String, military: Bool = military) -> String {
        guard let time = canonical(value, military: true),
              let hour = Int(time.prefix(2)) else { return value }
        if military { return time }
        return "\(hour % 12 == 0 ? 12 : hour % 12):\(time.suffix(2)) \(hour < 12 ? "AM" : "PM")"
    }

    static func localTime(_ date: Date) -> String {
        let calendar = Calendar.current
        return display(String(format: "%02d:%02d", calendar.component(.hour, from: date),
                              calendar.component(.minute, from: date)))
    }

    static func canonical(_ input: String, military: Bool) -> String? {
        var value = input.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        let pm = value.hasSuffix("PM")
        if !military {
            guard pm || value.hasSuffix("AM") else { return nil }
            value = String(value.dropLast(2)).trimmingCharacters(in: .whitespaces)
        }
        let parts = value.split(separator: ":", omittingEmptySubsequences: false)
        guard parts.count == 2, (1...2).contains(parts[0].count), parts[1].count == 2,
              parts.allSatisfy({ $0.allSatisfy(\.isNumber) }),
              var hour = Int(parts[0]), let minute = Int(parts[1]), minute < 60,
              (military ? 0...23 : 1...12).contains(hour) else { return nil }
        if !military { hour = hour % 12 + (pm ? 12 : 0) }
        return String(format: "%02d:%02d", hour, minute)
    }
}

private struct ManualPeriod: Codable, Identifiable {
    var id = UUID()
    var name = "Period 1"
    var start = "08:15"
    var end = "09:00"
}

@main
enum Launcher {
    @MainActor static func main() {
        if #available(macOS 13, *) {
            BellScheduleApp.main()
        } else {
            let app = NSApplication.shared
            let delegate = LegacyDelegate()
            app.delegate = delegate
            withExtendedLifetime(delegate) { app.run() }
        }
    }
}

// Wait for AppKit to finish launching before creating status items or SwiftUI hosts.
@MainActor
private final class LegacyDelegate: NSObject, NSApplicationDelegate {
    private var menu: LegacyMenu?

    func applicationDidFinishLaunching(_ notification: Notification) {
        menu = LegacyMenu()
    }
}

@MainActor
private final class LegacyMenu: NSObject {
    let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
    let popover = NSPopover()
    let model = ScheduleModel()
    let updates = UpdateManager()

    override init() {
        super.init()
        let icon = NSImage(named: "BellSchedule")?.copy() as? NSImage
        icon?.size = NSSize(width: 18, height: 18)
        item.button?.image = icon
        if icon == nil { item.button?.title = "🔔" }
        item.button?.target = self
        item.button?.action = #selector(toggle)
        popover.behavior = .transient
        popover.contentViewController = NSHostingController(rootView: MenuContent(model: model, updates: updates))
    }

    @objc private func toggle() {
        guard let button = item.button else { return }
        if popover.isShown { popover.performClose(nil) }
        else {
            NSApp.activate(ignoringOtherApps: true)
            popover.show(relativeTo: button.bounds, of: button, preferredEdge: .minY)
        }
    }
}

@available(macOS 13, *)
struct BellScheduleApp: App {
    @StateObject private var model = ScheduleModel()
    @StateObject private var updates = UpdateManager()

    var body: some Scene {
        MenuBarExtra {
            MenuContent(model: model, updates: updates)
        } label: {
            Image(systemName: model.isInClass ? "bell.fill" : "bell")
                .symbolRenderingMode(.hierarchical)
        }
        .menuBarExtraStyle(.window)
    }
}

// API contract: GET /api/v1/status (or /api/v1/status/{school}) returns
// { timestamp, date, timezone, schedules: [{ school, school_name, status,
// schedule: { name, type }, current_period: { number, name, start, end },
// next_period: { number, name, start, end }, seconds_remaining,
// percentage_elapsed, source, override_reason }] }. Period start/end are
// local HH:mm values; timestamps are ISO-8601. Null current_period and
// seconds_remaining indicate before/after school, passing time, or no schedule.
// start is inclusive and end exclusive. Poll every 15 seconds; interpolate the
// displayed countdown locally between responses.
private struct APIResponse: Decodable {
    let timestamp: String
    let date: String
    let timezone: String
    let schedules: [SchoolSchedule]
}

private struct SchoolSchedule: Decodable {
    let school: String
    let school_name: String
    let status: String
    let schedule: ScheduleInfo?
    let current_period: PeriodInfo?
    let next_period: PeriodInfo?
    let seconds_remaining: Int?
    let percentage_elapsed: Double?
    let source: String?
    let override_reason: String?
}

private struct ScheduleInfo: Decodable {
    let name: String
    let type: String
}

private struct PeriodInfo: Decodable {
    let number: Int?
    let name: String
    let start: String
    let end: String
}

private final class ClassAlerts: NSObject, UNUserNotificationCenterDelegate {
    private let defaults = UserDefaults.standard
    private var lastKey = UserDefaults.standard.string(forKey: "lastClassAlert")
    private let center = UNUserNotificationCenter.current()

    override init() {
        super.init()
        center.delegate = self
    }

    func userNotificationCenter(_ center: UNUserNotificationCenter,
                                willPresent notification: UNNotification,
                                withCompletionHandler completion: @escaping (UNNotificationPresentationOptions) -> Void) {
        if #available(macOS 11, *) { completion([.banner, .list]) }
        else { completion([.alert]) }
    }

    func notify(_ period: PeriodInfo, school: String, day: String, seconds: Int) {
        // A single persisted key covers repeated polls and relaunches within this class.
        let key = "\(day)|\(school)|\(period.start)|\(period.end)"
        guard key != lastKey else { return }
        lastKey = key
        defaults.set(key, forKey: "lastClassAlert")
        let content = UNMutableNotificationContent()
        content.title = seconds >= 295 ? "5 minutes left" : "Less than 5 minutes left"
        content.body = "\(period.name) ends at \(BellClock.display(period.end))."
        center.add(UNNotificationRequest(identifier: "class-ending", content: content, trigger: nil)) { error in
            if error != nil { NSLog("Bell Schedule could not deliver the class reminder.") }
        }
    }
}

@MainActor
private final class ScheduleModel: ObservableObject {
    var apiEndpoint: String {
        get { UserDefaults.standard.object(forKey: "apiEndpoint") as? String ?? AppDefaults.endpoint }
        set { UserDefaults.standard.set(newValue, forKey: "apiEndpoint") }
    }
    var schoolID: String {
        get { UserDefaults.standard.object(forKey: "schoolID") as? String ?? AppDefaults.school }
        set { UserDefaults.standard.set(newValue, forKey: "schoolID") }
    }
    var scheduleSource: String {
        get { UserDefaults.standard.object(forKey: "scheduleSource") as? String ?? "api" }
        set { UserDefaults.standard.set(newValue, forKey: "scheduleSource") }
    }
    var manualScheduleName: String {
        get { UserDefaults.standard.object(forKey: "manualScheduleName") as? String ?? "My Schedule" }
        set { UserDefaults.standard.set(newValue, forKey: "manualScheduleName") }
    }
    private var manualScheduleJSON: String {
        get { UserDefaults.standard.object(forKey: "manualScheduleJSON") as? String ?? "[]" }
        set { UserDefaults.standard.set(newValue, forKey: "manualScheduleJSON") }
    }
    @Published private(set) var school: SchoolSchedule?
    @Published private(set) var lastSynced: Date?
    @Published private(set) var errorMessage: String?
    @Published private(set) var remainingSeconds: Int?
    @Published private(set) var progress: Double = 0
    @Published private(set) var isRefreshing = false

    private var pollTask: Task<Void, Never>?
    private var tickTask: Task<Void, Never>?
    private var lastResponseAt: Date?
    private lazy var alerts = ClassAlerts()
    private var apiDay = ""
    var alertsEnabled: Bool {
        get { UserDefaults.standard.object(forKey: "classAlertsEnabled") as? Bool ?? false }
        set { UserDefaults.standard.set(newValue, forKey: "classAlertsEnabled") }
    }

    private func checkAlert() {
        guard alertsEnabled, isInClass, let period = school?.current_period,
              let seconds = remainingSeconds, (1...300).contains(seconds) else { return }
        let manual = scheduleSource == "manual"
        let day = manual ? String(Calendar.current.startOfDay(for: Date()).timeIntervalSince1970) : apiDay
        alerts.notify(period, school: school?.school ?? schoolID, day: day, seconds: seconds)
    }

    private var initialRemaining = 0

    var manualPeriods: [ManualPeriod] {
        get {
            guard let data = manualScheduleJSON.data(using: .utf8),
                  let periods = try? JSONDecoder().decode([ManualPeriod].self, from: data) else { return [] }
            return periods
        }
        set {
            guard let data = try? JSONEncoder().encode(newValue),
                  let json = String(data: data, encoding: .utf8) else { return }
            manualScheduleJSON = json
            if scheduleSource == "manual" { updateManualSchedule() }
        }
    }

    var isInClass: Bool { school?.status == "in_class" }

    init() {
        startTimers()
        if scheduleSource == "manual" { updateManualSchedule() }
        else { Task { await refresh() } }
    }

    deinit {
        pollTask?.cancel()
        tickTask?.cancel()
    }

    func refresh() async {
        guard scheduleSource == "api" else { return }
        guard !isRefreshing else { return }
        guard let url = URL(string: apiEndpoint.trimmingCharacters(in: .whitespacesAndNewlines)),
              let scheme = url.scheme?.lowercased(), ["https", "http"].contains(scheme),
              url.host != nil else {
            errorMessage = "Enter a valid HTTP or HTTPS endpoint in Settings."
            return
        }
        isRefreshing = true
        defer { isRefreshing = false }
        do {
            var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 10)
            request.setValue("application/json", forHTTPHeaderField: "Accept")
            let (data, response) = try await fetch(request)
            guard let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode) else {
                throw URLError(.badServerResponse)
            }
            let decoded = try JSONDecoder().decode(APIResponse.self, from: data)
            guard let selected = decoded.schedules.first(where: { $0.school == schoolID }) else {
                throw ScheduleError.schoolMissing
            }
            guard scheduleSource == "api", url.absoluteString == apiEndpoint else { return }
            apiDay = decoded.date
            school = selected
            lastSynced = Date()
            lastResponseAt = Date()
            initialRemaining = selected.seconds_remaining ?? 0
            remainingSeconds = selected.seconds_remaining
            progress = min(1, max(0, (selected.percentage_elapsed ?? 0) / 100))
            errorMessage = nil
        } catch {
            errorMessage = error is ScheduleError ? "This endpoint has no data for the selected school." : "Couldn’t refresh. Showing the last available schedule."
        }
    }

    func endpointChanged() {
        school = nil
        lastSynced = nil
        errorMessage = nil
        Task { await refresh() }
    }

    func selectSource(_ source: String) {
        scheduleSource = source
        errorMessage = nil
        if source == "manual" {
            lastSynced = nil
            school = nil
            updateManualSchedule()
        } else {
            school = nil
            lastSynced = nil
            Task { await refresh() }
        }
    }

    func updateManualSchedule() {
        guard scheduleSource == "manual" else { return }
        let periods = manualPeriods.sorted {
            (Self.minutes($0.start, allowing24: false) ?? 0) < (Self.minutes($1.start, allowing24: false) ?? 0)
        }
        guard !periods.isEmpty else {
            school = nil
            errorMessage = "Add at least one period to use your manual schedule."
            return
        }
        let now = Calendar.current.dateComponents([.hour, .minute, .second], from: Date())
        let minute = (now.hour ?? 0) * 60 + (now.minute ?? 0)
        guard let firstStart = periods.first.flatMap({ Self.minutes($0.start, allowing24: false) }),
              let lastEnd = periods.last.flatMap({ Self.minutes($0.end, allowing24: false) }) else {
            errorMessage = "Check the period times. Use 24-hour HH:MM format."
            return
        }
        let currentIndex = periods.firstIndex { period in
            guard let start = Self.minutes(period.start, allowing24: false),
                  let end = Self.minutes(period.end, allowing24: false) else { return false }
            return minute >= start && minute < end
        }
        let nextIndex = periods.firstIndex { (Self.minutes($0.start, allowing24: false) ?? 0) > minute }
        let status: String
        if currentIndex != nil { status = "in_class" }
        else if minute < firstStart { status = "before_school" }
        else if minute >= lastEnd { status = "done" }
        else { status = "between_periods" }

        let current = currentIndex.map { periods[$0] }
        let next = nextIndex.map { periods[$0] }
        let start = current.flatMap { Self.minutes($0.start, allowing24: false) } ?? 0
        let end = current.flatMap { Self.minutes($0.end, allowing24: false) } ?? 0
        let remaining = current == nil ? nil : max(0, end * 60 - (minute * 60 + (now.second ?? 0)))
        let elapsed = current == nil || end <= start ? nil : Double(minute - start) / Double(end - start) * 100
        let makeInfo: (ManualPeriod?) -> PeriodInfo? = { item in
            guard let item else { return nil }
            return PeriodInfo(number: nil, name: item.name, start: item.start, end: item.end)
        }
        school = SchoolSchedule(
            school: "manual", school_name: "Manual Schedule", status: status,
            schedule: ScheduleInfo(name: manualScheduleName, type: "manual"),
            current_period: makeInfo(current), next_period: makeInfo(next),
            seconds_remaining: remaining, percentage_elapsed: elapsed,
            source: "manual", override_reason: nil
        )
        if current != nil {
            initialRemaining = remaining ?? 0
            lastResponseAt = Date()
            remainingSeconds = remaining
            progress = (elapsed ?? 0) / 100
        } else {
            remainingSeconds = nil
            progress = 0
        }
        errorMessage = nil
    }

    func resetEndpoint() {
        apiEndpoint = AppDefaults.endpoint
        selectSource("api")
    }

    private func startTimers() {
        pollTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 15_000_000_000)
                guard !Task.isCancelled else { break }
                if self?.scheduleSource == "manual" { self?.updateManualSchedule() }
                else { await self?.refresh() }
            }
        }
        tickTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 1_000_000_000)
                guard !Task.isCancelled else { break }
                self?.tick()
                self?.checkAlert()
            }
        }
    }

    private func tick() {
        if scheduleSource == "manual" {
            updateManualSchedule()
            return
        }
        guard let remaining = school?.seconds_remaining, let lastResponseAt else { return }
        let elapsed = max(0, Int(Date().timeIntervalSince(lastResponseAt)))
        remainingSeconds = max(0, initialRemaining - elapsed)
        if let period = school?.current_period,
           let start = Self.minutes(period.start), let end = Self.minutes(period.end), end > start {
            let duration = (end - start) * 60
            progress = min(1, max(0, Double(duration - (remainingSeconds ?? remaining)) / Double(duration)))
        }
    }

    private static func minutes(_ value: String) -> Int? {
        minutes(value, allowing24: true)
    }

    private static func minutes(_ value: String, allowing24: Bool) -> Int? {
        let parts = value.split(separator: ":").compactMap { Int($0) }
        guard parts.count == 2, (0...23).contains(parts[0]), (0...59).contains(parts[1]) else { return nil }
        return parts[0] * 60 + parts[1]
    }
}

private enum ScheduleError: Error { case schoolMissing }

private struct MenuLabel: View {
    let title: String
    let symbol: String
    let iconOnly: Bool
    init(_ title: String, systemImage: String, iconOnly: Bool = false) {
        self.title = title
        symbol = systemImage
        self.iconOnly = iconOnly
    }
    var body: some View {
        if #available(macOS 11, *) {
            if iconOnly { Image(systemName: symbol).help(title) }
            else { Label(title, systemImage: symbol) }
        } else { Text(title) }
    }
}

private struct MenuContent: View {
    @ObservedObject var model: ScheduleModel
    @ObservedObject var updates: UpdateManager
    @State private var showingSettings = false

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .firstTextBaseline) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(model.school?.school_name ?? "Bell Schedule")
                        .font(.headline)
                    Text(model.school?.schedule?.name ?? statusLabel)
                        .font(.caption).foregroundColor(.secondary)
                }
                Spacer()
                if model.scheduleSource == "api" {
                    if #available(macOS 12, *) {
                    Menu {
                        Button("High School") { select("high-school") }
                        Button("Middle School") { select("middle-school") }
                    } label: {
                        Image(systemName: "chevron.up.chevron.down")
                            .font(.caption).foregroundColor(.secondary)
                    }
                    .menuStyle(.borderlessButton)
                    .fixedSize()
                    } else {
                        Button("Switch school") { select(model.schoolID == "high-school" ? "middle-school" : "high-school") }
                    }
                }
            }

            if let period = model.school?.current_period, model.isInClass {
                HStack(alignment: .center) {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(period.name).font(.system(size: 16, weight: .semibold))
                        Text("Ends at \(BellClock.display(period.end))").font(.caption).foregroundColor(.secondary)
                    }
                    Spacer()
                    Text(formatTime(model.remainingSeconds))
                        .font(.system(size: 26, weight: .medium, design: .rounded).monospacedDigit())
                }
                GeometryReader { bounds in
                    ZStack(alignment: .leading) {
                        Capsule().fill(Color.secondary.opacity(0.2))
                        Capsule().fill(Color.accentColor).frame(width: bounds.size.width * CGFloat(model.progress))
                    }
                }.frame(height: 5)
                if let next = model.school?.next_period {
                    MenuLabel("Next: \(next.name) · \(BellClock.display(next.start))", systemImage: "arrow.right")
                        .font(.caption).foregroundColor(.secondary)
                }
            } else {
                MenuLabel(statusLabel, systemImage: statusIcon)
                    .font(.system(size: 16, weight: .medium))
                if let next = model.school?.next_period {
                    Text("Next: \(next.name) at \(BellClock.display(next.start))")
                        .font(.caption).foregroundColor(.secondary)
                }
            }

            if let school = model.school, let type = school.schedule?.type {
                HStack(spacing: 6) {
                    Text(type.capitalized)
                    if let reason = school.override_reason, !reason.isEmpty { Text("· \(reason)") }
                }.font(.caption).foregroundColor(.secondary)
            }

            if let error = model.errorMessage {
                Text(error).font(.caption).foregroundColor(.orange)
            } else if let synced = model.lastSynced {
                Text("Updated \(BellClock.localTime(synced))")
                    .font(.caption).foregroundColor(.secondary)
            }

            if updates.isInstalling {
                MenuLabel("Downloading update…", systemImage: "arrow.down.circle")
                    .font(.caption).foregroundColor(.secondary)
            }

            Divider()
            HStack {
                Button {
                    if model.scheduleSource == "manual" { model.updateManualSchedule() }
                    else { Task { await model.refresh() } }
                } label: {
                    if model.isRefreshing { Text("Refreshing…") }
                    else { MenuLabel("Refresh", systemImage: "arrow.clockwise") }
                }
                .buttonStyle(BorderlessButtonStyle())
                Spacer()
                Button { showingSettings = true } label: {
                    MenuLabel("Settings", systemImage: "gearshape", iconOnly: true)
                }.buttonStyle(BorderlessButtonStyle())
                Button {
                    Task { await updates.checkForUpdates(force: true) }
                } label: {
                    MenuLabel("Updates", systemImage: "arrow.down.circle", iconOnly: true)
                }.buttonStyle(BorderlessButtonStyle())
                Button("Quit") { NSApplication.shared.terminate(nil) }
                    .buttonStyle(BorderlessButtonStyle())
            }
        }
        .padding(16)
        .frame(width: 310)
        .sheet(isPresented: $showingSettings) {
            SettingsView(model: model).frame(width: 390)
        }
        .alert(item: $updates.notice) { notice in
            switch notice.kind {
            case .available:
                Alert(
                    title: Text("Update Available"),
                    message: Text("Bell Schedule \(notice.version ?? "") is ready to install. The app will restart when the update finishes."),
                    primaryButton: .default(Text("Update Now")) {
                        Task { await updates.installAvailableUpdate() }
                    },
                    secondaryButton: .cancel(Text("Later"))
                )
            case .upToDate:
                Alert(title: Text("You’re Up to Date"), message: Text(notice.message ?? ""), dismissButton: .default(Text("OK")))
            case .failure:
                Alert(title: Text("Update Check"), message: Text(notice.message ?? ""), dismissButton: .default(Text("OK")))
            }
        }
    }

    private var statusLabel: String {
        switch model.school?.status {
        case "before_school": "Before school"
        case "between_periods": "Passing time"
        case "done": "School is out"
        case "no_schedule": "No schedule today"
        default: model.school == nil ? "Connecting to schedule…" : "Schedule available"
        }
    }

    private var statusIcon: String {
        switch model.school?.status {
        case "before_school": "sunrise"
        case "between_periods": "figure.walk"
        case "done": "sunset"
        case "no_schedule": "calendar"
        default: "bell"
        }
    }

    private func formatTime(_ seconds: Int?) -> String {
        guard let seconds else { return "—" }
        return String(format: "%d:%02d", seconds / 60, seconds % 60)
    }

    private func select(_ id: String) {
        model.schoolID = id
        model.endpointChanged()
    }
}

private struct SettingsView: View {
    @ObservedObject var model: ScheduleModel
    @Environment(\.presentationMode) private var presentation
    @State private var military = BellClock.military
    @State private var wantsAlerts: Bool
    @State private var saving = false
    @State private var endpoint: String
    @State private var validationMessage: String?
    @State private var source: String
    @State private var scheduleName: String
    @State private var periods: [ManualPeriod]

    init(model: ScheduleModel) {
        self.model = model
        _wantsAlerts = State(initialValue: model.alertsEnabled)
        _endpoint = State(initialValue: model.apiEndpoint)
        _source = State(initialValue: model.scheduleSource)
        _scheduleName = State(initialValue: model.manualScheduleName)
        _periods = State(initialValue: model.manualPeriods.map { period in
            ManualPeriod(id: period.id, name: period.name, start: BellClock.display(period.start),
                         end: BellClock.display(period.end))
        })
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Settings").font(.system(size: 20, weight: .semibold))
            Picker("Schedule source", selection: $source) {
                Text("API").tag("api")
                Text("Manual").tag("manual")
            }.pickerStyle(SegmentedPickerStyle())

            if source == "api" {
                Text("Bell Schedule API endpoint").font(.subheadline.weight(.medium))
                TextField("https://example.com/api/v1/status", text: $endpoint)
                    .textFieldStyle(RoundedBorderTextFieldStyle())
                Text("Use a status endpoint that returns a schedules array. For NPA, the default endpoint includes both schools.")
                    .font(.caption).foregroundColor(.secondary)
            } else {
                TextField("Schedule name", text: $scheduleName).textFieldStyle(RoundedBorderTextFieldStyle())
                HStack {
                    Text("Periods").font(.subheadline.weight(.medium))
                    Spacer()
                    Button { periods.append(ManualPeriod(name: "Period \(periods.count + 1)",
                        start: BellClock.display("08:15", military: military),
                        end: BellClock.display("09:00", military: military))) } label: {
                        MenuLabel("Add", systemImage: "plus")
                    }.buttonStyle(BorderlessButtonStyle())
                }
                ScrollView {
                    VStack(spacing: 8) {
                        ForEach($periods) { $period in
                            HStack(spacing: 6) {
                                TextField("Name", text: $period.name)
                                    .textFieldStyle(RoundedBorderTextFieldStyle()).frame(minWidth: 88)
                                TextField(military ? "08:15" : "8:15 AM", text: $period.start)
                                    .textFieldStyle(RoundedBorderTextFieldStyle()).frame(width: military ? 64 : 88)
                                Text("–").foregroundColor(.secondary)
                                TextField(military ? "09:00" : "9:00 AM", text: $period.end)
                                    .textFieldStyle(RoundedBorderTextFieldStyle()).frame(width: military ? 64 : 88)
                                Button { periods.removeAll { $0.id == period.id } } label: {
                                    MenuLabel("−", systemImage: "minus.circle", iconOnly: true)
                                }.buttonStyle(BorderlessButtonStyle()).foregroundColor(.secondary)
                            }
                        }
                    }
                }.frame(maxHeight: 230)
                Text(military ? "Enter times like 13:30." : "Include AM or PM, for example 1:30 PM.")
                    .font(.caption).foregroundColor(.secondary)
            }
            Divider()
            Toggle("Use 24-hour time",
                   isOn: Binding(get: { military }, set: changeFormat))
                .toggleStyle(SwitchToggleStyle())
            Toggle("Notify me 5 minutes before class ends", isOn: $wantsAlerts)
                .toggleStyle(SwitchToggleStyle())
            if let validationMessage {
                Text(validationMessage).font(.caption).foregroundColor(.red)
            }
            HStack {
                Button("Reset to Default") {
                    endpoint = AppDefaults.endpoint
                    model.resetEndpoint()
                    source = "api"
                    presentation.wrappedValue.dismiss()
                }
                Spacer()
                Button("Cancel") { presentation.wrappedValue.dismiss() }
                Button("Save") { Task { await save() } }
            }
        }
        .padding(20)
        .disabled(saving)

    }

    private func authorizeAlerts() async -> Bool {
        guard wantsAlerts else { return true }
        do {
            if try await UNUserNotificationCenter.current().requestAuthorization(options: [.alert]) {
                return true
            }
            validationMessage = "Allow Bell Schedule in System Settings → Notifications, or turn off the reminder to save."
        } catch {
            validationMessage = "Couldn’t request notification access. Try again or turn off the reminder to save."
        }
        return false
    }

    private func save() async {
        guard !saving else { return }
        saving = true
        defer { saving = false }
        if source == "manual" {
            guard !periods.isEmpty else {
                validationMessage = "Add at least one period."
                return
            }
            guard let normalized = normalizedPeriods() else { return }
            let sorted = normalized.sorted { $0.start < $1.start }
            for period in sorted {
                guard period.start < period.end,
                      !period.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                    validationMessage = "Name each period and set its end after its start."
                    return
                }
            }
            for pair in zip(sorted, sorted.dropFirst()) where pair.0.end > pair.1.start {
                validationMessage = "Periods can’t overlap. Adjust their times."
                return
            }
            guard await authorizeAlerts() else { return }
            BellClock.military = military
            model.alertsEnabled = wantsAlerts
            model.manualScheduleName = scheduleName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "My Schedule" : scheduleName
            model.manualPeriods = sorted
            model.selectSource("manual")
            presentation.wrappedValue.dismiss()
            return
        }
        let trimmed = endpoint.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let url = URL(string: trimmed),
              let scheme = url.scheme?.lowercased(), ["https", "http"].contains(scheme),
              url.host != nil else {
            validationMessage = "Enter a complete HTTP or HTTPS URL."
            return
        }
        guard await authorizeAlerts() else { return }
        BellClock.military = military
        model.alertsEnabled = wantsAlerts
        model.apiEndpoint = url.absoluteString
        model.selectSource("api")
        presentation.wrappedValue.dismiss()
    }

    private func normalizedPeriods() -> [ManualPeriod]? {
        var result = periods
        for i in result.indices {
            guard let start = BellClock.canonical(result[i].start, military: military),
                  let end = BellClock.canonical(result[i].end, military: military) else {
                validationMessage = military ? "Enter times like 13:30." : "Enter times like 1:30 PM."
                return nil
            }
            result[i].start = start
            result[i].end = end
        }
        return result
    }

    private func changeFormat(_ enabled: Bool) {
        guard let normalized = normalizedPeriods() else { return }
        periods = normalized.map { period in
            ManualPeriod(id: period.id, name: period.name,
                         start: BellClock.display(period.start, military: enabled),
                         end: BellClock.display(period.end, military: enabled))
        }
        military = enabled
        validationMessage = nil
    }
}
