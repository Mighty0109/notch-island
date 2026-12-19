import Foundation
import Darwin

/// 프로세스에 매핑된 모델 실행 라이브러리(PyTorch / MLX).
public struct LocalModelRuntimeLibrary: Equatable, Sendable {
    public var engine: String
    public var path: String
    public init(engine: String, path: String) { self.engine = engine; self.path = path }
}

/// torch/mlx 를 불러온 파이썬 프로세스 하나. argv 는 판정에만 쓰고 화면에는 이름만 내보낸다.
public struct LocalModelRuntimeProcess: Sendable {
    public var procName: String
    public var argv: [String]
    public var library: LocalModelRuntimeLibrary
    public var workingDirectory: String?
    public var listeningPorts: Set<Int>
    public init(procName: String, argv: [String], library: LocalModelRuntimeLibrary, workingDirectory: String?, listeningPorts: Set<Int>) {
        self.procName = procName; self.argv = argv; self.library = library
        self.workingDirectory = workingDirectory; self.listeningPorts = listeningPorts
    }
}

/// 자동 탐지의 판정(순수 함수).
enum LocalModelRuntimeParser {
    /// 메모리·CPU 가 아니라 매핑된 라이브러리 파일 이름만 본다. MLX 프로그램이 torch 를 같이 부르는 일이 있어 MLX 가 먼저다.
    static func library(in paths: [String]) -> LocalModelRuntimeLibrary? {
        var torch: String?
        for path in paths {
            let file = path.split(separator: "/").last ?? ""
            if file == "libmlx.dylib" { return .init(engine: "MLX", path: path) }
            if torch == nil, file.hasPrefix("libtorch"), file.hasSuffix(".dylib") { torch = path }
        }
        return torch.map { .init(engine: "Torch", path: $0) }
    }

    private enum Program { case code(String), module, script(String) }

    /// 인터프리터 옵션을 지나 실제 프로그램과 그 인자를 나눈다. 스크립트 뒤의 `-c` 등은 스크립트의 인자다.
    private static func program(_ argv: [String]) -> (Program, arguments: ArraySlice<String>)? {
        var i = 1
        while i < argv.count {
            let a = argv[i]
            guard a.hasPrefix("-"), a != "-" else { return (.script(a), argv[(i + 1)...]) }
            if a == "-W" || a == "-X" || a == "--check-hash-based-pycs" { i += 2; continue }
            if !a.hasPrefix("--"), !a.hasPrefix("-W"), !a.hasPrefix("-X"), let flag = a.last, flag == "c" || flag == "m" {
                guard i + 1 < argv.count else { return nil }
                return (flag == "c" ? .code(argv[i + 1]) : .module, argv[(i + 2)...])
            }
            i += 1
        }
        return nil
    }

    /// multiprocessing 이 띄운 도우미(resource_tracker · spawn_main · forkserver).
    static func isMultiprocessingHelper(argv: [String]) -> Bool {
        guard case .code(let code)? = program(argv)?.0, code.hasPrefix("from ") else { return false }
        return ["resource_tracker import", "spawn import spawn_main", "forkserver import"].contains { code.contains($0) }
    }

