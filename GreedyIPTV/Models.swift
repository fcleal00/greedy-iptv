import Foundation

struct Channel: Identifiable, Hashable, Codable {
    var id: Int { number }
    var number: Int
    let name: String
    let url: String
    let logo: String?
    let group: String
    var tvgID: String = ""      // iptv-org id without @SD/@HD, used to match the EPG
    var country: String = ""    // BR / US
    var types: [String] = []    // all content types (Filmes, Séries, Notícias…)

    func belongs(to g: String) -> Bool { group == g || types.contains(g) }
    var isVOD: Bool { url.contains("archive.org/download/") || url.contains("tile.loc.gov/") || url.contains("upload.wikimedia.org/") }
    var flag: String { country == "BR" ? "🇧🇷" : country == "US" ? "🇺🇸" : country.isEmpty ? "" : "🌎" }

    /// AVPlayer não toca MPEG-TS cru. Links Xtream /live/...ts viram .m3u8 (HLS), que o provedor também serve.
    var playableURL: URL? {
        var s = url
        if s.contains("/live/") {
            if s.lowercased().hasSuffix(".ts") { s = String(s.dropLast(3)) + ".m3u8" }
            else if let u = URL(string: s), u.pathExtension.isEmpty { s += ".m3u8" }
        }
        return URL(string: s)
    }
}

struct Playlist: Identifiable, Codable, Hashable {
    var id = UUID()
    var name: String
    var remoteURL: String?
    var guideURL: String? = nil   // XMLTV guide of the provider (e.g. Xtream xmltv.php)
}

enum M3UParser {
    static func baseID(_ s: String?) -> String {
        (s ?? "").components(separatedBy: "@")[0].trimmingCharacters(in: .whitespaces).lowercased()
    }

    static func parse(_ text: String) -> [Channel] {
        var out: [Channel] = []
        var a: [String: String] = [:], name: String?, group: String?
        for raw in text.components(separatedBy: .newlines) {
            let line = raw.trimmingCharacters(in: .whitespaces)
            if line.isEmpty { continue }
            if line.hasPrefix("#EXTINF") {
                a = attributes(in: line)
                group = a["group-title"]
                name = displayName(in: line) ?? a["tvg-name"]
            } else if line.hasPrefix("#EXTGRP:") {
                group = String(line.dropFirst(8)).trimmingCharacters(in: .whitespaces)
            } else if !line.hasPrefix("#") {
                let g = (group?.isEmpty == false) ? group! : "Sem grupo"
                let fallback = URL(string: line)?.lastPathComponent ?? "Canal"
                out.append(Channel(
                    number: out.count + 1,
                    name: (name?.isEmpty == false) ? name! : fallback,
                    url: line,
                    logo: (a["tvg-logo"]?.isEmpty == false) ? a["tvg-logo"] : nil,
                    group: g,
                    tvgID: baseID(a["tvg-id"]),
                    country: (a["tvg-country"] ?? "").uppercased(),
                    types: a["tvg-categories"].map { $0.components(separatedBy: ";") } ?? [g]))
                a = [:]; name = nil; group = nil
            }
        }
        return out
    }

    private static let attrRegex = try! NSRegularExpression(pattern: #"([\w-]+)="([^"]*)""#)

    static func attributes(in line: String) -> [String: String] {
        var result: [String: String] = [:]
        let ns = line as NSString
        for m in attrRegex.matches(in: line, range: NSRange(location: 0, length: ns.length)) {
            result[ns.substring(with: m.range(at: 1)).lowercased()] = ns.substring(with: m.range(at: 2))
        }
        return result
    }

    /// Nome do canal = texto após a primeira vírgula fora de aspas.
    static func displayName(in line: String) -> String? {
        var inQuotes = false
        for i in line.indices {
            let c = line[i]
            if c == "\"" { inQuotes.toggle() }
            else if c == ",", !inQuotes {
                return String(line[line.index(after: i)...]).trimmingCharacters(in: .whitespaces)
            }
        }
        return nil
    }
}
