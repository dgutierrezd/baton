import Foundation

// On-device AI (Apple Intelligence). BatonCore only builds prompts, trims inputs and checks outputs; the
// model itself sits behind `TextGenerating`, implemented with FoundationModels in the app and faked in tests.
// Nothing here talks to a server.

/// What the on-device model is asked: fixed instructions plus the user turn, both already trimmed to budget.
public struct AIPrompt: Sendable, Equatable {
    public var instructions: String
    public var prompt: String
    /// 0…1; nil = the model's default. Regenerate asks for more variety.
    public var temperature: Double?
    /// Rewrites/translates the user's own text: the model uses guardrails meant for transforming content
    /// (the default ones block translating ordinary text that merely mentions sensitive topics).
    public var transformsText: Bool
    public init(instructions: String, prompt: String, temperature: Double? = nil, transformsText: Bool = false) {
        self.instructions = instructions; self.prompt = prompt; self.temperature = temperature
        self.transformsText = transformsText
    }

    /// Rough size of the whole request, for budget checks.
    public var estimatedTokens: Int { PromptBudget.tokens(instructions) + PromptBudget.tokens(prompt) }
}

/// A dedicated translator (Apple's Translation framework). Languages are BCP-47 codes ("en", "es").
/// Returns nil when it can't translate this pair on this Mac (not installed, unsupported, same language).
public protocol TextTranslating: Sendable {
    func translate(_ text: String, from source: String, to target: String) async throws -> String?
}

/// Whether Apple Intelligence can run here, with a user-facing reason when it can't.
public enum AIAvailability: Sendable, Equatable {
    case available
    case unavailable(String)

    public var isAvailable: Bool { self == .available }
    public var message: String {
        switch self {
        case .available: "Apple Intelligence is on — Baton's AI runs on this Mac."
        case .unavailable(let reason): reason
        }
    }

    public static let turnOn = AIAvailability.unavailable("Turn on Apple Intelligence in System Settings to use Baton's on-device AI.")
    public static let notEligible = AIAvailability.unavailable("This Mac doesn't support Apple Intelligence, so Baton's AI features are hidden.")
    public static let downloading = AIAvailability.unavailable("Apple Intelligence is still getting ready (downloading its model). Try again in a few minutes.")
    public static let needsNewerMacOS = AIAvailability.unavailable("Baton's on-device AI needs macOS 26 or later with Apple Intelligence.")
}

/// A tool the model may call while answering "Ask Baton". Arguments are strings (all optional); the result
/// is short text the model reads. Tools that would change something only *propose* it (see `AskRecorder`).
public struct AIToolSpec: Sendable {
    public struct Argument: Sendable, Equatable {
        public let name: String
        public let description: String
        public init(_ name: String, _ description: String) { self.name = name; self.description = description }
    }
    public let name: String
    public let description: String
    public let arguments: [Argument]
    public let call: @Sendable ([String: String]) async -> String
    public init(name: String, description: String, arguments: [Argument] = [],
                call: @escaping @Sendable ([String: String]) async -> String) {
        self.name = name; self.description = description; self.arguments = arguments; self.call = call
    }
}

/// The on-device language model, as Baton uses it. Streams are *cumulative*: each element is the full text so far.
public protocol TextGenerating: Sendable {
    var availability: AIAvailability { get }
    func stream(_ prompt: AIPrompt) -> AsyncThrowingStream<String, Error>
    /// One turn with tool calling.
    func stream(_ prompt: AIPrompt, tools: [AIToolSpec]) -> AsyncThrowingStream<String, Error>
    /// Guided generation: why a CI run failed.
    func diagnose(_ prompt: AIPrompt) async throws -> FailureDiagnosis
    /// Guided generation: up to three short questions.
    func questions(_ prompt: AIPrompt) async throws -> [String]
}

extension TextGenerating {
    /// Runs a stream to the end and returns the final text.
    public func complete(_ prompt: AIPrompt) async throws -> String {
        var last = ""
        for try await text in stream(prompt) { last = text }
        return last
    }
}

