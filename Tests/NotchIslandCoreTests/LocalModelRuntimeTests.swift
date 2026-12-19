import XCTest
import Darwin
@testable import NotchIslandCore

private let noLocalModelConfig = LocalModelConfigLoader(url: URL(fileURLWithPath: "/nonexistent/notch-island-test/local-models.json"))

/// 설정 없이 torch/mlx 라이브러리로 파이썬 모델 프로세스를 찾는 자동 탐지. 살아 있는 프로세스에 기대지 않는다.
final class LocalModelRuntimeTests: XCTestCase {
    private typealias Parser = LocalModelRuntimeParser
    private static let home = "/Users/tester"
    private static let torchLib = "/Users/tester/Code/ideogram46-mac/.venv/lib/python3.12/site-packages/torch/lib/libtorch_cpu.dylib"
    private static let secret = "A secret prompt about a fox"

    private func process(_ argv: [String], engine: String = "Torch", library: String = "/opt/lib/libtorch.dylib", cwd: String? = nil,
                         ports: Set<Int> = [], procName: String = "python3.12") -> LocalModelRuntimeProcess {
        LocalModelRuntimeProcess(procName: procName, argv: argv, library: .init(engine: engine, path: library),
                                 workingDirectory: cwd, listeningPorts: ports)
    }

    private var ideogram: LocalModelRuntimeProcess {
        process(["/Users/tester/Code/ideogram46-mac/.venv/bin/python", "-I", "/Users/tester/Code/ideogram46-mac/gen.py", "--prompt", Self.secret],
                library: Self.torchLib)
    }

    private func comfy(port: Int = 8188) -> LocalModelRuntimeProcess {
        process(["/Users/tester/ComfyUI-Installs/ComfyUI/ComfyUI/.venv/bin/python3", "-s", "ComfyUI/main.py", "--port", "\(port)"],
                cwd: "/Users/tester/ComfyUI-Installs/ComfyUI", ports: [port])
    }

    // MARK: 라이브러리 판정

    func testLibraryVerdictKnowsTorchAndMLXOnly() {
        let sp = "/p/.venv/lib/python3.12/site-packages"
        XCTAssertEqual(Parser.library(in: ["/usr/lib/dyld", "\(sp)/torch/lib/libtorch_cpu.dylib"])?.engine, "Torch")
        XCTAssertEqual(Parser.library(in: ["\(sp)/mlx/lib/libmlx.dylib"]), .init(engine: "MLX", path: "\(sp)/mlx/lib/libmlx.dylib"))
        XCTAssertEqual(Parser.library(in: ["\(sp)/torch/lib/libtorch.dylib", "\(sp)/mlx/lib/libmlx.dylib"])?.engine, "MLX",
                       "MLX 프로그램이 torch 를 같이 불러와도 MLX")
        XCTAssertNil(Parser.library(in: ["\(sp)/onnxruntime/capi/onnxruntime_pybind11_state.so", "\(sp)/onnxruntime/capi/libonnxruntime.1.20.dylib"]))
        XCTAssertNil(Parser.library(in: ["/tmp/libtorch/readme.txt", "/tmp/libtorch.dylib.txt", "/tmp/mylibmlx.dylib"]), "파일 이름만 본다")
        XCTAssertNil(Parser.library(in: []))
    }

    // MARK: multiprocessing 도우미

    func testMultiprocessingHelpersAreRecognisedByTheirCodeOnly() {
        let py = "/p/.venv/bin/python"
        XCTAssertTrue(Parser.isMultiprocessingHelper(argv: [py, "-I", "-c", "from multiprocessing.resource_tracker import main;main(8)"]))
        XCTAssertTrue(Parser.isMultiprocessingHelper(argv: [py, "-s", "-c", "from multiprocessing.spawn import spawn_main; spawn_main(tracker_fd=5, pipe_handle=7)", "--multiprocessing-fork"]))
        XCTAssertTrue(Parser.isMultiprocessingHelper(argv: [py, "-c", "from multiprocessing.forkserver import main; main(3, 4, [], **{})"]))
        XCTAssertFalse(Parser.isMultiprocessingHelper(argv: [py, "gen.py", "--prompt", "from multiprocessing.spawn import spawn_main"]), "프롬프트는 보지 않는다")
        XCTAssertFalse(Parser.isMultiprocessingHelper(argv: [py, "gen.py", "-c", "from multiprocessing.spawn import spawn_main"]), "스크립트 뒤의 -c 는 스크립트의 인자")
        XCTAssertFalse(Parser.isMultiprocessingHelper(argv: [py, "-c", "import torch"]))
        XCTAssertFalse(Parser.isMultiprocessingHelper(argv: []))
    }