    /// `--model` 이 모델 이름 꼴일 때만 그 이름. 공백·URL 조각 등은 화면에 내보내지 않는다.
    private static func modelArgument(argv: [String]) -> String? {
        guard let arguments = program(argv)?.arguments,
              let name = LocalModelProcessParser.modelArgument(arguments).flatMap(LocalModelProcessParser.modelName(fromPath:)),
              name.range(of: #"^[A-Za-z0-9][A-Za-z0-9._+:-]{0,127}$"#, options: .regularExpression) != nil else { return nil }
        return name
    }

    static func model(for process: LocalModelRuntimeProcess, home: String) -> LocalModelInfo {
        let engine = process.library.engine
        if let name = modelArgument(argv: process.argv) {
            return LocalModelInfo(name: name, engine: engine, port: 0, activity: "실행 중")
        }
        return LocalModelInfo(verbatimName: projectName(process, home: home) ?? "Python", engine: engine, port: 0, activity: "실행 중")
    }

    /// 이미 보이는 것을 뺀 나머지만. 내장·설정 규칙이 잡는 프로세스와, 목록에 나온 서버의 포트를 열고 있는 프로세스는 뺀다.
    static func additions(_ processes: [LocalModelRuntimeProcess], shown: [LocalModelInfo], config: LocalModelConfig, home: String) -> [LocalModelInfo] {
        func leaf(_ name: String) -> String { name.split(separator: "/").last.map(String.init) ?? name }
        let listedPorts = Set(shown.map(\.port)).subtracting([0])
        let shownModels = Set(shown.map { leaf($0.name) })
        var seen = Set(shown.filter { $0.port == 0 }.map(\.name))
        return processes.compactMap { p in
            guard !isMultiprocessingHelper(argv: p.argv), p.listeningPorts.isDisjoint(with: listedPorts),
                  LocalModelProcessParser.audioModel(argv: p.argv) == nil,
                  LocalModelProcessParser.generatorModel(argv: p.argv) == nil,
                  config.models(procName: p.procName, argv: p.argv).isEmpty else { return nil }
            // 서버와 작업자 프로세스가 갈린 경우: 같은 모델 이름이면 서버 줄 하나로 충분하다.
            if let name = modelArgument(argv: p.argv), shownModels.contains(name) { return nil }
            let info = model(for: p, home: home)
            return seen.insert(info.name).inserted ? info : nil
        }
    }

    // MARK: 프로젝트 폴더 이름

    private static func projectName(_ process: LocalModelRuntimeProcess, home: String) -> String? {
        let cwd = process.workingDirectory
        func parts(_ path: String) -> [String]? {
            let full = path.hasPrefix("/") ? path : cwd.map { $0 + "/" + path }
            return full.map { ($0 as NSString).standardizingPath.split(separator: "/").map(String.init) }
        }
        let homeParts = home.split(separator: "/").map(String.init)
        func folder(_ input: ArraySlice<String>) -> String? {
            var p = input
            while let last = p.last, ["scripts", "src", "bin"].contains(last) { p.removeLast() }
            // 홈 폴더와 그 위(/Users 등)는 프로젝트가 아니다 — 사용자 이름을 보이지 않는다.
            guard let name = p.last, !homeParts.starts(with: p) else { return nil }
            return name
        }
        func venvOwner(_ p: [String]) -> String? {
            let root: Int // 파이썬 환경 폴더의 위치
            if p.count >= 3, p[p.count - 2] == "bin" {
                root = p.count - 3
            } else if let lib = p.indices.last(where: { $0 > 0 && $0 + 2 < p.count && p[$0] == "lib" && p[$0 + 1].hasPrefix("python") && p[$0 + 2] == "site-packages" }) {
                root = lib - 1
            } else { return nil }
            if [".venv", "venv", ".env", "env"].contains(p[root]) || p[root].hasPrefix(".venv") { return folder(p[..<root]) }
            // conda · virtualenvwrapper · uv tool 은 환경 폴더 이름이 곧 프로젝트 이름이다.
            if root > 0, ["envs", ".virtualenvs", "tools"].contains(p[root - 1]) { return p[root] }
            return nil
        }
        // 인터프리터 → 라이브러리 순서로 venv 를 찾는다(Homebrew 파이썬은 argv[0] 에 venv 경로가 남지 않는다).
        for path in [process.argv.first ?? "", process.library.path] {
            if path.contains("/"), let owner = parts(path).flatMap(venvOwner) { return owner }
        }
        if case .script(let script)? = program(process.argv)?.0, let p = parts(script) {
            if let name = venvOwner(p) ?? folder(p.dropLast()) { return name }
        }
        return cwd.flatMap(parts).flatMap { folder($0[...]) }
    }
}

/// (pid, 시작 시각)별 판정 캐시. 메모리 지도를 읽는 비용은 프로세스마다 거의 한 번만 든다.
final class LocalModelLibraryCache: @unchecked Sendable {
    /// 라이브러리는 시작 몇 초 뒤에 올라오므로 이 나이까지의 '없음'은 매번 다시 본다.
    static let youngAge: TimeInterval = 60
    /// 첫 요청 때 늦게 올리는 서버를 위해 오래된 '없음'도 이 간격으로 다시 본다.
    static let negativeLifetime: TimeInterval = 60

    private struct Entry { var start: Date; var checked: Date; var library: LocalModelRuntimeLibrary? }
    private let lock = NSLock()
    private var entries: [pid_t: Entry] = [:]

