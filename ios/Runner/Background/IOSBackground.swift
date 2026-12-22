import BackgroundTasks
import Flutter
import UIKit
import WidgetKit

// Flutter platform calls and task lifecycle callbacks are serialized on main.
// Per-acquire tokens mirror the Android lock: a Dart waiter that times out
// cancels its queued entry instead of being granted the lock after giving
// up (poisoned lock), a granted lease expires after 15s if never released,
// and release only frees the lock for the owning token.
final class EngineLock {
    private var holder: (UUID, Int)?
    private var waiting: [(UUID, Int, FlutterResult)] = []

    func acquire(_ id: UUID, token: Int = 0, result: @escaping FlutterResult) {
        if holder == nil { grant(id, token, result) }
        else if holder!.0 == id || waiting.contains(where: { $0.0 == id }) {
            result(FlutterError(code: "busy", message: "Nested cache write", details: nil))
        } else { waiting.append((id, token, result)) }
    }

    func cancel(_ id: UUID, token: Int) {
        waiting.removeAll { $0.0 == id && $0.1 == token }
        if holder?.0 == id && holder?.1 == token { handOff() }
    }

    func release(_ id: UUID, token: Int = 0, detach: Bool = false) {
        if detach { waiting.removeAll { $0.0 == id } }
        guard holder?.0 == id, token == 0 || holder?.1 == token else { return }
        handOff()
    }

    private func grant(_ id: UUID, _ token: Int, _ result: @escaping FlutterResult) {
        holder = (id, token)
        DispatchQueue.main.asyncAfter(deadline: .now() + 15) { [weak self] in
            guard let self, self.holder?.0 == id, self.holder?.1 == token else { return }
            self.handOff()
        }
        result(true)
    }

    private func handOff() {
        holder = nil
        if !waiting.isEmpty {
            let next = waiting.removeFirst()
            grant(next.0, next.1, next.2)
        }
    }
}

@MainActor
final class IOSBackground {
    nonisolated static let prefix = "newclass.background."
    nonisolated static let taskID = "com.adnogpu.newclass.refresh"
    private static let defaults = UserDefaults.standard
    private static let lock = EngineLock()
    private static weak var foreground: IOSBackground?
    private let channel: FlutterMethodChannel
    private let owner = UUID()
    private var ready = false
    private var widgets: IOSWidgets?

    init(messenger: FlutterBinaryMessenger, headless: Bool = false) {
        channel = FlutterMethodChannel(name: "newclass/background", binaryMessenger: messenger)
        channel.setMethodCallHandler { [weak self] call, result in
            guard let self else { result(FlutterMethodNotImplemented); return }
            self.background(call, result: result)
        }
        if headless { widgets = IOSWidgets(messenger: messenger) }
        else { Self.foreground = self }
    }

    deinit {
        let id = owner
        DispatchQueue.main.async { IOSBackground.lock.release(id, detach: true) }
    }

    func handle(_ call: FlutterMethodCall, result: @escaping FlutterResult) -> Bool {
        switch call.method {
        case "openDiagnosticSettings", "openAppSettings":
            guard let url = URL(string: UIApplication.openSettingsURLString) else { result(false); return true }
            UIApplication.shared.open(url, options: [:]) { result($0) }
        case "backgroundDiagnostics":
            BGTaskScheduler.shared.getPendingTaskRequests { requests in
                DispatchQueue.main.async {
                    let next = requests.first { $0.identifier == Self.taskID }
                    var report: [String: Any] = [
                        "powerSaver": ProcessInfo.processInfo.isLowPowerModeEnabled,
                        "backgroundRefresh": UIApplication.shared.backgroundRefreshStatus == .available,
                        "workState": Self.activeTask != nil ? "RUNNING" : next == nil ? "INACTIVE" : "ENQUEUED"
                    ]
                    report["lastResult"] = Self.defaults.string(forKey: Self.prefix + "lastResult")
                    if let at = next?.earliestBeginDate { report["nextAt"] = Int(at.timeIntervalSince1970 * 1000) }
                    result(report)
                }
            }
        default: return false
        }
        return true
    }

