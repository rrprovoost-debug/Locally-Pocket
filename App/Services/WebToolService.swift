import Foundation

enum WebToolService {
    private static let userAgent = "Mozilla/5.0 (iPhone; CPU iPhone OS 18_0 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/18.0 Mobile/15E148 Safari/604.1"

    private static let session: URLSession = {
        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = 12
        config.timeoutIntervalForResource = 15
        config.httpAdditionalHeaders = ["User-Agent": userAgent]
        return URLSession(configuration: config)
    }()

    static func webSearch(query: String, maxResults: Int = 5) async -> String {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return "Search query is empty." }

        if let ddg = try? await searchDuckDuckGo(query: trimmed, maxResults: maxResults), !ddg.isEmpty {
            return ddg
        }

        if let wiki = try? await searchWikipedia(query: trimmed, maxResults: maxResults), !wiki.isEmpty {
            return wiki
        }

        return "Web search failed (device may be offline or search endpoint returned no results)."
    }

    static func fetchPage(urlString: String, maxChars: Int = 2200) async -> String {
        let trimmed = urlString.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let url = URL(string: trimmed),
              let scheme = url.scheme?.lowercased(),
              scheme == "http" || scheme == "https" else {
            return "Invalid URL (only http/https URLs are allowed)."
        }

        do {
            var request = URLRequest(url: url)
            request.setValue(userAgent, forHTTPHeaderField: "User-Agent")
            let (data, response) = try await session.data(for: request)
            if let http = response as? HTTPURLResponse, !(200...299).contains(http.statusCode) {
                return "HTTP \(http.statusCode) while fetching \(trimmed)."
            }
            let capped = data.count > 1_500_000 ? data.prefix(1_500_000) : data[...]
            guard let raw = String(data: capped, encoding: .utf8)
                ?? String(data: capped, encoding: .isoLatin1) else {
                return "Could not decode text from \(trimmed)."
            }
            let cleaned = stripHTML(raw)
            if cleaned.isEmpty {
                return "No readable text found at \(trimmed)."
            }
            let out = cleaned.count > maxChars ? String(cleaned.prefix(maxChars)) + "…" : cleaned
            return "Source: \(trimmed)\n\n\(out)"
        } catch {
            return "Fetch failed for \(trimmed): \(error.localizedDescription)"
        }
    }

    private static func searchDuckDuckGo(query: String, maxResults: Int) async throws -> String {
        var components = URLComponents(string: "https://html.duckduckgo.com/html/")
        components?.queryItems = [URLQueryItem(name: "q", value: query)]
        guard let url = components?.url else { return "" }

        var request = URLRequest(url: url)
        request.setValue(userAgent, forHTTPHeaderField: "User-Agent")
        let (data, response) = try await session.data(for: request)
        if let http = response as? HTTPURLResponse, !(200...299).contains(http.statusCode) {
            return ""
        }
        guard let html = String(data: data, encoding: .utf8) else { return "" }

        let titlePattern = #"<a[^>]*class="[^"]*result__a[^"]*"[^>]*href="([^"]+)"[^>]*>([\s\S]*?)</a>"#
        let snippetPattern = #"class="[^"]*result__snippet[^"]*"[^>]*>([\s\S]*?)</(?:a|div)>"#

        let linkMatches = matches(pattern: titlePattern, in: html)
        let snippetMatches = matches(pattern: snippetPattern, in: html)

        guard !linkMatches.isEmpty else { return "" }

        var lines: [String] = []
        let count = min(maxResults, linkMatches.count)
        for i in 0..<count {
            let rawHref = decodeHTMLEntities(linkMatches[i].group(1, in: html))
            let cleanURL = unwrapDuckDuckGoURL(rawHref)
            let title = stripHTML(linkMatches[i].group(2, in: html))
            let snippet = i < snippetMatches.count ? stripHTML(snippetMatches[i].group(1, in: html)) : ""
            var entry = "\(i + 1). \(title)\n   URL: \(cleanURL)"
            if !snippet.isEmpty {
                entry += "\n   \(String(snippet.prefix(260)))"
            }
            lines.append(entry)
        }
        return lines.joined(separator: "\n\n")
    }

    private static func searchWikipedia(query: String, maxResults: Int) async throws -> String {
        var components = URLComponents(string: "https://en.wikipedia.org/w/api.php")
        components?.queryItems = [
            URLQueryItem(name: "action", value: "opensearch"),
            URLQueryItem(name: "search", value: query),
            URLQueryItem(name: "limit", value: String(maxResults)),
            URLQueryItem(name: "format", value: "json")
        ]
        guard let url = components?.url else { return "" }
        let (data, _) = try await session.data(from: url)
        guard let arr = try? JSONSerialization.jsonObject(with: data) as? [Any],
              arr.count >= 4,
              let titles = arr[1] as? [String],
              let descs = arr[2] as? [String],
              let urls = arr[3] as? [String],
              !titles.isEmpty else {
            return ""
        }
        var lines: [String] = ["(Wikipedia fallback results)"]
        for i in 0..<titles.count {
            let d = i < descs.count ? descs[i] : ""
            let u = i < urls.count ? urls[i] : ""
            lines.append("\(i + 1). \(titles[i])\n   URL: \(u)\n   \(d)")
        }
        return lines.joined(separator: "\n\n")
    }

    private static func unwrapDuckDuckGoURL(_ raw: String) -> String {
        var candidate = raw
        if candidate.hasPrefix("//") {
            candidate = "https:" + candidate
        }
        guard let components = URLComponents(string: candidate),
              let uddg = components.queryItems?.first(where: { $0.name == "uddg" })?.value,
              !uddg.isEmpty else {
            return candidate
        }
        return uddg
    }

    private static func matches(pattern: String, in text: String) -> [NSTextCheckingResult] {
        guard let regex = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]) else {
            return []
        }
        let range = NSRange(text.startIndex..<text.endIndex, in: text)
        return regex.matches(in: text, options: [], range: range)
    }

    static func stripHTML(_ html: String) -> String {
        var s = html
        let stripBlocks = [
            #"<script[^>]*>[\s\S]*?</script>"#,
            #"<style[^>]*>[\s\S]*?</style>"#,
            #"<noscript[^>]*>[\s\S]*?</noscript>"#,
            #"<svg[^>]*>[\s\S]*?</svg>"#,
            #"<!--[\s\S]*?-->"#
        ]
        for pattern in stripBlocks {
            s = s.replacingOccurrences(of: pattern, with: " ", options: [.regularExpression, .caseInsensitive])
        }
        s = s.replacingOccurrences(of: #"<br\s*/?>"#, with: "\n", options: [.regularExpression, .caseInsensitive])
        s = s.replacingOccurrences(of: #"</(p|div|li|h[1-6]|tr)>"#, with: "\n", options: [.regularExpression, .caseInsensitive])
        s = s.replacingOccurrences(of: #"<[^>]+>"#, with: " ", options: .regularExpression)
        s = decodeHTMLEntities(s)
        s = s.replacingOccurrences(of: #"[ \t]+"#, with: " ", options: .regularExpression)
        s = s.replacingOccurrences(of: #"\n{3,}"#, with: "\n\n", options: .regularExpression)
        return s.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func decodeHTMLEntities(_ text: String) -> String {
        var s = text
        let entities: [(String, String)] = [
            ("&amp;", "&"),
            ("&lt;", "<"),
            ("&gt;", ">"),
            ("&quot;", "\""),
            ("&#39;", "'"),
            ("&#x27;", "'"),
            ("&apos;", "'"),
            ("&nbsp;", " "),
            ("&#8211;", "–"),
            ("&#8212;", "—"),
            ("&#8217;", "'"),
            ("&#8220;", "\""),
            ("&#8221;", "\"")
        ]
        for (entity, replacement) in entities {
            s = s.replacingOccurrences(of: entity, with: replacement)
        }
        return s
    }
}

private extension NSTextCheckingResult {
    func group(_ index: Int, in string: String) -> String {
        guard index < numberOfRanges,
              let range = Range(range(at: index), in: string) else {
            return ""
        }
        return String(string[range])
    }
}
