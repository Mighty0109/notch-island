import Foundation
import Darwin

/// stdout/stderr 를 동시에 비워 pipe 포화를 피하고 실행·출력 수거 시간에 상한을 둔다.
public struct SystemLidAwakeCommandRunner: LidAwakeCommandRunner {
    public init() {}

    public func run(executable: String, arguments: [String], timeout: TimeInterval) -> LidAwakeCommandResult {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: executable)
        process.arguments = arguments
        process.currentDirectoryURL = URL(fileURLWithPath: "/")
        // 사용자 셸 설정/환경(ENV, BASH_ENV 등)을 관리자 셸에 전달하지 않는다.
        process.environment = ["PATH": "/usr/bin:/bin:/usr/sbin:/sbin", "LANG": "C", "LC_ALL": "C"]
        process.standardInput = FileHandle.nullDevice
        let output = Pipe(), error = Pipe()
        process.standardOutput = output
        process.standardError = error
        let out = CommandOutput(), err = CommandOutput()
        let outDone = DispatchSemaphore(value: 0), errDone = DispatchSemaphore(value: 0)
        drain(output, into: out, done: outDone)
        drain(error, into: err, done: errDone)
        let finished = DispatchSemaphore(value: 0)
        process.terminationHandler = { _ in finished.signal() }
        defer {
            process.terminationHandler = nil
            for pipe in [output, error] {
                pipe.fileHandleForReading.readabilityHandler = nil
                try? pipe.fileHandleForReading.close()
                try? pipe.fileHandleForWriting.close()
            }
        }
        do { try process.run() }
        catch { return .launchFailed(error.localizedDescription) }
        try? output.fileHandleForWriting.close()
        try? error.fileHandleForWriting.close()

        let seconds = timeout.isFinite ? min(120, max(0, timeout)) : 0
        let timedOut = finished.wait(timeout: .now() + seconds) == .timedOut
        if timedOut, process.isRunning {
            process.terminate()
            if finished.wait(timeout: .now() + 0.1) == .timedOut, process.isRunning {
                // 직접 실행한 자식만 종료한다. 인증된 예약은 표준 스트림을 닫은 별도 프로세스다.
                Darwin.kill(process.processIdentifier, SIGKILL)
                _ = finished.wait(timeout: .now() + 0.1)
            }
        }
        // 자손이 pipe 를 물고 있어도 종료 훅을 무기한 막지 않는다.
        let drainDeadline = DispatchTime.now() + 0.1
        _ = outDone.wait(timeout: drainDeadline)
        _ = errDone.wait(timeout: drainDeadline)
        if timedOut { return .timedOut }
        return .completed(exitCode: process.terminationStatus, stdout: out.string, stderr: err.string)
    }

    private func drain(_ pipe: Pipe, into output: CommandOutput, done: DispatchSemaphore) {
        pipe.fileHandleForReading.readabilityHandler = { handle in
            let data = (try? handle.read(upToCount: 4096)) ?? Data()
            if data.isEmpty {
                handle.readabilityHandler = nil
                done.signal()
            } else {
                output.append(data)
            }
        }
    }
}

private final class CommandOutput {
    private let lock = NSLock()
    private var bytes = Data()
    private let limit = 65_536

    func append(_ data: Data) {
        lock.lock()
        defer { lock.unlock() }
        // 저장 상한을 넘겨도 읽어 버리기를 계속해 자식의 쓰기를 막지 않는다.
        bytes.append(data.prefix(max(0, limit - bytes.count)))
    }

    var string: String {
        lock.lock()
        defer { lock.unlock() }
        return String(decoding: bytes, as: UTF8.self)
    }
}
