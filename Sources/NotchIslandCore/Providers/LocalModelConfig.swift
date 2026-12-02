import Foundation
import Darwin

/// 사용자 설정 파일(`~/.config/notch-island/local-models.json`)로 "local models" 항목과 표시 별명을 추가한다.
/// 내장 포트·프로세스 규칙을 끄거나 덮어쓸 수 없고, 파일이 없거나 깨져도 내장 동작은 그대로다.
public struct LocalModelConfig: Sendable, Equatable {
    /// 포트 없이 도는 생성 프로그램 한 줄. 판정은 전부 정확 일치(`==`)다 — 부분 문자열·접두 일치는 없다.
    public struct ProcessRule: Sendable, Equatable {
        public var name: String
        public var engine: String
        public var proc: String
        public var argv: [String]

        /// proc_name 이 `proc` 와 같고, 규칙의 `argv` 문자열이 모두 실제 argv 요소 하나와 통째로 같을 때만 잡는다.
        /// 규칙 `argv` 가 비어 있으면 이름 일치만 본다.
        public func model(procName: String, argv actual: [String]) -> LocalModelInfo? {
            guard procName == proc, argv.allSatisfy({ actual.contains($0) }) else { return nil }
            return LocalModelInfo(name: name, engine: engine, port: 0, activity: "생성 중")
        }
    }

    public var processes: [ProcessRule]
    public var endpoints: [LocalModelEndpoint]
    public var aliases: [String: String] = [:]

    public static let empty = LocalModelConfig(processes: [], endpoints: [])
    public static let maxFileBytes = 64 * 1024
    public static let maxItemsPerArray = 32

    /// 설정이 읽기 대상으로 넓힌 프로세스 이름들.
    public var processNames: Set<String> { Set(processes.map(\.proc)) }

    /// 내장 목록 뒤에 설정 endpoint 를 붙인다. engine+port 가 같은 것은 내장(또는 앞선 항목)이 이긴다 —
    /// 같은 서버에 요청을 두 번 보내지 않고, 설정이 내장 포트의 format 을 바꾸지도 못한다.
    public func mergedEndpoints(into builtIn: [LocalModelEndpoint]) -> [LocalModelEndpoint] {
        var merged = builtIn
        for endpoint in endpoints where !merged.contains(where: { $0.engine == endpoint.engine && $0.port == endpoint.port }) {
            merged.append(endpoint)
        }
        return merged
    }

    public func models(procName: String, argv: [String]) -> [LocalModelInfo] {
        processes.compactMap { $0.model(procName: procName, argv: argv) }
    }

    // MARK: 파싱 — 항목 단위로 관대하게, 파일 단위로 엄격하게

    /// JSON 이 깨졌거나 최상위가 객체가 아니면 빈 설정. 잘못된 항목은 그 항목만 건너뛴다.
    public static func parse(_ data: Data) -> LocalModelConfig {
        guard let raw = try? JSONDecoder().decode(RawFile.self, from: data) else { return .empty }
        // 33번째부터는 유효 여부와 무관하게 읽지 않는다(앞 32개 원소만 검사).
        let processes = (raw.processes ?? []).prefix(maxItemsPerArray).compactMap { $0.value?.rule }
        let endpoints = (raw.endpoints ?? []).prefix(maxItemsPerArray).compactMap { $0.value?.endpoint }
        let rawAliases = raw.aliases ?? [:]
        var aliases: [String: String] = [:]
        // JSON 객체의 키는 순서가 없으므로 정렬한 키에 상한을 적용한다.
        for name in rawAliases.keys.sorted().prefix(maxItemsPerArray) {
            guard let alias = rawAliases[name]?.value, !isBlank(name), !isBlank(alias) else { continue }
            aliases[name] = alias
        }
        return LocalModelConfig(processes: processes, endpoints: endpoints, aliases: aliases)
    }

    private static func isBlank(_ s: String) -> Bool { s.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }

    /// 항목 하나가 깨져도 전체 배열이나 객체의 디코딩이 실패하지 않게 감싼다.
    private struct Lossy<T: Decodable>: Decodable {
        let value: T?
        init(from decoder: Decoder) throws { value = try? T(from: decoder) }
    }

    private struct RawFile: Decodable {
        var processes: [Lossy<RawProcess>]?
        var endpoints: [Lossy<RawEndpoint>]?
        var aliases: [String: Lossy<String>]?
        private enum Keys: String, CodingKey { case processes, endpoints, aliases }
        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: Keys.self)
            // 각 키의 타입이 틀려도 다른 설정은 읽는다.
            processes = try? c.decode([Lossy<RawProcess>].self, forKey: .processes)
            endpoints = try? c.decode([Lossy<RawEndpoint>].self, forKey: .endpoints)
            aliases = try? c.decode([String: Lossy<String>].self, forKey: .aliases)
        }
    }

    private struct RawProcess: Decodable {
        var name: String
        var engine: String
        var proc: String
        var argv: [String]? // 생략·null 은 이름만 본다. 타입이 틀리면 항목 전체가 빠진다(느슨한 매칭 방지).

        var rule: ProcessRule? {
            guard !LocalModelConfig.isBlank(name), !LocalModelConfig.isBlank(engine), !LocalModelConfig.isBlank(proc) else { return nil }
            return ProcessRule(name: name, engine: engine, proc: proc, argv: argv ?? [])
        }
    }

    private struct RawEndpoint: Decodable {
        var engine: String
        var port: Int
        var format: String

        var endpoint: LocalModelEndpoint? {
            guard !LocalModelConfig.isBlank(engine), (1...65535).contains(port) else { return nil }
            let known: [String: LocalModelEndpoint.Format] = [
                "openAI": .openAI, "mlxHealth": .mlxHealth, "ollama": .ollama, "comfyQueue": .comfyQueue,
            ]
            guard let f = known[format] else { return nil }
            return LocalModelEndpoint(engine: engine, port: port, format: f)
        }
    }
}

/// 설정 파일 읽기. `LocalModelProvider.sample()` 이 호출마다 부르므로 캐시하지 않는다(작은 파일).
public struct LocalModelConfigLoader: Sendable {
    public var url: URL

    public static var defaultURL: URL {
        FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".config/notch-island/local-models.json")
    }

    public init(url: URL = LocalModelConfigLoader.defaultURL) { self.url = url }

    /// 파일 없음·읽기 실패·64KB 초과·JSON 오류는 모두 조용히 빈 설정.
    public func load() -> LocalModelConfig {
        guard let data = Self.readBounded(url) else { return .empty }
        return LocalModelConfig.parse(data)
    }

    /// 크기 상한은 읽기 **전에** fstat 으로 판정하고(심볼릭링크는 따라간다), 읽을 때도 상한+1 바이트에서 멈춘다.
    /// 일반 파일이 아니면(FIFO·디렉터리) 읽지 않는다.
    static func readBounded(_ url: URL) -> Data? {
        let limit = LocalModelConfig.maxFileBytes
        let fd = open(url.path, O_RDONLY | O_NONBLOCK | O_CLOEXEC)
        guard fd >= 0 else { return nil }
        defer { close(fd) }
        var st = stat()
        guard fstat(fd, &st) == 0, (st.st_mode & S_IFMT) == S_IFREG, st.st_size <= off_t(limit) else { return nil }
        var data = Data()
        var chunk = [UInt8](repeating: 0, count: 8192)
        while data.count <= limit {
            let n = read(fd, &chunk, chunk.count)
            if n < 0 { return nil }
            if n == 0 { break }
            data.append(chunk, count: n)
        }
        return data.count <= limit ? data : nil
    }
}