    // MARK: 이름

    private func name(_ p: LocalModelRuntimeProcess) -> String { Parser.model(for: p, home: Self.home).name }

    func testNameIsTheFolderHoldingTheVenvAndIsShownVerbatim() {
        let m = Parser.model(for: ideogram, home: Self.home)
        XCTAssertEqual(m.name, "ideogram46-mac")
        XCTAssertEqual(m.displayName, "ideogram46-mac", "폴더 이름은 모델 파일명처럼 쪼개지 않는다")
        XCTAssertEqual(m.detail, "Torch · 실행 중")
        XCTAssertEqual(m.port, 0)
    }

    func testNameFallsBackFromInterpreterToLibraryScriptAndWorkingDirectory() {
        // Homebrew 프레임워크 파이썬은 argv[0] 에서 venv 경로가 사라진다.
        let brew = "/opt/homebrew/Cellar/python@3.12/3.12.8/Frameworks/Python.framework/Versions/3.12/Resources/Python.app/Contents/MacOS/Python"
        XCTAssertEqual(name(process([brew, "gen.py"], library: Self.torchLib)), "ideogram46-mac")
        XCTAssertEqual(name(process([brew, "/Users/tester/Code/my-proj/scripts/run.py"])), "my-proj")
        XCTAssertEqual(name(process([brew, "run.py"], cwd: "/Users/tester/Code/rel-proj")), "rel-proj")
        XCTAssertEqual(name(process([brew, "-m", "pkg.train"], cwd: "/Users/tester/Code/mod-proj")), "mod-proj")
        XCTAssertEqual(name(process([".venv/bin/python", "run.py"], cwd: "/Users/tester/Code/rel-venv")), "rel-venv")
        XCTAssertEqual(name(process(["/Users/tester/miniconda3/envs/flux/bin/python", "-c", "x"], cwd: "/")), "flux")
        XCTAssertEqual(name(process(["/Users/tester/.local/share/uv/tools/some-tool/bin/python", "/Users/tester/.local/bin/some-tool"])), "some-tool")
    }

    func testNameNeverRevealsHomeFolderOrArguments() {
        for argv in [["/Users/tester/.venv/bin/python", "/Users/tester/run.py", "--prompt", Self.secret],
                     ["python3", "-c", "import torch  # \(Self.secret)"], ["python3"], []] {
            XCTAssertEqual(name(process(argv, cwd: "/Users/tester")), "Python")
        }
    }

    func testModelArgumentGivesRepositoryName() {
        let py = "/Users/tester/Code/proj/.venv/bin/python"
        XCTAssertEqual(name(process([py, "-m", "mlx_lm.server", "--model", "mlx-community/Qwen3-8B-4bit"])), "Qwen3-8B-4bit")
        XCTAssertEqual(name(process([py, "run.py", "--model=/Users/tester/.cache/huggingface/hub/models--org--Nice-Model/snapshots/abcdef1234/"])), "Nice-Model")
        for bad in [["--model"], ["--model", Self.secret], ["--model", "--prompt"], ["--model="], ["--model", "https://host/x?token=abc"]] {
            XCTAssertEqual(name(process([py, "run.py"] + bad)), "proj", "이름 꼴이 아니면 폴더 이름: \(bad)")
        }
    }

    // MARK: 판정 캐시

