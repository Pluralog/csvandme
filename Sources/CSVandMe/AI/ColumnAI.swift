import CMCore
import Foundation
import FoundationModels

/// Translates a natural-language instruction into a `ColumnOperation` with the on-device model of
/// Apple Intelligence. The model only plans (and generates value lists if needed); execution is
/// deterministic in CMCore — so it stays fast even with millions of rows. Only “per cell” asks the
/// model for each distinct value.
///
/// The prompts and `@Guide` descriptions are German on purpose: the heuristics around them
/// (`AnonymizeStyle.requested(in:)`, `suggestedColumnTitle`) and all probing of the ~3B model
/// were done with German instructions. Translating them needs a new round of probing.
enum ColumnAI {
    /// nil = available, otherwise an explanation for the user.
    static var unavailableReason: String? {
        switch SystemLanguageModel.default.availability {
        case .available: return nil
        case .unavailable(.deviceNotEligible): return String(localized: "This Mac does not support Apple Intelligence.")
        case .unavailable(.appleIntelligenceNotEnabled):
            return String(localized: "Apple Intelligence is turned off. Turn it on in System Settings → Apple Intelligence & Siri.")
        case .unavailable(.modelNotReady): return String(localized: "The Apple Intelligence model is still loading. Please try again later.")
        case .unavailable: return String(localized: "Apple Intelligence is not available.")
        }
    }

    /// What the AI intends — `operation` is immediately executable except for `perCell`.
    struct Plan {
        var summary: String
        var operation: ColumnOperation?
        /// For “per cell”: instruction for every single value.
        var perCellInstruction: String?
        /// Titles of the columns the values come from (empty = target column itself).
        var inputs: [String] = []
        /// Suggestion in case the result should go into a new column.
        var newColumnTitle: String?
        /// GREL expression written by the model (also if it failed the check — then for refining in
        /// the editor).
        var expression: String?
    }

    struct ColumnInfo {
        var title: String
        var samples: [String]
    }

    // MARK: Planung

    @Generable(description: "Eine Operation, die auf alle Zellen einer Tabellenspalte angewendet wird")
    struct PlannedOperation {
        @Guide(description: "Art der Operation")
        var kind: Kind
        @Guide(description: "Ein kurzer deutscher Satz für den Nutzer, was passiert")
        var summary: String
        @Guide(description: "Nur bei anonymize: deutsche Bezeichnung für Pseudonyme in der Einzahl, z. B. Person, Kunde, Firma, Ort")
        var label: String?
        @Guide(description: "Nur bei fillFromList: welche Art von Werten, z. B. 'deutsche Tiernamen' oder 'Vornamen'")
        var listTopic: String?
        @Guide(description: "Nur bei fillFromList: true, wenn jeder Wert nur einmal vorkommen soll")
        var unique: Bool?
        @Guide(description: "Nur bei constant: der Wert für jede Zelle")
        var constant: String?
        @Guide(description: "Nur bei expression: GREL-Ausdruck (OpenRefine), der den Zellwert value umformt")
        var expression: String?
        @Guide(description: "Nur bei expression: der erste Beispielwert, so wie er nach der Anweisung aussehen soll")
        var expectedFirstResult: String?
        @Guide(description: "Nur bei changeCase")
        var letterCase: LetterCase?
        @Guide(description: "Nur bei perCell: Anweisung, die auf jeden einzelnen Zellwert angewendet wird")
        var instruction: String?
        @Guide(description: "Titel der Spalten, aus denen die Werte kommen, wenn die Anweisung andere Spalten nennt oder die Zielspalte leer ist; sonst leer", .maximumCount(4))
        var inputColumns: [String]?

        @Generable
        enum Kind {
            /// Personenbezogene Daten unkenntlich machen.
            case anonymize
            /// Fill cells with random values of a kind (animal names, cities …).
            case fillFromList
            /// Set all cells to the same value.
            case constant
            /// Rebuild text according to a pattern.
            case expression
            /// Change case.
            case changeCase
            /// Remove superfluous spaces.
            case trim
            /// Rephrase, translate, correct, categorize … every cell individually
            case perCell
        }

