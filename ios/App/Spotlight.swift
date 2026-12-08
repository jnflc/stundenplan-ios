import Foundation
import CoreSpotlight
import UniformTypeIdentifiers

/// Lehrkräfte, Klassen, Räume und Fächer in der iOS-Suche – Tippen öffnet den Stundenplan.
enum Spotlight {
    static let domain = "de.privat.stundenplan.catalog"

    static func index(_ entries: [CatalogEntry]) {
        let items: [CSSearchableItem] = entries.map { e in
            let attrs = CSSearchableItemAttributeSet(contentType: UTType.content)
            let label = typeLabel(e.type)
            attrs.title = e.long.isEmpty || e.long == e.short ? e.short : "\(e.short) – \(e.long)"
            attrs.displayName = attrs.title
            attrs.contentDescription = "\(label) · Stundenplan öffnen"
            attrs.keywords = [e.short, e.long, e.display, label, "Stundenplan"].filter { !$0.isEmpty }
            return CSSearchableItem(uniqueIdentifier: "\(e.type)|\(e.key)", domainIdentifier: domain, attributeSet: attrs)
        }
        let index = CSSearchableIndex.default()
        index.deleteSearchableItems(withDomainIdentifiers: [domain]) { _ in
            index.indexSearchableItems(items) { error in
                if let error { NSLog("[Spotlight] %@", error.localizedDescription) }
            }
        }
    }

    static func clear() {
        CSSearchableIndex.default().deleteSearchableItems(withDomainIdentifiers: [domain]) { _ in }
    }

    /// "TEACHER|i:12" → "/plan/TEACHER/i:12"
    static func route(for identifier: String) -> String? {
        let parts = identifier.split(separator: "|", maxSplits: 1).map(String.init)
        guard parts.count == 2 else { return nil }
        return "/plan/\(parts[0])/\(parts[1])"
    }

    static func typeLabel(_ type: String) -> String {
        switch type {
        case "TEACHER": return "Lehrkraft"
        case "CLASS": return "Klasse"
        case "ROOM": return "Raum"
        case "SUBJECT": return "Fach"
        default: return "Stundenplan"
        }
    }
}
