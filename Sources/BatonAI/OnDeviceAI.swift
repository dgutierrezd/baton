import BatonCore
import Foundation
#if canImport(FoundationModels)
import FoundationModels
#endif

/// The on-device model Baton uses: Apple Intelligence via FoundationModels on macOS 26+, else an
/// `UnavailableModel` that explains why. Free, offline, and nothing leaves the Mac.
public enum OnDeviceAI {
    public static func make() -> any TextGenerating {
        #if canImport(FoundationModels)
        if #available(macOS 26, *) { return FoundationModelsGenerator() }
        #endif
        return UnavailableModel(.needsNewerMacOS)
    }
}

#if canImport(FoundationModels)
@available(macOS 26, *)
public struct FoundationModelsGenerator: TextGenerating {
    public init() {}

    public var availability: AIAvailability {
        switch SystemLanguageModel.default.availability {
        case .available: return .available
        case .unavailable(.appleIntelligenceNotEnabled): return .turnOn
        case .unavailable(.deviceNotEligible): return .notEligible
        case .unavailable(.modelNotReady): return .downloading
        case .unavailable: return .turnOn
        }
    }

    public func stream(_ prompt: AIPrompt) -> AsyncThrowingStream<String, Error> {
        run(prompt, tools: [])
    }

    public func stream(_ prompt: AIPrompt, tools: [AIToolSpec]) -> AsyncThrowingStream<String, Error> {
        run(prompt, tools: tools.map(SpecTool.init))
    }

    private func run(_ prompt: AIPrompt, tools: [any Tool]) -> AsyncThrowingStream<String, Error> {
        let availability = availability
        return AsyncThrowingStream { continuation in
            let task = Task {
                guard availability.isAvailable else {
                    continuation.finish(throwing: UnavailableModel.Unavailable(description: availability.message))
                    return
                }
                do {
                    let model = prompt.transformsText ? SystemLanguageModel(guardrails: .permissiveContentTransformations)
                                                      : SystemLanguageModel.default
                    let session = LanguageModelSession(model: model, tools: tools, instructions: prompt.instructions)
                    let stream = session.streamResponse(to: prompt.prompt, options: Self.options(prompt))
                    for try await snapshot in stream {
                        continuation.yield(snapshot.content)
                    }
                    continuation.finish()
                } catch {
                    continuation.finish(throwing: error)
                }
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }

    public func diagnose(_ prompt: AIPrompt) async throws -> FailureDiagnosis {
        let session = LanguageModelSession(instructions: prompt.instructions)
        let d = try await session.respond(to: prompt.prompt, generating: GeneratedDiagnosis.self, options: Self.options(prompt)).content
        return FailureDiagnosis(cause: d.cause, location: d.location, fix: d.fix)
    }

    public func questions(_ prompt: AIPrompt) async throws -> [String] {
        let session = LanguageModelSession(instructions: prompt.instructions)
        return try await session.respond(to: prompt.prompt, generating: GeneratedQuestions.self, options: Self.options(prompt))
            .content.questions.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }.prefix(3).map { $0 }
    }

    static func options(_ prompt: AIPrompt) -> GenerationOptions {
        GenerationOptions(temperature: prompt.temperature, maximumResponseTokens: 600)
    }
}

@available(macOS 26, *)
@Generable(description: "Why a CI run failed")
struct GeneratedDiagnosis {
    @Guide(description: "The root cause in one or two plain sentences")
    var cause: String
    @Guide(description: "The failing file, test name or step exactly as it appears in the log; empty if the log doesn't show it")
    var location: String
    @Guide(description: "A concrete suggested fix in one or two sentences")
    var fix: String
}

@available(macOS 26, *)
@Generable(description: "Clarifying questions for a ticket's reporter")
struct GeneratedQuestions {
    @Guide(description: "One to three short, specific questions", .count(1...3))
    var questions: [String]
}

/// Adapts a BatonCore `AIToolSpec` (string arguments, string result) to a FoundationModels tool.
@available(macOS 26, *)
struct SpecTool: Tool {
    typealias Arguments = GeneratedContent
    let spec: AIToolSpec
    init(_ spec: AIToolSpec) { self.spec = spec }

    var name: String { spec.name }
    var description: String { spec.description }
    var parameters: GenerationSchema {
        let properties = spec.arguments.map {
            DynamicGenerationSchema.Property(name: $0.name, description: $0.description,
                                             schema: DynamicGenerationSchema(type: String.self), isOptional: true)
        }
        // Can't fail for a flat object of optional strings.
        return (try? GenerationSchema(root: DynamicGenerationSchema(name: "\(spec.name)Arguments", properties: properties),
                                      dependencies: [])) ?? String.generationSchema
    }

    func call(arguments: GeneratedContent) async throws -> String {
        var args: [String: String] = [:]
        for a in spec.arguments {
            if let value = try? arguments.value(String?.self, forProperty: a.name) { args[a.name] = value }
        }
        return await spec.call(args)
    }
}
#endif