    func testCacheRechecksYoungNegativesAndKeepsPositives() {
        let cache = LocalModelLibraryCache()
        let t0 = Date(timeIntervalSince1970: 1_000_000)
        var probes = 0
        func check(_ pid: pid_t = 7, start: Date, at: Date, finds: LocalModelRuntimeLibrary?) -> LocalModelRuntimeLibrary? {
            cache.library(pid: pid, start: start, now: at) { probes += 1; return finds }
        }
        let torch = LocalModelRuntimeLibrary(engine: "Torch", path: "/x/libtorch.dylib")
        XCTAssertNil(check(start: t0, at: t0.addingTimeInterval(1), finds: nil))
        XCTAssertNil(check(start: t0, at: t0.addingTimeInterval(6), finds: nil))
        XCTAssertEqual(probes, 2, "갓 뜬 프로세스의 '없음'은 매번 다시 본다")
        XCTAssertEqual(check(start: t0, at: t0.addingTimeInterval(11), finds: torch), torch)
        XCTAssertEqual(check(start: t0, at: t0.addingTimeInterval(9_999), finds: nil), torch)
        XCTAssertEqual(probes, 3, "'있음'은 다시 읽지 않는다")
        XCTAssertNil(check(start: t0.addingTimeInterval(10_000), at: t0.addingTimeInterval(10_001), finds: nil), "PID 재사용은 새 프로세스")
        XCTAssertEqual(probes, 4)
    }

    func testCacheRechecksOldNegativesOnlyOccasionallyAndForgetsDeadProcesses() {
        let cache = LocalModelLibraryCache()
        let start = Date(timeIntervalSince1970: 1_000_000), now = start.addingTimeInterval(86_400)
        var probes = 0
        func check(after s: TimeInterval) { _ = cache.library(pid: 7, start: start, now: now.addingTimeInterval(s)) { probes += 1; return nil } }
        for s in stride(from: 0.0, to: 60, by: 5) { check(after: s) }
        XCTAssertEqual(probes, 1)
        check(after: 60)
        XCTAssertEqual(probes, 2, "늦게 라이브러리를 부르는 서버를 위해 가끔 다시 본다")
        cache.keepOnly([8])
        check(after: 61)
        XCTAssertEqual(probes, 3)
    }

    // MARK: 카드 목록

    private struct Source: LocalModelProcessSource {
        var entries: [LocalModelProcessEntry] = []
        var runtime: [LocalModelRuntimeProcess] = []
        func candidateArguments() -> [[String]] { entries.map(\.argv) }
        func configuredCandidates(procNames: Set<String>) -> [LocalModelProcessEntry] { entries.filter { procNames.contains($0.procName) } }
        func runtimeProcesses(now: Date) -> [LocalModelRuntimeProcess] { runtime }
    }

    private struct HTTP: LocalModelHTTPSource {
        var bodies: [Int: String] = [:]
        var failing: Set<Int> = []
        func get(_ url: URL) async throws -> Data? {
            if let port = url.port, failing.contains(port) { throw URLError(.timedOut) }
            return url.port.flatMap { bodies[$0] }.map { Data($0.utf8) }
        }
    }

    private func sample(_ runtime: [LocalModelRuntimeProcess], entries: [LocalModelProcessEntry]? = nil, http: HTTP = HTTP(),
                        config: LocalModelConfigLoader = noLocalModelConfig) async -> [LocalModelInfo] {
        let all = entries ?? runtime.map { .init(procName: $0.procName, argv: $0.argv) }
        return await LocalModelProvider(source: http, processes: Source(entries: all, runtime: runtime), configLoader: config).sample().value ?? []
    }

    private func config(_ json: String) throws -> LocalModelConfigLoader {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("ni-runtime-\(UUID().uuidString).json")
        try Data(json.utf8).write(to: url)
        addTeardownBlock { try? FileManager.default.removeItem(at: url) }
        return .init(url: url)
    }

    private static let idleQueue = #"{"queue_running":[],"queue_pending":[]}"#
    private static let busyQueue = #"{"queue_running":[[1,"id",{"a":{"inputs":{"unet_name":"ltx.safetensors"}}}]],"queue_pending":[]}"#

    func testSampleAddsTorchAndMLXProcessesButNotHelpers() async {
        let mlx = process(["/Users/tester/Code/mlx-thing/.venv/bin/python", "run.py"], engine: "MLX")
        let helper = process(["/Users/tester/Code/other/.venv/bin/python", "-c", "from multiprocessing.spawn import spawn_main; spawn_main()", "--multiprocessing-fork"])
        let models = await sample([ideogram, ideogram, mlx, helper])
        XCTAssertEqual(models.map(\.name), ["ideogram46-mac", "mlx-thing"])
        XCTAssertEqual(models.map(\.detail), ["Torch · 실행 중", "MLX · 실행 중"])
        XCTAssertFalse(models.contains { "\($0)".contains(Self.secret) })
    }