        @Generable
        enum LetterCase {
            case upper, lower, capitalized
        }
    }

    @Generable
    struct ValueList {
        @Guide(description: "Verschiedene, realistische Werte ohne Nummerierung", .count(20))
        var values: [String]
    }

    static let planInstructions = """
        Du bist Teil eines Tabelleneditors. Der Nutzer gibt eine Anweisung für eine oder mehrere \
        Spalten. Wähle die passende Operation:
        - anonymize: personenbezogene Daten unkenntlich machen (Namen, E-Mails, Telefonnummern …).
        - fillFromList: Zellen mit zufälligen Beispielwerten füllen (Tiernamen, Städte, Vornamen …).
        - constant: alle Zellen auf einen festen Wert setzen.
        - expression: Text nach festen Regeln umbauen (Datum umformatieren, Teil herausziehen, Präfix \
        entfernen, rechnen). Schreibe einen GREL-Ausdruck wie in OpenRefine, z. B. \
        value.toDate().toString("dd.MM.yyyy"), value.split(",")[0].trim(), value.replace(/^Dr\\.\\s*/, ""), \
        value.partition("@")[2], value.toNumber() * 2, value.substring(0, 5). \
        Gib in expectedFirstResult an, wie der erste Beispielwert danach aussieht.
        - changeCase: Groß- oder Kleinschreibung.
        - trim: überflüssige Leerzeichen entfernen.
        - perCell: nur wenn jeder Wert inhaltlich verstanden werden muss (übersetzen, korrigieren, \
        kategorisieren, umformulieren).
        Werte dürfen aus anderen Spalten stammen (Seitentitel aus einer URL, Domain aus einer \
        E-Mail …): nenne diese Spalten in inputColumns. Die Operation bekommt dann den Wert der \
        Eingabespalte und schreibt das Ergebnis in die Zielspalte. Etwas daraus abzuleiten ist \
        meist perCell, bei einer festen Regel expression.
        Fülle nur die Felder, die zur gewählten Operation gehören.
        """

    /// `inputs`: columns named in the instruction (reliably detected); `others`: remaining columns.
    /// If the instruction names no column (`mentionsColumns`), the model may choose one of them as
    /// input — otherwise it likes to add more unasked.
    static func plan(instruction: String, targets: [ColumnInfo], inputs: [ColumnInfo],
                     others: [ColumnInfo], mentionsColumns: Bool, dialect: Dialect = Dialect()) async throws -> Plan {
        let session = LanguageModelSession(instructions: planInstructions)
        func list(_ samples: [String], _ n: Int) -> String {
            let s = samples.prefix(n).map { "„\($0.prefix(80))“" }.joined(separator: ", ")
            return s.isEmpty ? "(leer)" : s
        }
        var prompt = "Anweisung: \(instruction)\n"
        for c in targets.prefix(4) { prompt += "Zielspalte „\(c.title)“, Beispielwerte: \(list(c.samples, 12))\n" }
        for c in inputs.prefix(4) { prompt += "Eingabespalte „\(c.title)“, Beispielwerte: \(list(c.samples, 6))\n" }
        if !others.isEmpty {
            prompt += "Weitere Spalten: " + others.prefix(15).map { "„\($0.title)“ (\(list($0.samples, 2)))" }
                .joined(separator: ", ") + "\n"
        }
        let p = try await session.respond(to: prompt, generating: PlannedOperation.self,
                                          options: GenerationOptions(samplingMode: .greedy, maximumResponseTokens: 600)).content
        let picked = mentionsColumns ? [] : others.filter { o in
            p.inputColumns?.contains { $0.caseInsensitiveCompare(o.title) == .orderedSame } == true
        }.prefix(1)
        var plan = try await operation(for: p, instruction: instruction, targets: targets, inputs: inputs + picked,
                                       dialect: dialect)
        // A title field in the schema ran on endlessly with the small model (“Veranstaltungen |
        // Veranstaltungen …”) — hence taken from the instruction.
        plan.newColumnTitle = suggestedColumnTitle(from: instruction,
                                                   excluding: (targets + inputs + others).map(\.title))
        return plan
    }

