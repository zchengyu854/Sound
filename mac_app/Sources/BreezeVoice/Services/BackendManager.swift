import Foundation

enum BackendLifecycleState: Equatable {
    case stopped
    case starting
    case running(managed: Bool)
    case failed(String)

    var label: String {
        switch self {
        case .stopped: return "未启动"
        case .starting: return "正在启动本地引擎…"
        case .running(let managed): return managed ? "运行中（App 托管）" : "运行中（外部已有服务）"
        case .failed(let msg): return "启动失败：\(msg)"
        }
    }
}

@MainActor
final class BackendManager: ObservableObject {
    @Published private(set) var state: BackendLifecycleState = .stopped
    @Published private(set) var logLines: [String] = []
    @Published var projectRoot: String {
        didSet {
            UserDefaults.standard.set(projectRoot, forKey: Self.projectRootKey)
        }
    }

    nonisolated static let projectRootKey = "BreezeVoice.ProjectRoot"
    nonisolated static let defaultHost = "http://127.0.0.1:8000"

    private var process: Process?
    private var outputPipe: Pipe?
    private var managedByUs = false
    private let maxLogLines = 250

    init() {
        self.projectRoot = Self.resolveInitialProjectRoot()
    }

    static func resolveInitialProjectRoot() -> String {
        let fm = FileManager.default
        if let saved = UserDefaults.standard.string(forKey: projectRootKey),
           fm.fileExists(atPath: (saved as NSString).appendingPathComponent("voice_app.py")) {
            return saved
        }
        if let plistPath = Bundle.main.object(forInfoDictionaryKey: "BreezeProjectRoot") as? String,
           fm.fileExists(atPath: (plistPath as NSString).appendingPathComponent("voice_app.py")) {
            return plistPath
        }
        // Check ancestors of current executable / bundle
        var cursor = Bundle.main.bundleURL.deletingLastPathComponent()
        for _ in 0..<5 {
            let candidate = cursor.appendingPathComponent("voice_app.py").path
            if fm.fileExists(atPath: candidate) {
                return cursor.path
            }
            cursor.deleteLastPathComponent()
        }
        let cwd = fm.currentDirectoryPath
        if fm.fileExists(atPath: (cwd as NSString).appendingPathComponent("voice_app.py")) {
            return cwd
        }
        let parent = (cwd as NSString).deletingLastPathComponent
        if fm.fileExists(atPath: (parent as NSString).appendingPathComponent("voice_app.py")) {
            return parent
        }
        return "/Users/Apple/Documents/ZcyCode/Sound/BreezeTTS2_Mac_Streaming"
    }

    var isManagedProcessRunning: Bool {
        managedByUs && (process?.isRunning ?? false)
    }

    func ensureRunning(api: APIClient) async {
        // First probe if an existing local server is already listening on 127.0.0.1:8000
        if (try? await api.fetchHealth()) != nil {
            if !managedByUs {
                appendLog("检测到本地 127.0.0.1:8000 已有运行中的 voice_app 服务，直接复用。")
                state = .running(managed: false)
            } else {
                state = .running(managed: true)
            }
            return
        }

        if isManagedProcessRunning {
            state = .starting
            await waitForHealth(api: api)
            return
        }

        startManagedBackend(api: api)
        await waitForHealth(api: api)
    }

    func restartManagedBackend(api: APIClient) async {
        stopManagedBackend()
        // If an external voice_app.py process from this project is occupying port 8000 (e.g. stuck after crash), terminate it cleanly too.
        if (try? await api.fetchHealth()) != nil {
            let scriptPath = (projectRoot.trimmingCharacters(in: .whitespacesAndNewlines) as NSString)
                .appendingPathComponent("voice_app.py")
            appendLog("检测到已有本机 voice_app.py 进程，正在发送重启信号…")
            let killer = Process()
            killer.executableURL = URL(fileURLWithPath: "/usr/bin/pkill")
            killer.arguments = ["-TERM", "-f", scriptPath]
            try? killer.run()
            killer.waitUntilExit()
            for _ in 0..<20 {
                if (try? await api.fetchHealth()) == nil { break }
                try? await Task.sleep(nanoseconds: 200_000_000)
            }
        }
        try? await Task.sleep(nanoseconds: 300_000_000)
        await ensureRunning(api: api)
    }

