import CMCore
import Foundation
import FoundationModels

/// Translates a natural-language instruction into a `ColumnOperation` with the on-device model of
/// Apple Intelligence. The model only plans (and generates value lists if needed); execution is
/// deterministic in CMCore — so it stays fast even with millions of rows. Only “per cell” asks the
/// model for each distinct value.
///
/// Prompts exist once per UI language (`Prompts.german` / `.english`, the `@Guide` descriptions in
/// `PlannedOperationDE` / `PlannedOperationEN`): with German prompts the ~3B model writes German
/// pseudonym labels (“Firma 1”) even for English instructions and explicit language hints, and vice
/// versa. Both sets were probed with typical instructions; change them only with a new round of
/// probing. The summary shown to the user is built here, not by the model.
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

    // MARK: Planning

    @Generable
    enum PlanKind {
        /// Make personal data unrecognizable.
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
    enum PlanLetterCase {
        case upper, lower, capitalized
    }

    /// What the model planned, independent of the prompt language.
    struct Planned {
        var kind: PlanKind
        var label: String?
        var listTopic: String?
        var unique: Bool?
        var constant: String?
        var expression: String?
        var expectedFirstResult: String?
        var letterCase: PlanLetterCase?
        var instruction: String?
        var inputColumns: [String]?
    }

    @Generable(description: "Eine Operation, die auf alle Zellen einer Tabellenspalte angewendet wird")
    struct PlannedOperationDE {
        @Guide(description: "Art der Operation")
        var kind: PlanKind
        @Guide(description: "Nur bei anonymize: Bezeichnung für Pseudonyme in der Einzahl, z. B. Person, Kunde, Firma, Ort")
        var label: String?
        @Guide(description: "Nur bei fillFromList: welche Art von Werten, z. B. 'Tiernamen' oder 'Vornamen'")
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
        var letterCase: PlanLetterCase?
        @Guide(description: "Nur bei perCell: Anweisung, die auf jeden einzelnen Zellwert angewendet wird")
        var instruction: String?
        @Guide(description: "Titel der Spalten, aus denen die Werte kommen, wenn die Anweisung andere Spalten nennt oder die Zielspalte leer ist; sonst leer", .maximumCount(4))
        var inputColumns: [String]?

        var planned: Planned {
            Planned(kind: kind, label: label, listTopic: listTopic, unique: unique, constant: constant,
                    expression: expression, expectedFirstResult: expectedFirstResult, letterCase: letterCase,
                    instruction: instruction, inputColumns: inputColumns)
        }
    }

    @Generable(description: "An operation applied to all cells of a table column")
    struct PlannedOperationEN {
        @Guide(description: "Kind of operation")
        var kind: PlanKind
        @Guide(description: "Only for anonymize: singular name for the pseudonyms, e.g. Person, Customer, Company, Place")
        var label: String?
        @Guide(description: "Only for fillFromList: what kind of values, e.g. 'animal names' or 'first names'")
        var listTopic: String?
        @Guide(description: "Only for fillFromList: true if every value may occur only once")
        var unique: Bool?
        @Guide(description: "Only for constant: the value for every cell")
        var constant: String?
        @Guide(description: "Only for expression: GREL expression (OpenRefine) that transforms the cell value value")
        var expression: String?
        @Guide(description: "Only for expression: the first sample value as it should look after the instruction")
        var expectedFirstResult: String?
        @Guide(description: "Only for changeCase")
        var letterCase: PlanLetterCase?
        @Guide(description: "Only for perCell: instruction applied to every single cell value")
        var instruction: String?
        @Guide(description: "Titles of the columns the values come from, if the instruction names other columns or the target column is empty; otherwise empty", .maximumCount(4))
        var inputColumns: [String]?

        var planned: Planned {
            Planned(kind: kind, label: label, listTopic: listTopic, unique: unique, constant: constant,
                    expression: expression, expectedFirstResult: expectedFirstResult, letterCase: letterCase,
                    instruction: instruction, inputColumns: inputColumns)
        }
    }

    @Generable
    struct ValueList {
        @Guide(description: "Different, realistic values without numbering", .count(20))
        var values: [String]
    }

    /// Prompt texts of one language.
    struct Prompts {
        var plan: String
        var instruction: String
        var target: String
        var input: String
        var others: String
        var empty: String
        var valueList: String
        var generate: String
        var avoid: String
        var perCell: (_ source: String, _ instruction: String) -> String
        var source: (_ columns: String) -> String
        var values: String
        /// Quotation marks of the language.
        var quote: (String) -> String

        /// German for a German UI, otherwise English.
        static var current: Prompts { UILanguage.isGerman ? german : english }

        static let german = Prompts(
            plan: """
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
                """,
            instruction: "Anweisung", target: "Zielspalte", input: "Eingabespalte", others: "Weitere Spalten",
            empty: "(leer)",
            valueList: "Du erzeugst Beispieldaten für Tabellen. Antworte auf Deutsch, wenn nichts anderes verlangt ist.",
            generate: "Erzeuge 20 verschiedene Werte", avoid: "Nicht verwenden",
            perCell: { source, instruction in
                """
                Du bearbeitest Zellen einer Tabelle. \(source)Wende diese Anweisung auf jeden Wert einzeln an: \
                \(instruction)
                Gib nur das Ergebnis zurück, ohne Erklärung. Ist für einen Wert nichts zu tun, gib ihn unverändert zurück.
                """
            },
            source: { "Die Werte stammen aus der Spalte \($0).\n" },
            values: "Werte", quote: { "„\($0)“" })

        static let english = Prompts(
            plan: """
                You are part of a spreadsheet editor. The user gives an instruction for one or more \
                columns. Choose the matching operation:
                - anonymize: make personal data unrecognizable (names, emails, phone numbers …).
                - fillFromList: fill cells with random sample values (animal names, cities, first names …).
                - constant: set all cells to one fixed value.
                - expression: rebuild text by fixed rules (reformat a date, extract a part, remove a prefix, \
                calculate). Write a GREL expression as in OpenRefine, e.g. \
                value.toDate().toString("MM/dd/yyyy"), value.split(",")[0].trim(), value.replace(/^Dr\\.\\s*/, ""), \
                value.partition("@")[2], value.toNumber() * 2, value.substring(0, 5). \
                In expectedFirstResult, state how the first sample value looks afterwards.
                - changeCase: upper or lower case.
                - trim: remove superfluous spaces.
                - perCell: only if every value must be understood by its meaning (translate, correct, \
                categorize, rephrase).
                Values may come from other columns (page title from a URL, domain from an \
                email …): name these columns in inputColumns. The operation then gets the value of the \
                input column and writes the result into the target column. Deriving something from it is \
                usually perCell, with a fixed rule expression.
                Fill only the fields that belong to the chosen operation.
                """,
            instruction: "Instruction", target: "Target column", input: "Input column", others: "Other columns",
            empty: "(empty)",
            valueList: "You generate sample data for tables. Answer in English unless asked otherwise.",
            generate: "Generate 20 different values", avoid: "Do not use",
            perCell: { source, instruction in
                """
                You edit cells of a table. \(source)Apply this instruction to every value individually: \
                \(instruction)
                Return only the result, without explanation. If there is nothing to do for a value, return it unchanged.
                """
            },
            source: { "The values come from the column \($0).\n" },
            values: "Values", quote: { "“\($0)”" })
    }

    /// `inputs`: columns named in the instruction (reliably detected); `others`: remaining columns.
    /// If the instruction names no column (`mentionsColumns`), the model may choose one of them as
    /// input — otherwise it likes to add more unasked.
    static func plan(instruction: String, targets: [ColumnInfo], inputs: [ColumnInfo],
                     others: [ColumnInfo], mentionsColumns: Bool, dialect: Dialect = Dialect()) async throws -> Plan {
        let t = Prompts.current
        let session = LanguageModelSession(instructions: t.plan)
        func list(_ samples: [String], _ n: Int) -> String {
            let s = samples.prefix(n).map { t.quote(String($0.prefix(80))) }.joined(separator: ", ")
            return s.isEmpty ? t.empty : s
        }
        var prompt = "\(t.instruction): \(instruction)\n"
        for c in targets.prefix(4) { prompt += "\(t.target) \(t.quote(c.title)), \(t.values): \(list(c.samples, 12))\n" }
        for c in inputs.prefix(4) { prompt += "\(t.input) \(t.quote(c.title)), \(t.values): \(list(c.samples, 6))\n" }
        if !others.isEmpty {
            prompt += "\(t.others): " + others.prefix(15).map { "\(t.quote($0.title)) (\(list($0.samples, 2)))" }
                .joined(separator: ", ") + "\n"
        }
        let options = GenerationOptions(samplingMode: .greedy, maximumResponseTokens: 600)
        let p = UILanguage.isGerman
            ? try await session.respond(to: prompt, generating: PlannedOperationDE.self, options: options).content.planned
            : try await session.respond(to: prompt, generating: PlannedOperationEN.self, options: options).content.planned
        // The model may pick an input only for empty target cells (what the schema says — it ignored
        // that and took “Customer ID” for “Anonymize with random names” on a filled Name column).
        // Filled targets derive from another column only when the instruction names it.
        let targetsEmpty = targets.allSatisfy { $0.samples.isEmpty }
        let picked = mentionsColumns || !targetsEmpty ? [] : others.filter { o in
            p.inputColumns?.contains { $0.caseInsensitiveCompare(o.title) == .orderedSame } == true
        }.prefix(1)
        var plan = try await operation(for: p, instruction: instruction, targets: targets, inputs: inputs + picked,
                                       dialect: dialect)
        // Fallback when the planner was unsure (user decision — any prompt should work): the narrow
        // fixed operations can't carry extras like “using random first names and animal surnames”
        // or “… and remove dashes”, so such instructions run per cell. (Asking the model whether
        // the result fits was probed and judged wrongly both ways.)
        if let op = plan.operation, hasUnservedExtras(op, instruction: instruction) {
            plan.operation = nil
            plan.perCellInstruction = instruction
            plan.summary = String(localized: "No fixed rule fits this instruction — Apple Intelligence applies it to each value individually.")
        }
        // A title field in the schema ran on endlessly with the small model (“Veranstaltungen |
        // Veranstaltungen …”) — hence taken from the instruction.
        plan.newColumnTitle = suggestedColumnTitle(from: instruction,
                                                   excluding: (targets + inputs + others).map(\.title))
        return plan
    }

    /// Operations that ignore everything but their kind can't serve an instruction with more in
    /// it. One qualifier may introduce an explicitly requested anonymization style (“Anonymize
    /// *with* random names”); any further one (“… with animal last names”) is an extra.
    static func hasUnservedExtras(_ op: ColumnOperation, instruction: String) -> Bool {
        let qualifiers = InstructionWords.qualifiers.countAsWords(in: instruction)
        switch op {
        case .anonymize:
            return qualifiers > (AnonymizeStyle.requested(in: instruction) == nil ? 0 : 1)
        case .changeCase, .trim:
            return qualifiers > 0
        default:
            return false
        }
    }

    private static func operation(for p: Planned, instruction: String, targets: [ColumnInfo],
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
            Plan(summary: summary(op, perCell: perCell != nil), operation: op, perCellInstruction: perCell, inputs: titles)
        }
        switch p.kind {
        case .anonymize:
            // The small model chooses the kind unreliably (mostly “mask”) — only adopt what was
            // explicitly requested, otherwise go by the data.
            let style = AnonymizeStyle.requested(in: instruction) ?? AnonymizeStyle.suggested(for: samples)
            let label = p.label?.trimmingCharacters(in: .whitespaces) ?? ""
            return plan(.anonymize(style, label: label.isEmpty ? String(localized: "Person") : label))
        case .fillFromList:
            let topic = p.listTopic ?? instruction
            let values = try await valueList(topic: topic)
            guard !values.isEmpty else { throw ColumnAIError.emptyList }
            // The model often reads “random” as “unique” — only on explicit request.
            let unique = (p.unique ?? false) && InstructionWords.unique.occurs(in: instruction)
            return plan(.fill(values: values, unique: unique))
        case .constant:
            return plan(.constant(p.constant ?? ""))
        case .expression:
            // Check the small model's GREL on the first example; if it doesn't fit, process every
            // cell individually (slower but more reliable). The failed expression is only offered
            // for refining in the editor when it came close — a wrong guess like
            // value.toLowerCase() for “rate the sentiment” read like an error message.
            let src = p.expression?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            var result = plan(nil, perCell: instruction)
            if !src.isEmpty, inputs.count <= 1, let program = try? GREL.parse(src),
               let first = samples.first, let expected = p.expectedFirstResult {
                let op = ColumnOperation.expression(program)
                if var t = try? ColumnTransformer(op, seed: 0, dialect: dialect) {
                    let got = t.next(first)
                    if sameResult(got, expected, dialect) {
                        result.operation = op
                        result.perCellInstruction = nil
                        result.summary = summary(op, perCell: false)
                        result.expression = src
                    } else if isClose(got, expected),
                              // an “expected result” that is (nearly) the input says nothing
                              !isClose(expected, first) {
                        result.expression = src
                        result.summary = String(localized: "The expression doesn't give the expected result for the first value — Apple Intelligence processes each value individually instead.")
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

    /// What will happen, in the UI language — built from the operation (the model's own summary
    /// came in the prompt language and could describe something else than what runs).
    static func summary(_ op: ColumnOperation?, perCell: Bool) -> String {
        switch op {
        case .anonymize?: String(localized: "Anonymizes the values.")
        case .fill(_, let unique)?:
            unique ? String(localized: "Fills the cells with values from a generated list, each value at most once.")
                : String(localized: "Fills the cells randomly with values from a generated list.")
        case .constant(let v)?: String(localized: "Sets every cell to “\(v)”.")
        case .expression?, .regexReplace?: String(localized: "Transforms every value by a fixed rule.")
        case .changeCase(.upper)?: String(localized: "Converts to uppercase.")
        case .changeCase(.lower)?: String(localized: "Converts to lowercase.")
        case .changeCase(.capitalized)?: String(localized: "Capitalizes every word.")
        case .trim?: String(localized: "Removes superfluous spaces.")
        case .mapping?, nil:
            perCell ? String(localized: "Apple Intelligence applies the instruction to each value individually.")
                : String(localized: "Nothing to do.")
        }
    }

    /// A failed expression result is near the expectation (edit distance at most a third of the
    /// longer text, case-insensitive) — then it is worth refining in the GREL editor.
    static func isClose(_ got: String, _ expected: String) -> Bool {
        let a = Array(got.lowercased().prefix(200)), b = Array(expected.lowercased().prefix(200))
        guard !a.isEmpty, !b.isEmpty else { return false }
        var row = Array(0...b.count)
        for i in 1...a.count {
            var prev = row[0]
            row[0] = i
            for j in 1...b.count {
                let cur = row[j]
                row[j] = min(row[j] + 1, row[j - 1] + 1, prev + (a[i - 1] == b[j - 1] ? 0 : 1))
                prev = cur
            }
        }
        return row[b.count] * 3 <= max(a.count, b.count)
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
        let t = Prompts.current
        let session = LanguageModelSession(instructions: t.valueList)
        // Several rounds of 20 — the small model stops longer lists early.
        var seen = Set<String>()
        var out: [String] = []
        for round in 0..<4 where out.count < 50 {
            var prompt = "\(t.generate): \(topic)"
            if round > 0 { prompt += "\n\(t.avoid): " + out.joined(separator: ", ") }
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
    struct BatchResultDE {
        @Guide(description: "Genau ein Ergebnis je Eingabewert, in derselben Reihenfolge")
        var results: [String]
    }

    @Generable
    struct BatchResultEN {
        @Guide(description: "Exactly one result per input value, in the same order")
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
        let t = Prompts.current
        let source = inputs.isEmpty ? "" : t.source(inputs.map(t.quote).joined(separator: ", "))
        let instructions = t.perCell(source, instruction)
        var i = 0
        while i < values.count {
            try Task.checkCancellation()
            let batch = Array(values[i..<min(i + batchSize, values.count)])
            let list = batch.enumerated().map { "\($0.offset + 1). \($0.element)" }.joined(separator: "\n")
            let session = LanguageModelSession(model: model, instructions: instructions)
            let prompt = "\(t.values):\n\(list)"
            let options = GenerationOptions(samplingMode: .greedy, maximumResponseTokens: 1200)
            let results = UILanguage.isGerman
                ? try? await session.respond(to: prompt, generating: BatchResultDE.self, options: options).content.results
                : try? await session.respond(to: prompt, generating: BatchResultEN.self, options: options).content.results
            if let results, results.count == batch.count {
                for (v, res) in zip(batch, results) { out[v] = res }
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