    private static func operation(for p: PlannedOperation, instruction: String, targets: [ColumnInfo],
                                  inputs: [ColumnInfo], dialect: Dialect) async throws -> Plan {
        let titles = inputs.map(\.title)
        // Empty target column without input: nothing to create anything from.
        if inputs.isEmpty, targets.allSatisfy({ $0.samples.isEmpty }),
           p.kind != .fillFromList, p.kind != .constant {
            throw ColumnAIError.noInput
        }
        // Values the operation works on: input column, otherwise target column.
        let samples = inputs.first?.samples ?? targets.first?.samples ?? []
        func plan(_ op: ColumnOperation?, perCell: String? = nil) -> Plan {
            Plan(summary: p.summary, operation: op, perCellInstruction: perCell, inputs: titles)
        }
        switch p.kind {
        case .anonymize:
            // The small model chooses the kind unreliably (mostly “mask”) — only adopt what was
            // explicitly requested, otherwise go by the data.
            let style = AnonymizeStyle.requested(in: instruction) ?? AnonymizeStyle.suggested(for: samples)
            return plan(.anonymize(style, label: p.label ?? "Person"))
        case .fillFromList:
            let topic = p.listTopic ?? instruction
            let values = try await valueList(topic: topic)
            guard !values.isEmpty else { throw ColumnAIError.emptyList }
            // The model often reads “zufällig” (random) as “unique” — only on explicit request.
            let unique = (p.unique ?? false) && ["eindeutig", "einmal", "unterschiedlich", "verschieden", "unique"]
                .contains { instruction.lowercased().contains($0) }
            return plan(.fill(values: values, unique: unique))
        case .constant:
            return plan(.constant(p.constant ?? ""))
        case .expression:
            // Check the small model's GREL on the first example; if it doesn't fit, process every
            // cell individually (slower but more reliable) — still offer the expression for
            // refining in the editor.
            let src = p.expression?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            var result = plan(nil, perCell: instruction)
            if !src.isEmpty, inputs.count <= 1, let program = try? GREL.parse(src) {
                result.expression = src
                if let first = samples.first, let expected = p.expectedFirstResult {
                    let op = ColumnOperation.expression(program)
                    if var t = try? ColumnTransformer(op, seed: 0, dialect: dialect),
                       sameResult(t.next(first), expected, dialect) {
                        result.operation = op
                        result.perCellInstruction = nil
                    }
                }
            }
            return result
        case .changeCase:
            let c: CaseStyle = switch p.letterCase ?? .upper {
            case .upper: .upper
            case .lower: .lower
            case .capitalized: .capitalized
            }
            return plan(.changeCase(c))
        case .trim:
            return plan(.trim)
        case .perCell:
            return plan(nil, perCell: p.instruction ?? instruction)
        }
    }

    /// Result equals expectation — numbers as numbers (the model likes to write “25,00” for 25 or
    /// “25.0”).
    static func sameResult(_ got: String, _ expected: String, _ dialect: Dialect) -> Bool {
        let a = got.trimmingCharacters(in: .whitespaces), b = expected.trimmingCharacters(in: .whitespaces)
        if a == b { return true }
        let local = NumberParser(dialect: dialect), plain = NumberParser(localeIdentifier: "en_US")
        guard let x = local.parse(a) ?? plain.parse(a), let y = local.parse(b) ?? plain.parse(b) else { return false }
        return abs(x - y) < 1e-9 * max(1, abs(x))
    }

    static func valueList(topic: String) async throws -> [String] {
        let session = LanguageModelSession(
            instructions: "Du erzeugst Beispieldaten für Tabellen. Antworte auf Deutsch, wenn nichts anderes verlangt ist.")
        // Several rounds of 20 — the small model stops longer lists early.
        var seen = Set<String>()
        var out: [String] = []
        for round in 0..<4 where out.count < 50 {
            var prompt = "Erzeuge 20 verschiedene Werte: \(topic)"
            if round > 0 { prompt += "\nNicht verwenden: " + out.joined(separator: ", ") }
            let list = try await session.respond(to: prompt, generating: ValueList.self,
                                                 options: GenerationOptions(temperature: 0.9, maximumResponseTokens: 500)).content
            for v in list.values.map({ $0.trimmingCharacters(in: .whitespacesAndNewlines) })
            where !v.isEmpty && seen.insert(v.lowercased()).inserted {
                out.append(v)
            }
        }
        return out
    }

