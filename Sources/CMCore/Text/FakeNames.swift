import Foundation

/// Made-up full names for anonymization (`AnonymizeStyle.fakeName`): common first and last names
/// per UI language, combined. Offline and deterministic — no model involved. 40 × 40 = 1,600
/// combinations per language; beyond that names get a number.
public enum FakeNames {
    public struct List: Sendable {
        public let first: [String]
        public let last: [String]
        public var count: Int { first.count * last.count }
        public func name(_ k: Int) -> String { "\(first[k % first.count]) \(last[(k / first.count) % last.count])" }
    }

    public static func list(language: String = UILanguage.code) -> List {
        switch String(language.prefix(2)) {
        case "de": german
        case "fr": french
        case "es": spanish
        default: english
        }
    }

    static let english = List(
        first: ["James", "Mary", "Robert", "Patricia", "John", "Jennifer", "Michael", "Linda", "David", "Elizabeth",
                "William", "Barbara", "Richard", "Susan", "Joseph", "Jessica", "Thomas", "Sarah", "Charles", "Karen",
                "Daniel", "Nancy", "Matthew", "Lisa", "Anthony", "Betty", "Mark", "Sandra", "Steven", "Ashley",
                "Paul", "Emily", "Andrew", "Donna", "Joshua", "Michelle", "Kevin", "Carol", "Brian", "Amanda"],
        last: ["Smith", "Johnson", "Williams", "Brown", "Jones", "Garcia", "Miller", "Davis", "Rodriguez", "Martinez",
               "Wilson", "Anderson", "Taylor", "Thomas", "Moore", "Jackson", "Martin", "Lee", "Thompson", "White",
               "Harris", "Clark", "Lewis", "Robinson", "Walker", "Young", "Allen", "King", "Wright", "Scott",
               "Hill", "Green", "Adams", "Baker", "Nelson", "Carter", "Mitchell", "Roberts", "Turner", "Phillips"])

    static let german = List(
        first: ["Anna", "Lukas", "Sophie", "Jonas", "Marie", "Leon", "Laura", "Felix", "Lena", "Paul",
                "Julia", "Maximilian", "Hannah", "Tim", "Lea", "Jan", "Sarah", "Niklas", "Katharina", "Moritz",
                "Johanna", "Tobias", "Clara", "David", "Emma", "Simon", "Lisa", "Florian", "Mia", "Philipp",
                "Charlotte", "Sebastian", "Nina", "Daniel", "Paula", "Stefan", "Ida", "Michael", "Greta", "Thomas"],
        last: ["Müller", "Schmidt", "Schneider", "Fischer", "Weber", "Meyer", "Wagner", "Becker", "Schulz", "Hoffmann",
               "Schäfer", "Koch", "Bauer", "Richter", "Klein", "Wolf", "Schröder", "Neumann", "Schwarz", "Zimmermann",
               "Braun", "Krüger", "Hofmann", "Hartmann", "Lange", "Schmitt", "Werner", "Schmitz", "Krause", "Meier",
               "Lehmann", "Schmid", "Schulze", "Maier", "Köhler", "Herrmann", "König", "Walter", "Mayer", "Huber"])

    static let french = List(
        first: ["Camille", "Louis", "Léa", "Gabriel", "Manon", "Hugo", "Chloé", "Lucas", "Inès", "Arthur",
                "Jade", "Jules", "Louise", "Adam", "Emma", "Raphaël", "Alice", "Nathan", "Lina", "Thomas",
                "Sarah", "Théo", "Juliette", "Paul", "Zoé", "Maxime", "Clara", "Antoine", "Anna", "Julien",
                "Élise", "Nicolas", "Margaux", "Pierre", "Lucie", "Mathieu", "Pauline", "Benoît", "Céline", "Olivier"],
        last: ["Martin", "Bernard", "Dubois", "Thomas", "Robert", "Richard", "Petit", "Durand", "Leroy", "Moreau",
               "Simon", "Laurent", "Lefebvre", "Michel", "Garcia", "David", "Bertrand", "Roux", "Vincent", "Fournier",
               "Morel", "Girard", "André", "Lefèvre", "Mercier", "Dupont", "Lambert", "Bonnet", "François", "Martinez",
               "Legrand", "Garnier", "Faure", "Rousseau", "Blanc", "Guérin", "Muller", "Henry", "Roussel", "Nicolas"])

    static let spanish = List(
        first: ["Lucía", "Hugo", "Sofía", "Martín", "María", "Pablo", "Paula", "Daniel", "Valeria", "Alejandro",
                "Carmen", "Javier", "Elena", "David", "Laura", "Adrián", "Marta", "Diego", "Sara", "Álvaro",
                "Claudia", "Mario", "Irene", "Sergio", "Alba", "Jorge", "Ana", "Carlos", "Julia", "Manuel",
                "Noa", "Iván", "Cristina", "Raúl", "Andrea", "Rubén", "Natalia", "Pedro", "Isabel", "Luis"],
        last: ["García", "Rodríguez", "González", "Fernández", "López", "Martínez", "Sánchez", "Pérez", "Gómez", "Martín",
               "Jiménez", "Ruiz", "Hernández", "Díaz", "Moreno", "Muñoz", "Álvarez", "Romero", "Alonso", "Gutiérrez",
               "Navarro", "Torres", "Domínguez", "Vázquez", "Ramos", "Gil", "Ramírez", "Serrano", "Blanco", "Molina",
               "Morales", "Suárez", "Ortega", "Delgado", "Castro", "Ortiz", "Rubio", "Marín", "Sanz", "Núñez"])
}