    private func background(_ call: FlutterMethodCall, result: @escaping FlutterResult) {
        switch call.method {
        case "acquire": Self.lock.acquire(owner, token: call.arguments as? Int ?? 0, result: result)
        case "cancelAcquire": Self.lock.cancel(owner, token: call.arguments as? Int ?? 0); result(nil)
        case "release": Self.lock.release(owner, token: call.arguments as? Int ?? 0); result(nil)
        case "ready":
            ready = true
            result(true)
            if let task = Self.activeTask { Self.run(task, using: self) }
        case "weatherDemand":
            WidgetCenter.shared.getCurrentConfigurations { response in
                let kinds = (try? response.get())?.map(\.kind) ?? []
                let widget = CampusCatState.needsWeather(kinds, cat: CampusProjection.cat.read(CampusCatState.self))
                DispatchQueue.main.async { result(["widget": widget]) }
            }
        default: result(FlutterMethodNotImplemented)
        }
    }

    private static var registered = false
    private static var activeTask: BGTask?
    private static var engine: FlutterEngine?
    private static var worker: IOSBackground?
    private static var running = false

    static func registerBackground() {
        guard !registered else { return }
        registered = BGTaskScheduler.shared.register(forTaskWithIdentifier: taskID, using: .main) { task in
            DispatchQueue.main.async { begin(task) }
        }
        submit()
    }

    private static func begin(_ task: BGTask) {
        guard activeTask == nil else { task.setTaskCompleted(success: false); return }
        // A legacy wake may already have been handed to this process at launch.
        let key = prefix + "periodicDate"
        if let due = defaults.object(forKey: key) as? Date, due > Date() {
            submit()
            task.setTaskCompleted(success: true)
            return
        }
        activeTask = task
        task.expirationHandler = { [weak task] in
            DispatchQueue.main.async { if let task { finish(task, outcome: "expired") } }
        }
        defaults.removeObject(forKey: key)
        submit()
        if let main = foreground, main.ready { run(task, using: main) }
        else { startWorker(task) }
        DispatchQueue.main.asyncAfter(deadline: .now() + 25) { [weak task] in
            if let task { finish(task, outcome: "expired") }
        }
    }

    static func submit() {
        guard registered else { return }
        let key = prefix + "periodicDate"
        let now = Date()
        let periodic = defaults.object(forKey: key) as? Date ?? now.addingTimeInterval(10800)
        defaults.set(periodic, forKey: key)
        let request = BGAppRefreshTaskRequest(identifier: taskID)
        request.earliestBeginDate = max(now, periodic)
        do { try BGTaskScheduler.shared.submit(request) }
        catch { defaults.set("unavailable", forKey: prefix + "lastResult") }
    }

    private static func startWorker(_ task: BGTask) {
        guard task === activeTask, engine == nil else { return }
        let instance = FlutterEngine(name: "newclass.refresh", project: nil, allowHeadlessExecution: true)
        engine = instance
        guard instance.run(withEntrypoint: "iosBackgroundRefresh", libraryURI: "package:newclass/core/background/background_tasks_io.dart") else {
            finish(task, outcome: "unavailable")
            return
        }
        GeneratedPluginRegistrant.register(with: instance)
        worker = IOSBackground(messenger: instance.binaryMessenger, headless: true)
    }

    private static func run(_ task: BGTask, using bridge: IOSBackground) {
        guard activeTask === task, !running else { return }
        running = true
        let main = bridge === foreground
        bridge.channel.invokeMethod("refresh", arguments: true) { [weak task] response in
            guard let task, activeTask === task else { return }
            if main && !(response is Bool) {
                running = false
                if let worker, worker.ready { run(task, using: worker) }
                else { startWorker(task) }
                return
            }
            finish(task, outcome: response as? Bool == true ? "success" : "failed")
        }
    }

    private static func finish(_ task: BGTask, outcome: String) {
        guard activeTask === task else { return }
        activeTask = nil
        running = false
        task.expirationHandler = nil
        defaults.set(outcome, forKey: prefix + "lastResult")
        if let worker { lock.release(worker.owner, detach: true) }
        worker = nil
        engine?.destroyContext()
        engine = nil
        task.setTaskCompleted(success: outcome == "success")
    }
}