/// Used when the model can't run (older macOS, Apple Intelligence off). Every call fails with the reason.
public struct UnavailableModel: TextGenerating {
    public let availability: AIAvailability
    public init(_ availability: AIAvailability) { self.availability = availability }
    public struct Unavailable: Error, CustomStringConvertible {
        public let description: String
        public init(description: String) { self.description = description }
    }
    public func stream(_ prompt: AIPrompt) -> AsyncThrowingStream<String, Error> {
        AsyncThrowingStream { $0.finish(throwing: Unavailable(description: availability.message)) }
    }
    public func stream(_ prompt: AIPrompt, tools: [AIToolSpec]) -> AsyncThrowingStream<String, Error> { stream(prompt) }
    public func diagnose(_ prompt: AIPrompt) async throws -> FailureDiagnosis { throw Unavailable(description: availability.message) }
    public func questions(_ prompt: AIPrompt) async throws -> [String] { throw Unavailable(description: availability.message) }
}

/// "Why did CI fail?" as structured output.
public struct FailureDiagnosis: Sendable, Equatable, Codable {
    public var cause: String
    /// File, test or step, when the log names one.
    public var location: String
    public var fix: String
    public init(cause: String, location: String, fix: String) { self.cause = cause; self.location = location; self.fix = fix }

    /// For Copy.
    public var text: String {
        var lines = ["Cause: \(cause)"]
        if !location.isEmpty { lines.append("Where: \(location)") }
        lines.append("Suggested fix: \(fix)")
        return lines.joined(separator: "\n")
    }
}

/// The on-device model's window is about 4k tokens for instructions + input + answer, so every input is trimmed.
public enum PromptBudget {
    public static let contextTokens = 4_096
    /// Conservative: English averages ~4 characters per token; code and logs fewer.
    public static func tokens(_ s: String) -> Int { Int((Double(s.count) / 3.2).rounded(.up)) }

    /// Cuts at a word boundary and adds "…". Newlines are kept.
    public static func clip(_ s: String, maxChars: Int) -> String {
        let t = s.trimmingCharacters(in: .whitespacesAndNewlines)
        guard t.count > maxChars, maxChars > 1 else { return t }
        var cut = String(t.prefix(maxChars - 1))
        if let space = cut.lastIndex(where: { $0 == " " || $0 == "\n" }), cut.distance(from: cut.startIndex, to: space) > maxChars / 2 {
            cut = String(cut[..<space])
        }
        return cut.trimmingCharacters(in: .whitespacesAndNewlines) + "…"
    }

    /// The newest lines that fit in `maxChars` (each clipped to `perLine` first), in their original order,
    /// plus how many older lines were dropped.
    public static func newest(_ lines: [String], maxChars: Int, perLine: Int) -> (kept: [String], dropped: Int) {
        var kept: [String] = []
        var used = 0
        for line in lines.reversed() {
            let clipped = clip(line, maxChars: perLine)
            if used + clipped.count + 1 > maxChars && !kept.isEmpty { break }
            if used + clipped.count + 1 > maxChars {   // even the newest line alone is too long: shorten it
                kept.append(clip(clipped, maxChars: maxChars))
                used = maxChars
                break
            }
            kept.append(clipped)
            used += clipped.count + 1
        }
        return (kept.reversed(), lines.count - kept.count)
    }
}

/// Turns model errors into one calm, user-facing sentence. Works on the error's description so it covers
/// both the macOS 26 (`GenerationError`) and macOS 27 (`LanguageModelError`) spellings.
public enum AIFailure {
    public static func message(for error: Error) -> String {
        if error is CancellationError { return "Stopped." }
        if let unavailable = error as? UnavailableModel.Unavailable { return unavailable.description }
        return message(describing: String(describing: error) + " " + String(reflecting: error))
    }

    public static func message(describing raw: String) -> String {
        let d = raw.lowercased()
        if d.contains("contextsize") || d.contains("contextwindow") || d.contains("context window") {
            return "That was too much to read at once for the on-device model. Baton trimmed what it could — try again, or write this one yourself."
        }
        if d.contains("guardrail") {
            return "Apple Intelligence's safety check stopped this draft. Try rewording the request, or write it yourself."
        }
        if d.contains("refusal") || d.contains("refused") {
            return "The on-device model declined to write this. Try Regenerate, or write it yourself."
        }
        if d.contains("unsupportedlanguage") || d.contains("unsupported language") {
            return "The on-device model doesn't support this language yet."
        }
        if d.contains("ratelimited") || d.contains("concurrentrequests") {
            return "Apple Intelligence is busy with another request. Try again in a moment."
        }
        if d.contains("assetsunavailable") || d.contains("modelnotready") {
            return AIAvailability.downloading.message
        }
        if d.contains("timeout") || d.contains("timed out") {
            return "The on-device model took too long. Try again."
        }
        return "Couldn't generate this on your Mac. Try again."
    }
}
