import AppKit
import Darwin
import Foundation

public enum TerminationResult: Equatable, Sendable {
    case terminatedGracefully
    case forceTerminated
    case killedWithSIGKILL
    case alreadyExited
    case permissionDenied
    case failed(String)

    public var userMessage: String? {
        switch self {
        case .terminatedGracefully, .forceTerminated, .killedWithSIGKILL, .alreadyExited:
            return nil
        case .permissionDenied:
            return "无权限结束该进程（系统保护或非当前用户进程）"
        case .failed(let reason):
            return "结束失败: \(reason)"
        }
    }
}

/// Terminates running GUI applications using NSRunningApplication with optional SIGKILL escalation.
public enum ProcessTerminator {
    /// Terminates the target PID. When `force` is true, invokes `forceTerminate()` first
    /// and escalates to `SIGKILL` if the process remains alive after `escalationDelay`.
    public static func terminate(
        pid: pid_t,
        force: Bool,
        escalationDelay: Duration = .milliseconds(550)
    ) async -> TerminationResult {
        guard pid > 0, pid != ProcessInfo.processInfo.processIdentifier else {
            return .failed("无效目标 PID")
        }

        let app = await MainActor.run {
            NSRunningApplication(processIdentifier: pid)
        }

        guard let app else {
            return killExists(pid: pid) ? sendSIGKILL(pid: pid) : .alreadyExited
        }

        let alreadyDead = await MainActor.run { app.isTerminated }
        if alreadyDead {
            return .alreadyExited
        }

        let requested = await MainActor.run {
            force ? app.forceTerminate() : app.terminate()
        }

        if !force {
            return requested ? .terminatedGracefully : .failed("应用拒绝了常规退出请求")
        }

        // Poll briefly on termination state before escalating to SIGKILL.
        let step = Duration.milliseconds(110)
        var elapsed = Duration.zero
        while elapsed < escalationDelay {
            try? await Task.sleep(for: step)
            elapsed += step
            let terminated = await MainActor.run { app.isTerminated }
            if terminated || !killExists(pid: pid) {
                return .forceTerminated
            }
        }

        return sendSIGKILL(pid: pid)
    }

    private static func killExists(pid: pid_t) -> Bool {
        if Darwin.kill(pid, 0) == 0 {
            return true
        }
        return errno != ESRCH
    }

    private static func sendSIGKILL(pid: pid_t) -> TerminationResult {
        if Darwin.kill(pid, SIGKILL) == 0 {
            return .killedWithSIGKILL
        }
        switch errno {
        case ESRCH:
            return .alreadyExited
        case EPERM:
            return .permissionDenied
        default:
            let message = String(cString: strerror(errno))
            return .failed(message)
        }
    }
}