    private func startManagedBackend(api: APIClient) {
        let fm = FileManager.default
        let root = projectRoot.trimmingCharacters(in: .whitespacesAndNewlines)
        let scriptPath = (root as NSString).appendingPathComponent("voice_app.py")
        let venvPython = (root as NSString).appendingPathComponent(".venv/bin/python")

        guard fm.fileExists(atPath: scriptPath) else {
            state = .failed("在目录 \(root) 下找不到 voice_app.py，请在设置中心指定正确的项目目录。")
            appendLog("错误：找不到 \(scriptPath)")
            return
        }

        let pythonExec: String
        if fm.isExecutableFile(atPath: venvPython) {
            pythonExec = venvPython
        } else {
            state = .failed("未找到项目虚拟环境 .venv/bin/python，请先按项目文档初始化 .venv。")
            appendLog("错误：找不到 \(venvPython)")
            return
        }

        state = .starting
        appendLog("正在后台启动 \(pythonExec) voice_app.py …")

        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: pythonExec)
        proc.arguments = [scriptPath]
        proc.currentDirectoryURL = URL(fileURLWithPath: root)

        var env = ProcessInfo.processInfo.environment
        env["PYTHONUNBUFFERED"] = "1"
        env["PATH"] = "/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin:\(env["PATH"] ?? "")"
        if Self.hasCachedLocalModels() {
            env["HF_HUB_OFFLINE"] = "1"
            env["TRANSFORMERS_OFFLINE"] = "1"
            appendLog("检测到本机已缓存 Breeze 与 Whisper 模型，已启用离线快速加载模式（HF_HUB_OFFLINE=1）。")
        }
        proc.environment = env

        let pipe = Pipe()
        proc.standardOutput = pipe
        proc.standardError = pipe
        outputPipe = pipe

        pipe.fileHandleForReading.readabilityHandler = { [weak self] handle in
            let data = handle.availableData
            guard !data.isEmpty, let text = String(data: data, encoding: .utf8) else { return }
            let lines = text.split(whereSeparator: \.isNewline).map(String.init)
            Task { @MainActor [weak self] in
                for line in lines {
                    self?.appendLog(line)
                }
            }
        }

        proc.terminationHandler = { [weak self] terminated in
            Task { @MainActor [weak self] in
                guard let self else { return }
                self.outputPipe?.fileHandleForReading.readabilityHandler = nil
                self.outputPipe = nil
                let wasManaged = self.managedByUs
                self.managedByUs = false
                self.process = nil
                if wasManaged && terminated.terminationStatus != 0 && terminated.terminationReason != .uncaughtSignal {
                    self.state = .failed("本地服务意外退出（退出码 \(terminated.terminationStatus)），请查看日志。")
                    self.appendLog("本地服务退出，状态码：\(terminated.terminationStatus)")
                } else if wasManaged {
                    self.state = .stopped
                    self.appendLog("本地托管服务已停止。")
                }
            }
        }

        do {
            try proc.run()
            self.process = proc
            self.managedByUs = true
        } catch {
            state = .failed("无法启动 Python 服务：\(error.localizedDescription)")
            appendLog("启动异常：\(error.localizedDescription)")
        }
    }

    private static func hasCachedLocalModels() -> Bool {
        let hub = FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent(".cache/huggingface/hub")
        let required = [
            "models--mlx-community--Breeze-TTS-2-mlx-4bit",
            "models--mlx-community--whisper-small-mlx",
            "models--openai--whisper-small"
        ]
        return required.allSatisfy { FileManager.default.fileExists(atPath: hub.appendingPathComponent($0).path) }
    }

    private func waitForHealth(api: APIClient) async {
        for _ in 0..<60 {
            if !managedByUs && process == nil {
                if case .failed = state { return }
            }
            if (try? await api.fetchHealth()) != nil {
                state = .running(managed: managedByUs)
                appendLog("本地语音引擎接口已就绪。")
                return
            }
            try? await Task.sleep(nanoseconds: 350_000_000)
        }
        if case .starting = state {
            state = .failed("等待本地服务响应超时，请查看下方日志。")
        }
    }

    func stopManagedBackend() {
        guard managedByUs, let proc = process else { return }
        managedByUs = false
        outputPipe?.fileHandleForReading.readabilityHandler = nil
        outputPipe = nil
        if proc.isRunning {
            appendLog("正在关闭 App 托管的本地服务，释放内存…")
            proc.terminate()
            let deadline = Date().addingTimeInterval(3.0)
            while proc.isRunning && Date() < deadline {
                Thread.sleep(forTimeInterval: 0.05)
            }
            if proc.isRunning {
                kill(proc.processIdentifier, SIGKILL)
            }
        }
        process = nil
        state = .stopped
    }

    func appendLog(_ line: String) {
        let trimmed = line.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        let formatter = DateFormatter()
        formatter.dateFormat = "HH:mm:ss"
        logLines.append("[\(formatter.string(from: Date()))] \(trimmed)")
        if logLines.count > maxLogLines {
            logLines.removeFirst(logLines.count - maxLogLines)
        }
    }
}
