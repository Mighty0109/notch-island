import XCTest
@testable import NotchIslandCore

final class LocalModelConfigTests: XCTestCase {
    // MARK: 도구

    private func makeTempDir() throws -> URL {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("ni-lmcfg-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: dir) }
        return dir
    }

    private func writeConfig(_ json: String, in dir: URL) throws -> URL {
        let url = dir.appendingPathComponent("local-models.json")
        try Data(json.utf8).write(to: url)
        return url
    }

    private func load(_ json: String) throws -> LocalModelConfig {
        LocalModelConfigLoader(url: try writeConfig(json, in: try makeTempDir())).load()
    }

    private func rule(_ proc: String = "mytool", argv: [String] = ["--fast"]) -> LocalModelConfig.ProcessRule {
        .init(name: "My-Video-Model", engine: "Metal", proc: proc, argv: argv)
    }

    // MARK: a. 정상 파싱

    func testValidFileParsesProcessesAndEndpoints() throws {
        let config = try load(#"""
        {"version":1,
         "processes":[{"name":"My-Video-Model","engine":"Metal","proc":"mytool","argv":["--fast"]}],
         "endpoints":[{"engine":"ComfyUI","port":8191,"format":"comfyQueue"}]}
        """#)
        XCTAssertEqual(config.processes, [rule()])
        XCTAssertEqual(config.endpoints, [LocalModelEndpoint(engine: "ComfyUI", port: 8191, format: .comfyQueue)])
        XCTAssertEqual(config.endpoints.first?.url.absoluteString, "http://127.0.0.1:8191/queue")
        XCTAssertEqual(config.aliases, [:])
    }

    func testAliasesRetainOnlyNonblankStringEntries() throws {
        let config = try load(#"""
        {"aliases":{"model-ref2va":"HyperFlow H3 Flash","mflux-generate-flux3":"FLUX.3 Klein",
                    "literal":" Studio/MLX-4bit.gguf ","number":7,"object":{},"null":null,
                    " ":"Blank key","\t\n":"Blank key","empty":"","blank":" \n\t"}}
        """#)
        XCTAssertEqual(config.aliases, ["model-ref2va": "HyperFlow H3 Flash", "mflux-generate-flux3": "FLUX.3 Klein",
                                        "literal": " Studio/MLX-4bit.gguf "])
    }

    func testAliasArrayDoesNotDropProcessesOrEndpoints() throws {
        let config = try load(#"""
        {"aliases":["invalid"],
         "processes":[{"name":"My-Video-Model","engine":"Metal","proc":"mytool","argv":["--fast"]}],
         "endpoints":[{"engine":"ComfyUI","port":8191,"format":"comfyQueue"}]}
        """#)
        XCTAssertEqual(config.aliases, [:])
        XCTAssertEqual(config.processes, [rule()])
        XCTAssertEqual(config.endpoints, [LocalModelEndpoint(engine: "ComfyUI", port: 8191, format: .comfyQueue)])
    }

    func testAliasesAreCappedAtThirtyTwoKeys() throws {
        let entries = (100...132).map { #""model-\#($0)":"Alias \#($0)""# }.joined(separator: ",")
        let config = try load(#"{"aliases":{\#(entries)}}"#)
        XCTAssertEqual(config.aliases.count, 32)
        XCTAssertEqual(config.aliases["model-131"], "Alias 131")
        XCTAssertNil(config.aliases["model-132"])
    }

    func testAllFourEndpointFormatsAreAccepted() throws {
        let config = try load(#"{"endpoints":[{"engine":"A","port":1,"format":"openAI"},{"engine":"B","port":65535,"format":"mlxHealth"},{"engine":"C","port":3,"format":"ollama"},{"engine":"D","port":4,"format":"comfyQueue"}]}"#)
        XCTAssertEqual(config.endpoints.map(\.format), [.openAI, .mlxHealth, .ollama, .comfyQueue])
        XCTAssertEqual(config.endpoints.map(\.port), [1, 65535, 3, 4])
    }

    // MARK: b. 파일 없음

    func testMissingFileOrDirectoryIsEmptyConfig() throws {
        let dir = try makeTempDir()
        XCTAssertEqual(LocalModelConfigLoader(url: dir.appendingPathComponent("nope.json")).load(), .empty)
        XCTAssertEqual(LocalModelConfigLoader(url: dir).load(), .empty, "디렉터리는 파일이 아니다")
    }

    // MARK: c. 깨진 JSON · 64KB

    func testBrokenJSONIsEmptyConfig() throws {
        XCTAssertEqual(try load(#"{"processes":[{"name":"x""#), .empty)
        XCTAssertEqual(try load("not json"), .empty)
        XCTAssertEqual(try load(""), .empty)
        XCTAssertEqual(try load(#"[{"engine":"A","port":1,"format":"openAI"}]"#), .empty, "최상위가 객체가 아님")
    }

    func testFileOverSixtyFourKilobytesIsIgnoredWholesale() throws {
        let valid = #"{"endpoints":[{"engine":"A","port":9001,"format":"openAI"}]}"#
        let limit = LocalModelConfig.maxFileBytes
        XCTAssertEqual(limit, 64 * 1024)
        let atLimit = valid + String(repeating: " ", count: limit - valid.utf8.count)
        XCTAssertEqual(atLimit.utf8.count, limit)
        XCTAssertEqual(try load(atLimit).endpoints.map(\.port), [9001], "정확히 64KB 는 허용")
        XCTAssertEqual(try load(atLimit + " "), .empty, "64KB+1 은 통째로 무시")
        XCTAssertEqual(try load(valid + String(repeating: " ", count: limit * 4)), .empty)
    }

    func testSizeLimitIsJudgedBeforeReadingAndFollowsSymlinks() throws {
        let dir = try makeTempDir()
        let target = try writeConfig(#"{"endpoints":[{"engine":"A","port":9002,"format":"openAI"}]}"#, in: dir)
        let link = dir.appendingPathComponent("link.json")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: target)
        XCTAssertEqual(LocalModelConfigLoader(url: link).load().endpoints.map(\.port), [9002], "심볼릭링크는 따라간다")
        let big = dir.appendingPathComponent("big.json")
        try Data(repeating: 0x20, count: LocalModelConfig.maxFileBytes + 1).write(to: big)
        let bigLink = dir.appendingPathComponent("biglink.json")
        try FileManager.default.createSymbolicLink(at: bigLink, withDestinationURL: big)
        XCTAssertEqual(LocalModelConfigLoader(url: bigLink).load(), .empty, "링크 너머의 큰 파일도 무시")
    }

    // MARK: d. 항목 단위 방어

    func testInvalidEndpointsAreDroppedAndValidOnesSurvive() throws {
        let config = try load(#"""
        {"endpoints":[
          {"engine":"Zero","port":0,"format":"openAI"},
          {"engine":"Big","port":70000,"format":"openAI"},
          {"engine":"Over","port":65536,"format":"openAI"},
          {"engine":"Neg","port":-5,"format":"openAI"},
          {"engine":"Str","port":"8191","format":"openAI"},
          {"engine":"Frac","port":81.5,"format":"openAI"},
          {"engine":"NoPort","format":"openAI"},
          {"engine":"","port":8200,"format":"openAI"},
          {"port":8201,"format":"openAI"},
          {"engine":"BadFormat","port":8202,"format":"grpc"},
          {"engine":"Case","port":8203,"format":"OPENAI"},
          {"engine":"NullFormat","port":8204,"format":null},
          "not an object",
          42,
          {"engine":"Good","port":8205,"format":"ollama"}
        ]}
        """#)
        XCTAssertEqual(config.endpoints, [LocalModelEndpoint(engine: "Good", port: 8205, format: .ollama)])
    }

    func testInvalidProcessesAreDroppedAndValidOnesSurvive() throws {
        let config = try load(#"""
        {"processes":[
          {"name":"","engine":"Metal","proc":"a","argv":[]},
          {"name":"  ","engine":"Metal","proc":"b"},
          {"name":"NoProc","engine":"Metal"},
          {"name":"EmptyProc","engine":"Metal","proc":""},
          {"name":"NoEngine","proc":"c"},
          {"name":"BadArgv","engine":"Metal","proc":"d","argv":"--fast"},
          {"name":"BadArgvElement","engine":"Metal","proc":"e","argv":["--fast",3]},
          {"name":7,"engine":"Metal","proc":"f2"},
          [],
          {"name":"OmittedArgv","engine":"Metal","proc":"g"},
          {"name":"NullArgv","engine":"Metal","proc":"h","argv":null},
          {"name":"Good","engine":"Metal","proc":"i","argv":["--x","y"]}
        ]}
        """#)
        XCTAssertEqual(config.processes.map(\.name), ["OmittedArgv", "NullArgv", "Good"])
        XCTAssertEqual(config.processes.map(\.argv), [[], [], ["--x", "y"]])
    }

    func testWrongTypeArrayDropsOnlyThatArray() throws {
        let config = try load(#"{"processes":"oops","endpoints":[{"engine":"A","port":9003,"format":"openAI"}]}"#)
        XCTAssertEqual(config.processes, [])
        XCTAssertEqual(config.endpoints.map(\.port), [9003])
    }

    func testArraysAreCappedAtThirtyTwoItems() throws {
        let endpoints = (0..<40).map { #"{"engine":"E\#($0)","port":\#(9100 + $0),"format":"openAI"}"# }.joined(separator: ",")
        let processes = (0..<40).map { #"{"name":"P\#($0)","engine":"Metal","proc":"p\#($0)"}"# }.joined(separator: ",")
        let config = try load(#"{"processes":[\#(processes)],"endpoints":[\#(endpoints)]}"#)
        XCTAssertEqual(config.endpoints.count, 32)
        XCTAssertEqual(config.endpoints.last?.port, 9131, "32번째까지만")
        XCTAssertEqual(config.processes.count, 32)
        XCTAssertEqual(config.processes.last?.name, "P31")
        // 앞 32개가 전부 잘못이면 33번째가 유효해도 살지 않는다.
        let bad = Array(repeating: #"{"engine":"X","port":0,"format":"openAI"}"#, count: 32).joined(separator: ",")
        let late = try load(#"{"endpoints":[\#(bad),{"engine":"Late","port":9200,"format":"openAI"}]}"#)
        XCTAssertEqual(late.endpoints, [])
    }

    // MARK: e. 프로세스 매칭 — 정확 일치만

    func testProcessRuleMatchesOnExactProcAndAllArgvElements() {
        let r = rule()
        let hit = r.model(procName: "mytool", argv: ["/opt/bin/mytool", "--fast", "out.mp4"])
        XCTAssertEqual(hit, LocalModelInfo(name: "My-Video-Model", engine: "Metal", port: 0, activity: "생성 중"))
        XCTAssertNotNil(r.model(procName: "mytool", argv: ["--fast"]), "argv 위치는 상관없다")
    }

    func testProcessRuleRejectsLookalikeProcNames() {
        let r = rule()
        for name in ["mytool2", "MyTool", "MYTOOL", "mytoo", "xmytool", "mytool ", " mytool", ""] {
            XCTAssertNil(r.model(procName: name, argv: ["--fast"]), "proc '\(name)' 는 정확 일치가 아니다")
        }
    }

    func testProcessRuleRejectsPartialArgvMatches() {
        let r = rule()
        XCTAssertNil(r.model(procName: "mytool", argv: ["mytool", "--fast-mode"]), "접두")
        XCTAssertNil(r.model(procName: "mytool", argv: ["mytool", "--fast=1"]))
        XCTAssertNil(r.model(procName: "mytool", argv: ["mytool", "x--fast"]), "접미")
        XCTAssertNil(r.model(procName: "mytool", argv: ["mytool", "--FAST"]), "대소문자")
        XCTAssertNil(r.model(procName: "mytool", argv: ["mytool", "a cat running --fast over a hill"]), "프롬프트 인자에 단어가 섞임")
        XCTAssertNil(r.model(procName: "mytool", argv: ["mytool"]), "argv 요소 없음")
        let two = rule(argv: ["--fast", "--hd"])
        XCTAssertNil(two.model(procName: "mytool", argv: ["mytool", "--fast"]), "argv 는 전부 있어야 한다")
        XCTAssertNotNil(two.model(procName: "mytool", argv: ["--hd", "mytool", "--fast"]))
    }

    func testEmptyArgvRuleMatchesByProcNameAlone() throws {
        XCTAssertNotNil(rule(argv: []).model(procName: "mytool", argv: []))
        XCTAssertNotNil(rule(argv: []).model(procName: "mytool", argv: ["mytool", "anything"]))
        XCTAssertNil(rule(argv: []).model(procName: "mytool2", argv: ["mytool"]))
        let omitted = try load(#"{"processes":[{"name":"N","engine":"E","proc":"mytool"}]}"#)
        XCTAssertEqual(omitted.models(procName: "mytool", argv: ["x"]).map(\.name), ["N"])
    }

    // MARK: f. Provider 가 설정 endpoint 를 실제로 조회한다

    private final class RecordingHTTP: LocalModelHTTPSource, @unchecked Sendable {
        private let lock = NSLock()
        private var urls: [String] = []
        /// port → 응답 본문
        let bodies: [Int: String]
        init(bodies: [Int: String]) { self.bodies = bodies }
        var requested: [String] { lock.lock(); defer { lock.unlock() }; return urls }
        func get(_ url: URL) async throws -> Data? {
            lock.lock(); urls.append(url.absoluteString); lock.unlock()
            return url.port.flatMap { bodies[$0] }.map { Data($0.utf8) }
        }
    }

    private static let openAIBody = #"{"data":[{"id":"org/Test-Model","loaded":true}]}"#
    private static let configuredBody = #"{"data":[{"id":"org/Configured-Model","loaded":true}]}"#

    func testProviderQueriesConfiguredEndpoint() async throws {
        let dir = try makeTempDir()
        let url = try writeConfig(#"{"endpoints":[{"engine":"Custom","port":9191,"format":"openAI"}]}"#, in: dir)
        let http = RecordingHTTP(bodies: [9191: Self.configuredBody])
        let provider = LocalModelProvider(source: http, processes: NoLocalModelProcesses(), configLoader: .init(url: url))
        let r = await provider.sample()
        XCTAssertTrue(http.requested.contains("http://127.0.0.1:9191/v1/models"))
        // Custom 엔진의 /v1/models 는 loaded:true 항목을 그대로 보여준다.
        XCTAssertEqual(r.value, [LocalModelInfo(name: "org/Configured-Model", engine: "Custom", port: 9191, activity: "로드됨")])
        // 내장 포트도 그대로 조회한다.
        XCTAssertTrue(http.requested.contains("http://127.0.0.1:11234/v1/models"))
        XCTAssertTrue(http.requested.contains("http://127.0.0.1:8188/queue"))
    }

    func testConfigCannotDuplicateOrRedefineBuiltInEndpoint() async throws {
        let dir = try makeTempDir()
        // 내장 MLX:11234 를 같은 engine+port 로 또 적고(+ format 을 바꾸려 시도), 설정끼리도 중복.
        let url = try writeConfig(#"""
        {"endpoints":[
          {"engine":"MLX","port":11234,"format":"openAI"},
          {"engine":"MLX","port":11234,"format":"comfyQueue"},
          {"engine":"Custom","port":9192,"format":"openAI"},
          {"engine":"Custom","port":9192,"format":"openAI"}
        ]}
        """#, in: dir)
        let http = RecordingHTTP(bodies: [11234: Self.openAIBody])
        let provider = LocalModelProvider(source: http, processes: NoLocalModelProcesses(), configLoader: .init(url: url))
        let r = await provider.sample()
        XCTAssertEqual(http.requested.filter { $0.contains(":11234/") }, ["http://127.0.0.1:11234/v1/models"], "내장 포트 요청은 한 번, 내장 format")
        XCTAssertEqual(http.requested.filter { $0.contains(":9192/") }.count, 1, "설정끼리 중복도 한 번")
        XCTAssertEqual(r.value?.map(\.name), ["org/Test-Model"], "format 덮어쓰기 시도가 내장 동작을 바꾸지 못함")
    }

    func testMergedEndpointsKeepBuiltInsFirstAndOnlyAdd() {
        let config = LocalModelConfig(processes: [], endpoints: [
            .init(engine: "DS4", port: 8000, format: .comfyQueue),
            .init(engine: "Other", port: 8000, format: .openAI),
            .init(engine: "New", port: 9300, format: .ollama),
        ])
        let merged = config.mergedEndpoints(into: LocalModelEndpoint.defaults)
        XCTAssertEqual(Array(merged.prefix(LocalModelEndpoint.defaults.count)), LocalModelEndpoint.defaults)
        XCTAssertEqual(merged.dropFirst(LocalModelEndpoint.defaults.count).map(\.engine), ["Other", "New"], "engine+port 가 같은 것만 합쳐진다")
        XCTAssertEqual(LocalModelConfig.empty.mergedEndpoints(into: LocalModelEndpoint.defaults), LocalModelEndpoint.defaults)
    }

    // 프로세스 이름을 아는 가짜 소스(기존 FakeProcesses 는 이름을 몰라 설정 규칙에 안 잡힌다).
    private struct NamedProcesses: LocalModelProcessSource {
        var builtInArgvs: [[String]] = []
        var entries: [LocalModelProcessEntry] = []
        func candidateArguments() -> [[String]] { builtInArgvs }
        func configuredCandidates(procNames: Set<String>) -> [LocalModelProcessEntry] { entries.filter { procNames.contains($0.procName) } }
    }

    private struct PlainFake: LocalModelProcessSource {
        func candidateArguments() -> [[String]] { [["python", "-c", "x"]] }
    }

    func testProviderShowsConfiguredProcessAlongsideBuiltIns() async throws {
        let dir = try makeTempDir()
        let url = try writeConfig(#"""
        {"processes":[
          {"name":"My-Video-Model","engine":"Metal","proc":"mytool","argv":["--fast"]},
          {"name":"Never","engine":"Metal","proc":"mytool","argv":["--slow"]},
          {"name":"MiniMax-H3","engine":"Spoof","proc":"mytool"}
        ],"aliases":{"MiniMax-H3":"Zulu","My-Video-Model":"Alpha/MLX-4bit.gguf"}}
        """#, in: dir)
        let minimax = ["/opt/python/bin/Python", "/Users/mighty/Code/minimax-h3-mlx/scripts/generate.py", "a fox"]
        let procs = NamedProcesses(builtInArgvs: [minimax], entries: [
            .init(procName: "mytool", argv: ["/x/mytool", "--fast", "a prompt"]),
            .init(procName: "mytool", argv: ["/x/mytool", "--fast", "a prompt"]),
            .init(procName: "mytool2", argv: ["/x/mytool2", "--fast"]),
        ])
        let provider = LocalModelProvider(source: RecordingHTTP(bodies: [:]), processes: procs, configLoader: .init(url: url))
        let r = await provider.sample()
        XCTAssertEqual(r.value?.map(\.name), ["Zulu", "Alpha/MLX-4bit.gguf"], "별명을 적용해도 원래 이름으로 정렬하고 중복을 제거한다")
        XCTAssertEqual(r.value?.map(\.displayName), ["Zulu", "Alpha/MLX-4bit.gguf"])
        XCTAssertEqual(r.value?.first?.engine, "MLX", "같은 이름이면 내장 결과가 남는다(Spoof 가 못 덮어씀)")
        XCTAssertEqual(r.value?.last?.detail, "Metal · 생성 중")
    }

    func testSourceWithoutProcessNamesNeverMatchesConfiguredRules() async throws {
        let url = try writeConfig(#"{"processes":[{"name":"X","engine":"E","proc":"python"}]}"#, in: try makeTempDir())
        let r = await LocalModelProvider(source: RecordingHTTP(bodies: [:]), processes: PlainFake(), configLoader: .init(url: url)).sample()
        XCTAssertEqual(r.value, [])
    }

    // MARK: g. 재시작 없이 반영

    func testSameProviderPicksUpConfigEditsBetweenSamples() async throws {
        let dir = try makeTempDir()
        let url = dir.appendingPathComponent("local-models.json") // 아직 없음
        let http = RecordingHTTP(bodies: [9193: Self.configuredBody, 9194: #"{"data":[{"id":"org/Second-Model","loaded":true}]}"#])
        let procs = NamedProcesses(entries: [.init(procName: "mytool", argv: ["mytool", "--fast"])])
        let provider = LocalModelProvider(source: http, processes: procs, configLoader: .init(url: url))

        let before = await provider.sample()
        XCTAssertEqual(before.value, [], "파일이 없으면 아무 일도 없다")
        XCTAssertFalse(http.requested.contains { $0.contains(":9193/") })

        try Data(#"{"endpoints":[{"engine":"Custom","port":9193,"format":"openAI"}]}"#.utf8).write(to: url)
        let added = await provider.sample()
        XCTAssertEqual(added.value?.map(\.name), ["org/Configured-Model"], "같은 인스턴스, 파일만 바꿨는데 새 항목이 나온다")

        try Data(#"""
        {"endpoints":[{"engine":"Custom","port":9193,"format":"openAI"},{"engine":"Custom","port":9194,"format":"openAI"}],
         "processes":[{"name":"My-Video-Model","engine":"Metal","proc":"mytool","argv":["--fast"]}]}
        """#.utf8).write(to: url)
        let more = await provider.sample()
        XCTAssertEqual(Set(more.value?.map(\.name) ?? []), ["org/Configured-Model", "org/Second-Model", "My-Video-Model"])

        try Data("{ broken".utf8).write(to: url)
        let broken = await provider.sample()
        XCTAssertEqual(broken.value, [], "깨진 파일은 다음 샘플에서 조용히 무시된다")
    }

    // MARK: h. 실제 프로세스 종단 (실제 LibprocArgvSource + 파일 로더)

    private struct NoServers: LocalModelHTTPSource {
        func get(_ url: URL) async throws -> Data? { nil }
    }

    func testRealProcessIsFoundByConfiguredNameAndArgv() async throws {
        let dir = try makeTempDir()
        // proc_name 은 실행 파일 이름이다. 서명이 깨진 /bin 복사본은 SIGKILL 되므로 ad-hoc 재서명한다.
        // /bin/sleep 은 `--ni-flag` 같은 모르는 옵션을 거부하고 바로 끝나서, 임의 인자를 받는 셸 복사본을 쓴다.
        // /bin/sh 는 잠시 뒤 /bin/bash 로 다시 exec 되어 proc_name 이 바뀌므로 /bin/bash 를 복사한다.
        let procName = "ni-cfgtest-" + String(UUID().uuidString.lowercased().filter { $0.isHexDigit }.prefix(4)) // 15자(proc_name 16자 한도)
        XCTAssertLessThanOrEqual(procName.utf8.count, 15)
        let exe = dir.appendingPathComponent(procName)
        try FileManager.default.copyItem(at: URL(fileURLWithPath: "/bin/bash"), to: exe)
        let sign = Process()
        sign.executableURL = URL(fileURLWithPath: "/usr/bin/codesign")
        sign.arguments = ["--force", "-s", "-", exe.path]
        sign.standardOutput = FileHandle.nullDevice; sign.standardError = FileHandle.nullDevice
        do { try sign.run() } catch { throw XCTSkip("codesign 실행 불가: \(error)") }
        sign.waitUntilExit()
        guard sign.terminationStatus == 0 else { throw XCTSkip("ad-hoc 재서명 실패(status \(sign.terminationStatus))") }

        let child = Process()
        let stdin = Pipe() // 쓰는 쪽을 닫을 때까지 `read` 가 막혀 있어 프로세스가 살아 있다.
        child.executableURL = exe
        child.arguments = ["-c", "read x", "--ni-flag"]
        child.standardInput = stdin
        child.standardOutput = FileHandle.nullDevice; child.standardError = FileHandle.nullDevice
        try child.run()
        defer {
            try? stdin.fileHandleForWriting.close()
            child.terminate()
            child.waitUntilExit()
        }

        func provider(proc: String, argv: [String]) throws -> LocalModelProvider {
            let argvJSON = "[" + argv.map { "\"\($0)\"" }.joined(separator: ",") + "]"
            let url = try writeConfig(#"{"processes":[{"name":"Real-Proc-Model","engine":"Metal","proc":"\#(proc)","argv":\#(argvJSON)}]}"#, in: try makeTempDir())
            return LocalModelProvider(source: NoServers(), endpoints: [], processes: LibprocArgvSource(), configLoader: .init(url: url))
        }

        func configuredModels(from provider: LocalModelProvider) async -> [LocalModelInfo]? {
            await provider.sample().value?.filter { $0.name == "Real-Proc-Model" }
        }

        let hit = try provider(proc: procName, argv: ["--ni-flag"])
        var found: [LocalModelInfo] = []
        for _ in 0..<50 where found.isEmpty { // exec 전 짧은 순간에는 이름이 아직 부모 것이다
            found = await configuredModels(from: hit) ?? []
            if found.isEmpty { try await Task.sleep(nanoseconds: 100_000_000) }
        }
        XCTAssertEqual(found, [LocalModelInfo(name: "Real-Proc-Model", engine: "Metal", port: 0, activity: "생성 중")])

        // 같은 실제 프로세스에 대해, 비슷할 뿐인 규칙은 잡히지 않는다.
        for (proc, argv) in [(String(procName.dropLast()), ["--ni-flag"]), (procName.uppercased(), ["--ni-flag"]),
                             (procName, ["--ni-fla"]), (procName, ["--ni-flag", "--missing"]), (procName, ["-c", "read", "x"])] {
            let p = try provider(proc: proc, argv: argv)
            let miss = await configuredModels(from: p)
            XCTAssertEqual(miss, [], "proc=\(proc) argv=\(argv) 는 잡히면 안 된다")
        }
        // argv 요소 하나("read x")가 통째로 일치하면 잡힌다 — 빈 argv 규칙은 이름만 본다.
        let innerProvider = try provider(proc: procName, argv: ["read x"])
        let inner = await configuredModels(from: innerProvider)
        XCTAssertEqual(inner?.map(\.name), ["Real-Proc-Model"])
        let nameOnlyProvider = try provider(proc: procName, argv: [])
        let nameOnly = await configuredModels(from: nameOnlyProvider)
        XCTAssertEqual(nameOnly?.map(\.name), ["Real-Proc-Model"])
    }
}
