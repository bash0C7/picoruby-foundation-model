import Foundation
import FoundationModels

// Plain C ABI (Swift @c / SE-0495). The session lifecycle lives here so the
// mruby C glue stays pure value-marshalling. Callers must free() every non-nil
// char* returned.

@c
public func fmm_availability_check() -> UnsafeMutablePointer<CChar>? {
    switch SystemLanguageModel.default.availability {
    case .available:
        return nil
    case .unavailable(let reason):
        return strdup("\(reason)")
    }
}

private enum Outcome {
    case reply(String)
    case failure(String)
    case timedOut(String)
}

private struct Fields {
    let schema: GenerationSchema
    let names: [String]
}

private func fields(from spec: String) throws -> Fields {
    var names: [String] = []
    var properties: [DynamicGenerationSchema.Property] = []
    for line in spec.split(separator: "\n") {
        let parts = line.split(separator: "\t", omittingEmptySubsequences: false).map(String.init)
        guard parts.count >= 3 else { continue }
        let name = parts[0]
        if parts[1] == "enum" {
            let choices = DynamicGenerationSchema(name: "\(name)Choice", anyOf: Array(parts[2...]))
            properties.append(DynamicGenerationSchema.Property(name: name, schema: choices))
        } else {
            properties.append(DynamicGenerationSchema.Property(name: name, description: parts[2],
                                                               schema: DynamicGenerationSchema(type: String.self)))
        }
        names.append(name)
    }
    let root = DynamicGenerationSchema(name: "Reply", properties: properties)
    return Fields(schema: try GenerationSchema(root: root, dependencies: []), names: names)
}

private func oneLine(_ text: String) -> String {
    text.replacingOccurrences(of: "\t", with: " ").replacingOccurrences(of: "\n", with: " ")
}

private func reply(_ session: LanguageModelSession, _ prompt: String, _ fields: Fields?) async throws -> String {
    guard let fields else { return try await session.respond(to: prompt).content }
    let r = try await session.respond(to: prompt, schema: fields.schema)
    let lines = try fields.names.map { name in
        "\(name)\t\(oneLine(try r.content.value(String.self, forProperty: name)))"
    }
    return lines.joined(separator: "\n")
}

private final class SessionHandle: @unchecked Sendable {
    let session: LanguageModelSession
    private let lock = NSLock()
    private var generation = 0
    private var outcome: Outcome?
    private var work: Task<Void, Never>?

    init(_ session: LanguageModelSession) { self.session = session }

    func start(_ prompt: String, _ fields: Fields?, _ timeoutMs: Int64) {
        lock.lock()
        generation += 1
        let gen = generation
        outcome = nil
        let previous = work
        previous?.cancel()
        let session = self.session
        let job = Task {
            await previous?.value
            let result: Outcome
            do {
                result = .reply(try await reply(session, prompt, fields))
            } catch {
                result = .failure("\(error)")
            }
            self.finish(gen, result)
        }
        work = job
        lock.unlock()
        guard timeoutMs > 0 else { return }
        Task {
            try? await Task.sleep(for: .milliseconds(timeoutMs))
            if self.finish(gen, .timedOut("no reply within \(timeoutMs) ms")) { job.cancel() }
        }
    }

    @discardableResult
    func finish(_ gen: Int, _ result: Outcome) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        guard gen == generation, outcome == nil else { return false }
        outcome = result
        return true
    }

    func poll() -> Outcome? {
        lock.lock()
        defer { lock.unlock() }
        let result = outcome
        outcome = nil
        return result
    }
}

@c
public func fmm_session_new(_ instructions: UnsafePointer<CChar>?) -> UnsafeMutableRawPointer {
    let text = instructions.map { String(cString: $0) }
    let session = LanguageModelSession(model: SystemLanguageModel.default, instructions: text)
    return Unmanaged.passRetained(SessionHandle(session)).toOpaque()
}

@c
public func fmm_session_free(_ handle: UnsafeMutableRawPointer) {
    Unmanaged<SessionHandle>.fromOpaque(handle).release()
}

@c
public func fmm_session_start(
    _ handle: UnsafeMutableRawPointer,
    _ prompt: UnsafePointer<CChar>,
    _ spec: UnsafePointer<CChar>?,
    _ timeout_ms: Int64,
    _ error_out: UnsafeMutablePointer<UnsafeMutablePointer<CChar>?>
) -> Int32 {
    error_out.pointee = nil
    var built: Fields?
    if let spec {
        do {
            built = try fields(from: String(cString: spec))
        } catch {
            error_out.pointee = strdup("\(error)")
            return 1
        }
    }
    Unmanaged<SessionHandle>.fromOpaque(handle).takeUnretainedValue()
        .start(String(cString: prompt), built, timeout_ms)
    return 0
}

@c
public func fmm_session_poll(
    _ handle: UnsafeMutableRawPointer,
    _ text_out: UnsafeMutablePointer<UnsafeMutablePointer<CChar>?>
) -> Int32 {
    text_out.pointee = nil
    switch Unmanaged<SessionHandle>.fromOpaque(handle).takeUnretainedValue().poll() {
    case .none:
        return 3
    case .reply(let txt):
        text_out.pointee = strdup(txt)
        return 0
    case .failure(let msg):
        text_out.pointee = strdup(msg)
        return 1
    case .timedOut(let msg):
        text_out.pointee = strdup(msg)
        return 2
    }
}