    func library(pid: pid_t, start: Date, now: Date, probe: () -> LocalModelRuntimeLibrary?) -> LocalModelRuntimeLibrary? {
        lock.lock(); defer { lock.unlock() }
        if let e = entries[pid], e.start == start {
            if let library = e.library { return library }
            let old = now.timeIntervalSince(start) >= Self.youngAge
            if old, (0..<Self.negativeLifetime).contains(now.timeIntervalSince(e.checked)) { return nil }
        }
        let library = probe()
        entries[pid] = Entry(start: start, checked: now, library: library)
        return library
    }

    func keepOnly(_ pids: Set<pid_t>) {
        lock.lock(); defer { lock.unlock() }
        entries = entries.filter { pids.contains($0.key) }
    }
}

/// 공개 libproc 호출만 쓰는 읽기 전용 조회. 읽지 못하면 빈 값.
enum LocalModelProcessReader {
    /// 같은 사용자의 프로세스일 때만 시작 시각.
    static func ownStartTime(pid: pid_t) -> Date? {
        var info = proc_bsdinfo()
        let size = Int32(MemoryLayout<proc_bsdinfo>.size)
        guard proc_pidinfo(pid, PROC_PIDTBSDINFO, 0, &info, size) == size, info.pbi_uid == getuid() else { return nil }
        return Date(timeIntervalSince1970: Double(info.pbi_start_tvsec) + Double(info.pbi_start_tvusec) / 1e6)
    }

    /// 매핑된 파일 경로(중복 제거, 주소 순서).
    static func mappedFiles(pid: pid_t) -> [String] {
        var info = proc_regionwithpathinfo()
        let size = Int32(MemoryLayout<proc_regionwithpathinfo>.size)
        var address: UInt64 = 0
        var paths: [String] = []
        var seen = Set<String>()
        for _ in 0..<200_000 {
            guard proc_pidinfo(pid, PROC_PIDREGIONPATHINFO, address, &info, size) == size else { break }
            let path = string(&info.prp_vip.vip_path)
            if !path.isEmpty, seen.insert(path).inserted { paths.append(path) }
            let next = info.prp_prinfo.pri_address &+ info.prp_prinfo.pri_size
            guard next > address else { break }
            address = next
        }
        return paths
    }

    static func workingDirectory(pid: pid_t) -> String? {
        var info = proc_vnodepathinfo()
        let size = Int32(MemoryLayout<proc_vnodepathinfo>.size)
        guard proc_pidinfo(pid, PROC_PIDVNODEPATHINFO, 0, &info, size) == size else { return nil }
        let path = string(&info.pvi_cdir.vip_path)
        return path.isEmpty ? nil : path
    }

    static func listeningPorts(pid: pid_t) -> Set<Int> {
        let stride = MemoryLayout<proc_fdinfo>.stride
        let needed = proc_pidinfo(pid, PROC_PIDLISTFDS, 0, nil, 0)
        guard needed > 0 else { return [] }
        var fds = [proc_fdinfo](repeating: proc_fdinfo(), count: Int(needed) / stride + 16)
        let got = proc_pidinfo(pid, PROC_PIDLISTFDS, 0, &fds, Int32(fds.count * stride))
        guard got > 0 else { return [] }
        var ports = Set<Int>()
        for fd in fds.prefix(Int(got) / stride) where fd.proc_fdtype == UInt32(PROX_FDTYPE_SOCKET) {
            var s = socket_fdinfo()
            let size = Int32(MemoryLayout<socket_fdinfo>.size)
            guard proc_pidfdinfo(pid, fd.proc_fd, PROC_PIDFDSOCKETINFO, &s, size) == size,
                  s.psi.soi_kind == Int32(SOCKINFO_TCP), s.psi.soi_proto.pri_tcp.tcpsi_state == Int32(TSI_S_LISTEN) else { continue }
            let raw = s.psi.soi_proto.pri_tcp.tcpsi_ini.insi_lport // 네트워크 바이트 순서
            ports.insert(Int(UInt16(bigEndian: UInt16(truncatingIfNeeded: raw))))
        }
        return ports
    }

    /// 고정 길이 C 문자 배열(튜플) → String.
    private static func string<T>(_ buffer: inout T) -> String {
        withUnsafeBytes(of: &buffer) { String(decoding: $0.prefix { $0 != 0 }, as: UTF8.self) }
    }
}
