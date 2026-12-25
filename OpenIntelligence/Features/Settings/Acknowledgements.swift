//
//  Acknowledgements.swift
//  OpenIntelligence
//

import Foundation

/// The other people's work inside the app and the license text of each, read from the bundled `Acknowledgements.json`
/// (5.9.1, 2026-12-24).
///
/// The Rust packages come from the lock file of the swift-tokenizers release the app links, for Apple platforms, and
/// each text from that exact version. A change to a model, a Swift package or its version changes this file and
/// `THIRD_PARTY_NOTICES.md` with it, which `Night591AcknowledgementsTests` checks.
struct Acknowledgements: Decodable {
    struct Group: Decodable, Identifiable {
        let title: String
        let note: String?
        let items: [Item]

        var id: String { title }
    }

    struct Item: Decodable, Identifiable {
        let name: String
        let version: String?
        /// What the app uses it for, or how it was changed.
        let use: String?
        /// The license as the project states it.
        let license: String
        let link: String
        let texts: [TextReference]

        var id: String { name }
        var summary: String { [version, license].compactMap { $0 }.joined(separator: " · ") }
    }

    struct TextReference: Decodable {
        let title: String
        /// A key of `texts`, since many packages share one text.
        let text: String
    }

    let groups: [Group]
    let texts: [String: String]

    static let bundled = load()

    static func load(bundle: Bundle = .main) -> Acknowledgements? {
        guard let url = bundle.url(forResource: "Acknowledgements", withExtension: "json"),
            let data = try? Data(contentsOf: url)
        else { return nil }
        return try? JSONDecoder().decode(Acknowledgements.self, from: data)
    }
}