    func testAliasAppliesToAutomaticName() async throws {
        let models = await sample([ideogram], config: try config(#"{"aliases":{"ideogram46-mac":"Ideogram 4.6"}}"#))
        XCTAssertEqual(models.map(\.name), ["Ideogram 4.6"])
        XCTAssertEqual(models.map { $0.shortName() }, ["Ideogram 4.6"])
    }

    func testBuiltInAndConfiguredDetectionsWin() async throws {
        let minimax = process(["/Users/tester/Code/minimax-h3-mlx/.venv/bin/python", "/Users/tester/Code/minimax-h3-mlx/scripts/generate.py", "a fox"], engine: "MLX")
        let ltx = process(["/Users/tester/Code/ltx-2-mlx/.venv/bin/python", "/Users/tester/Code/ltx-2-mlx/.venv/bin/ltx-2-mlx", "generate"], engine: "MLX", procName: "python3.11")
        let rules = try config(#"{"processes":[{"name":"LTX-2.5","engine":"MLX","proc":"python3.11","argv":["generate"]}]}"#)
        let models = await sample([minimax, ltx], config: rules)
        XCTAssertEqual(models.map(\.name), ["LTX-2.5", "MiniMax-H3"])
        XCTAssertTrue(models.allSatisfy { $0.activity == "생성 중" })
    }

    func testServerListedByEndpointIsNotRepeated() async {
        let server = process(["/Users/tester/Code/mlx-srv/.venv/bin/python", "serve.py"], engine: "MLX", ports: [11234, 5000])
        let http = HTTP(bodies: [11234: #"{"data":[{"id":"org/Test-Model","loaded":true}]}"#])
        let models = await sample([server, ideogram], http: http)
        XCTAssertEqual(models.map(\.name), ["org/Test-Model", "ideogram46-mac"])
        // 포트를 여는 부모와 모델을 올린 자식이 갈려도 같은 모델 이름이면 한 번만.
        let worker = process(["python", "worker.py", "--model", "org/Test-Model"], engine: "MLX")
        let once = await sample([worker], http: http)
        XCTAssertEqual(once.map(\.name), ["org/Test-Model"])
    }

    func testServerWhoseEndpointSaysNothingIsStillFound() async {
        let server = process(["/Users/tester/Code/my-api/.venv/bin/python", "serve.py"], ports: [8000])
        let silent = await sample([server])
        XCTAssertEqual(silent.map(\.name), ["my-api"], "404 = 목록에 없음")
        let failed = await sample([server], http: HTTP(failing: [8000]))
        XCTAssertEqual(failed.map(\.name), ["my-api"])
    }

    func testComfyIdleShowsWaitingAndRunningShowsModelOnce() async {
        let idle = await sample([comfy()], http: HTTP(bodies: [8188: Self.idleQueue]))
        XCTAssertEqual(idle, [LocalModelInfo(name: "ComfyUI", engine: "ComfyUI", port: 8188, activity: "대기 중")])
        XCTAssertEqual(idle.first?.detail, "ComfyUI :8188 · 대기 중")
        let running = await sample([comfy()], http: HTTP(bodies: [8188: Self.busyQueue]))
        XCTAssertEqual(running, [LocalModelInfo(name: "ltx.safetensors", engine: "ComfyUI", port: 8188, activity: "실행 중")])
        let down = await sample([])
        XCTAssertEqual(down, [])
    }

    func testComfyOnUnknownPortIsShownBesideAnIdleOne() async {
        let models = await sample([comfy(), comfy(port: 8299)], http: HTTP(bodies: [8188: Self.idleQueue]))
        XCTAssertEqual(models.map(\.detail), ["ComfyUI :8188 · 대기 중", "Torch · 실행 중"])
        XCTAssertEqual(models.map(\.name), ["ComfyUI", "ComfyUI"])
    }

    func testComfyJobWithoutBaseModelIsNotCalledIdle() async {
        let body = #"{"queue_running":[[1,"id",{"a":{"inputs":{"model_name":"upscaler.safetensors"}}}]],"queue_pending":[]}"#
        let models = await sample([comfy()], http: HTTP(bodies: [8188: body]))
        XCTAssertEqual(models.map(\.detail), ["Torch · 실행 중"])
    }

    // MARK: libproc 읽기 (이 테스트 프로세스 자신)

    func testLibprocReadersWorkOnOwnProcessAndFailQuietly() throws {
        XCTAssertTrue(LocalModelProcessReader.mappedFiles(pid: getpid()).contains { $0.hasSuffix(".xctest/Contents/MacOS/NotchIslandPackageTests") })
        XCTAssertEqual(LocalModelProcessReader.workingDirectory(pid: getpid()).map { URL(fileURLWithPath: $0).resolvingSymlinksInPath().path },
                       URL(fileURLWithPath: FileManager.default.currentDirectoryPath).resolvingSymlinksInPath().path)
        let start = try XCTUnwrap(LocalModelProcessReader.ownStartTime(pid: getpid()))
        XCTAssertTrue((0..<86_400).contains(Date().timeIntervalSince(start)))

        let fd = socket(AF_INET, SOCK_STREAM, 0)
        defer { close(fd) }
        var addr = sockaddr_in()
        addr.sin_family = sa_family_t(AF_INET); addr.sin_addr.s_addr = inet_addr("127.0.0.1")
        var len = socklen_t(MemoryLayout<sockaddr_in>.size)
        withUnsafeMutablePointer(to: &addr) { p in
            p.withMemoryRebound(to: sockaddr.self, capacity: 1) { sa in
                XCTAssertEqual(Darwin.bind(fd, sa, len), 0)
                XCTAssertEqual(getsockname(fd, sa, &len), 0)
            }
        }
        let port = Int(UInt16(bigEndian: addr.sin_port))
        XCTAssertFalse(LocalModelProcessReader.listeningPorts(pid: getpid()).contains(port))
        XCTAssertEqual(Darwin.listen(fd, 1), 0)
        XCTAssertTrue(LocalModelProcessReader.listeningPorts(pid: getpid()).contains(port))

        for pid: pid_t in [1, 9_999_999] { // 남의 프로세스 · 없는 프로세스
            XCTAssertEqual(LocalModelProcessReader.mappedFiles(pid: pid), [])
            XCTAssertNil(LocalModelProcessReader.ownStartTime(pid: pid))
            XCTAssertEqual(LocalModelProcessReader.listeningPorts(pid: pid), [])
        }
    }

    /// 이 맥에서 읽기 전용 실측: NOTCH_ISLAND_REAL_LOCAL_MODELS=1 scripts/test.sh --filter testLiveReadOnly
    func testLiveReadOnlyDetection() async throws {
        guard ProcessInfo.processInfo.environment["NOTCH_ISLAND_REAL_LOCAL_MODELS"] == "1" else { throw XCTSkip("실측 전용") }
        let source = LibprocArgvSource()
        func cpuMs() -> Double { Double(clock_gettime_nsec_np(CLOCK_PROCESS_CPUTIME_ID)) / 1e6 }
        func measure(_ label: String, _ body: () -> Void) {
            let c = cpuMs(), t = DispatchTime.now().uptimeNanoseconds
            body()
            print(String(format: "LIVE %@: wall %.2f ms, cpu %.2f ms", label, Double(DispatchTime.now().uptimeNanoseconds - t) / 1e6, cpuMs() - c))
        }
        for i in 1...3 { measure("argv scan (existing) #\(i)") { _ = source.candidateArguments() } }
        for i in 1...6 { measure("runtime scan (new) #\(i)") { _ = source.runtimeProcesses(now: Date()) } }
        for p in source.runtimeProcesses(now: Date()) {
            let m = LocalModelRuntimeParser.model(for: p, home: NSHomeDirectory())
            print("LIVE process: \(m.name) · \(m.detail) · ports \(p.listeningPorts.sorted()) · helper \(LocalModelRuntimeParser.isMultiprocessingHelper(argv: p.argv))")
        }
        let card = await LocalModelProvider().sample()
        for m in card.value ?? [] { print("LIVE card: \(m.name) · \(m.detail)") }
        print("LIVE card status: \(card.status), \(card.value?.count ?? 0) rows")
    }
}