    // MARK: Per cell

    @Generable
    struct BatchResult {
        @Guide(description: "Genau ein Ergebnis je Eingabewert, in derselben Reihenfolge")
        var results: [String]
    }

    static let batchSize = 12

    /// Applies `instruction` to every value (batches of 12 values, each batch in a fresh session so
    /// the small context window suffices). `progress` receives the number of finished values.
    /// `inputs`: columns the values come from (for context; with several, the values are “Title:
    /// Value | …”).
    static func transform(_ values: [String], instruction: String, inputs: [String] = [],
                          progress: @MainActor (Int) -> Void) async throws -> [String: String] {
        var out: [String: String] = [:]
        let model = SystemLanguageModel(guardrails: .permissiveContentTransformations)
        let source = inputs.isEmpty ? ""
            : "Die Werte stammen aus der Spalte " + inputs.map { "„\($0)“" }.joined(separator: " und ") + ".\n"
        let instructions = """
            Du bearbeitest Zellen einer Tabelle. \(source)Wende diese Anweisung auf jeden Wert einzeln an: \
            \(instruction)
            Gib nur das Ergebnis zurück, ohne Erklärung. Ist für einen Wert nichts zu tun, gib ihn unverändert zurück.
            """
        var i = 0
        while i < values.count {
            try Task.checkCancellation()
            let batch = Array(values[i..<min(i + batchSize, values.count)])
            let list = batch.enumerated().map { "\($0.offset + 1). \($0.element)" }.joined(separator: "\n")
            let session = LanguageModelSession(model: model, instructions: instructions)
            let r = try? await session.respond(to: "Werte:\n\(list)", generating: BatchResult.self,
                                               options: GenerationOptions(samplingMode: .greedy, maximumResponseTokens: 1200)).content
            if let r, r.results.count == batch.count {
                for (v, res) in zip(batch, r.results) { out[v] = res }
            } else {
                // count doesn't match: ask one by one
                for v in batch {
                    try Task.checkCancellation()
                    let s = LanguageModelSession(model: model, instructions: instructions)
                    let res = try await s.respond(to: v, options: GenerationOptions(samplingMode: .greedy, maximumResponseTokens: 200)).content
                    out[v] = res.trimmingCharacters(in: .whitespacesAndNewlines)
                }
            }
            i += batch.count
            await progress(i)
        }
        return out
    }

    static func message(for error: Error) -> String {
        if let e = error as? ColumnAIError { return e.localizedDescription }
        // macOS 27 reports errors as LanguageModelError, macOS 26 as GenerationError.
        if #available(macOS 27, *), let e = error as? LanguageModelError {
            switch e {
            case .guardrailViolation, .refusal:
                return String(localized: "Apple Intelligence declined the instruction (content safety). Please rephrase it.")
            case .unsupportedLanguageOrLocale:
                return String(localized: "Apple Intelligence does not support this language.")
            case .contextSizeExceeded:
                return String(localized: "The request is too long for the on-device model. Please use fewer columns or a shorter instruction.")
            default:
                break
            }
        }
        if let e = error as? LanguageModelSession.GenerationError {
            switch e {
            case .guardrailViolation, .refusal:
                return String(localized: "Apple Intelligence declined the instruction (content safety). Please rephrase it.")
            case .unsupportedLanguageOrLocale:
                return String(localized: "Apple Intelligence does not support this language.")
            case .exceededContextWindowSize:
                return String(localized: "The request is too long for the on-device model.")
            default:
                break
            }
        }
        return String(localized: "Apple Intelligence: \(error.localizedDescription)")
    }
}

enum ColumnAIError: Error, LocalizedError {
    case emptyList, noInput

    var errorDescription: String? {
        switch self {
        case .emptyList: String(localized: "The AI produced no values. Please describe it more precisely.")
        case .noInput: String(localized: "The selected column is empty. Name the column the values should come from, e.g. “… from column loc”.")
        }
    }
}
