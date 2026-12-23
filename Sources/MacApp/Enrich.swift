import AppKit
import ClipCore
import Vision

/// Work done after a copy is kept, off the main thread: text read from pictures (on this Mac, with Vision),
/// and, only when the user turns link previews on, the page title of a copied link.
enum Enrich {
    private static let queue = DispatchQueue(label: "app.grabwell.clipboard.enrich", qos: .utility)

    /// Reads the text in a picture. Calls back on the main thread (nil when there is none).
    static func recognizeText(_ image: Data, done: @escaping (String?) -> Void) {
        queue.async {
            let text = readPicture(image)
            DispatchQueue.main.async { done(text) }
        }
    }

    /// The text in a picture plus what any QR code in it holds (as its own "QR: …" line); slow, call off the main thread.
    static func readPicture(_ image: Data) -> String? {
        guard let src = CGImageSourceCreateWithData(image as CFData, nil),
              let cg = CGImageSourceCreateImageAtIndex(src, 0, nil) else { return nil }
        let request = VNRecognizeTextRequest()
        request.recognitionLevel = .accurate
        request.usesLanguageCorrection = true
        request.automaticallyDetectsLanguage = true
        let codes = VNDetectBarcodesRequest()
        codes.symbologies = [.qr, .microQR, .aztec, .dataMatrix]
        try? VNImageRequestHandler(cgImage: cg).perform([request, codes])
        var lines = (request.results ?? []).compactMap { $0.topCandidates(1).first?.string }
        for payload in Set((codes.results ?? []).compactMap(\.payloadStringValue)).sorted() { lines.append("QR: " + payload) }
        let text = lines.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
        return text.isEmpty ? nil : String(text.prefix(20_000))
    }

    /// Fetches a page's title (og:title, else <title>), reading at most 512 KB. Calls back on the main thread.
    static func pageTitle(_ url: URL, done: @escaping (String?) -> Void) {
        guard let scheme = url.scheme?.lowercased(), scheme == "http" || scheme == "https" else { return done(nil) }
        var request = URLRequest(url: url, timeoutInterval: 10)
        request.setValue("bytes=0-524287", forHTTPHeaderField: "Range")
        request.setValue("Mozilla/5.0 (Macintosh) GrabwellClipboard", forHTTPHeaderField: "User-Agent")
        URLSession.shared.dataTask(with: request) { data, response, _ in
            var title: String?
            if let data, let mime = (response as? HTTPURLResponse)?.mimeType, mime.contains("html") {
                let html = String(decoding: data.prefix(524_288), as: UTF8.self)
                title = Self.extractTitle(html)
            }
            DispatchQueue.main.async { done(title) }
        }.resume()
    }

    static func extractTitle(_ html: String) -> String? {
        let patterns = [#"<meta[^>]+property=["']og:title["'][^>]+content=["']([^"']+)["']"#,
                        #"<meta[^>]+content=["']([^"']+)["'][^>]+property=["']og:title["']"#,
                        #"<title[^>]*>([^<]+)</title>"#]
        for p in patterns {
            guard let re = try? NSRegularExpression(pattern: p, options: [.caseInsensitive]),
                  let m = re.firstMatch(in: html, range: NSRange(html.startIndex..., in: html)),
                  let r = Range(m.range(at: 1), in: html) else { continue }
            let t = String(html[r]).replacingOccurrences(of: "&amp;", with: "&").replacingOccurrences(of: "&#39;", with: "'")
                .replacingOccurrences(of: "&quot;", with: "\"").trimmingCharacters(in: .whitespacesAndNewlines)
            if !t.isEmpty { return String(t.prefix(200)) }
        }
        return nil
    }
}
