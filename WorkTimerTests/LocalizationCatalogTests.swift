//
//  LocalizationCatalogTests.swift
//  WorkTimerTests
//
//  Chaque langue livrée contient tous les textes, avec les mêmes arguments,
//  et l'allemand suisse respecte l'orthographe suisse (pas de « ß »).
//

import Foundation
import Testing
@testable import WorkTimer

@Suite("Traductions")
struct LocalizationCatalogTests {
    private static let languages = ["fr", "en", "de", "de-CH"]

    private func strings(_ table: String, _ language: String) throws -> [String: String] {
        let url = try #require(Bundle.main.url(
            forResource: table, withExtension: "strings", subdirectory: nil, localization: language))
        return try #require(NSDictionary(contentsOf: url) as? [String: String])
    }

    private func arguments(in value: String) -> [String] {
        let pattern = /%(?:\d+\$)?[-+ 0]*\d*(?:\.\d+)?(?:l{0,2}[du]|@|f|%)|\$\{\w+\}/
        return value.matches(of: pattern).map { String($0.output) }.sorted()
    }

    @Test("Langue complète", arguments: languages, ["Localizable", "AppShortcuts", "InfoPlist"])
    func languageIsComplete(language: String, table: String) throws {
        let reference = try strings(table, "fr")
        let translated = try strings(table, language)
        #expect(!reference.isEmpty)
        #expect(Set(reference.keys) == Set(translated.keys))
        for (key, value) in reference {
            let other = translated[key] ?? ""
            #expect(!other.isEmpty, "Vide : \(key)")
            #expect(arguments(in: value) == arguments(in: other), "Arguments différents : \(key)")
        }
    }

    @Test("Allemand suisse : pas de ß, vocabulaire suisse")
    func swissGerman() throws {
        for table in ["Localizable", "AppShortcuts", "InfoPlist"] {
            for (key, value) in try strings(table, "de-CH") {
                #expect(!value.contains("ß"), "\(key)")
                #expect(!value.contains("Urlaub"), "\(key)")
            }
        }
        #expect(try strings("Localizable", "de-CH")["workDayType.vacation"] == "Ferien")
    }

    // MARK: - Catalogues du widget et de la montre

    /// Catalogues des autres cibles, lus depuis le dépôt : leurs bundles ne
    /// sont pas accessibles depuis l'hôte de test de l'app.
    private static let extensionCatalogs = [
        "WorkTimerWidget/Localizable.xcstrings",
        "WorkTimerWatch/Localizable.xcstrings"
    ]

    /// Valeurs du catalogue par clé puis par langue.
    private func catalog(_ path: String) throws -> [String: [String: String]] {
        let url = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .appendingPathComponent(path)
        let data = try Data(contentsOf: url)
        let root = try #require(JSONSerialization.jsonObject(with: data) as? [String: Any])
        let entries = try #require(root["strings"] as? [String: Any])
        var result: [String: [String: String]] = [:]
        for (key, entry) in entries {
            let localizations = (entry as? [String: Any])?["localizations"] as? [String: Any] ?? [:]
            var values: [String: String] = [:]
            for (language, localization) in localizations {
                let unit = (localization as? [String: Any])?["stringUnit"] as? [String: Any]
                values[language] = unit?["value"] as? String
            }
            result[key] = values
        }
        return result
    }

    @Test("Widget et montre : langue complète", arguments: extensionCatalogs)
    func extensionCatalogIsComplete(path: String) throws {
        let entries = try catalog(path)
        #expect(!entries.isEmpty)
        for (key, values) in entries {
            // Le français est la langue source : sans traduction, la clé fait foi.
            let reference = values["fr"] ?? key
            for language in Self.languages {
                let value = values[language] ?? ""
                #expect(!value.isEmpty, "Vide : \(key) (\(language))")
                #expect(arguments(in: reference) == arguments(in: value),
                        "Arguments différents : \(key) (\(language))")
            }
        }
    }

    @Test("Widget et montre : pas de ß, vocabulaire suisse", arguments: extensionCatalogs)
    func extensionSwissGerman(path: String) throws {
        for (key, values) in try catalog(path) {
            let value = values["de-CH"] ?? ""
            #expect(!value.contains("ß"), "\(key)")
            #expect(!value.contains("Urlaub"), "\(key)")
        }
    }

    @Test("Widget et montre : même abréviation des jours que l'app", arguments: ["de", "de-CH"])
    func dayAbbreviationMatchesApp(language: String) throws {
        let appAbbreviation = try #require(try strings("Localizable", language)["time.days.short"])
        let widget = try #require(try catalog(Self.extensionCatalogs[0])["widget.days.short"]?[language])
        let watch = try #require(try catalog(Self.extensionCatalogs[1])["watch.days.short"]?[language])
        #expect(widget.hasSuffix(" \(appAbbreviation)"))
        #expect(watch.hasSuffix(" \(appAbbreviation)"))
    }

    @Test("Pluriel de la suppression", arguments: [
        ("fr", "1 journée ?", "3 journées ?"), ("en", "1 day?", "3 days?"),
        ("de", "1 Tag ", "3 Tage "), ("de-CH", "1 Tag ", "3 Tage ")
    ])
    func deletionPlural(language: String, one: String, other: String) throws {
        let path = try #require(Bundle.main.path(forResource: language, ofType: "lproj"))
        let bundle = try #require(Bundle(path: path))
        let format = bundle.localizedString(forKey: "delete.confirm.message", value: nil, table: nil)
        let locale = Locale(identifier: language)
        #expect(String(format: format, locale: locale, 1).contains(one))
        #expect(String(format: format, locale: locale, 3).contains(other))
    }
}
