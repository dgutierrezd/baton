import BatonCore
import Foundation
#if canImport(Translation)
import Translation
#endif

/// Apple's Translation framework (macOS 26+): a dedicated, offline translator that doesn't refuse or echo
/// like the small language model can. Only uses language pairs already installed on this Mac.
public enum SystemTranslator {
    public static func make() -> (any TextTranslating)? {
        #if canImport(Translation)
        if #available(macOS 26, *) { return InstalledTranslator() }
        #endif
        return nil
    }
}

#if canImport(Translation)
@available(macOS 26, *)
struct InstalledTranslator: TextTranslating {
    func translate(_ text: String, from source: String, to target: String) async throws -> String? {
        guard source != target else { return nil }
        let from = Locale.Language(identifier: source), to = Locale.Language(identifier: target)
        guard await LanguageAvailability().status(from: from, to: to) == .installed else { return nil }
        let session = TranslationSession(installedSource: from, target: to)
        let out = try await session.translate(text).targetText.trimmingCharacters(in: .whitespacesAndNewlines)
        return out.isEmpty ? nil : out
    }
}
#endif
