import Foundation
import AppKit
import PDFKit
import Vision

struct OfficeDocumentError: LocalizedError {
    let message: String
    init(_ message: String) { self.message = message }
    var errorDescription: String? { message }
}

/// Reads plain text out of Office Open XML documents (.docx, .xlsx, .pptx).
/// Archives are unpacked with the system `unzip`; XML is scanned on the fly
/// and only text is returned, never raw markup or embedded files.
enum OfficeDocuments {
    static let supportedExtensions: Set<String> = [
        "docx", "xlsx", "pptx", "pdf", "png", "jpg", "jpeg", "heic", "tiff", "tif", "bmp"
    ]
    static let imageExtensions: Set<String> = ["png", "jpg", "jpeg", "heic", "tiff", "tif", "bmp"]
    private static let maxArchiveBytes = 100_000_000
    private static let maxEntryBytes = 20_000_000
    private static let maxOCRImages = 6

    static func extractText(at url: URL, limit: Int = 28_000) throws -> String {
        let ext = url.pathExtension.lowercased()
        guard supportedExtensions.contains(ext) else {
            throw OfficeDocumentError("\(url.lastPathComponent): поддерживаются только .docx, .xlsx, .pptx, .pdf и изображения (.png, .jpg, .heic, .tiff).")
        }
        let attrs = try? FileManager.default.attributesOfItem(atPath: url.path)
        let size = (attrs?[.size] as? NSNumber)?.intValue ?? 0
        guard size <= maxArchiveBytes else {
            throw OfficeDocumentError("\(url.lastPathComponent): файл больше 100 МБ (\(size) байт).")
        }
        if ext == "pdf" {
            let text = readPDF(url)
            let header = "Документ PDF: \(url.lastPathComponent)\n\n"
            return header + Formatting.truncated(text.isEmpty ? "(текст не найден)" : text, limit: limit)
        }
        if imageExtensions.contains(ext) {
            let data = try Data(contentsOf: url)
            let text = ocr(imageData: data)
            let header = "Изображение \(ext.uppercased()): \(url.lastPathComponent)\n\n"
            return header + (text.isEmpty ? "(текст не распознан)" : Formatting.truncated(text, limit: limit))
        }
        let entries = try listEntries(url)
        var body: String
        switch ext {
        case "docx":
            body = try readDocx(url, entries: entries)
        case "pptx":
            body = try readPptx(url, entries: entries)
        default:
            body = try readXlsx(url, entries: entries)
        }
        let media = entries.filter { entry in
            let lower = entry.lowercased()
            let isMedia = lower.hasPrefix("word/media/") || lower.hasPrefix("ppt/media/") || lower.hasPrefix("xl/media/")
            return isMedia && imageExtensions.contains((lower as NSString).pathExtension)
        }.sorted()
        if !media.isEmpty {
            var blocks: [String] = []
            for entry in media.prefix(maxOCRImages) {
                guard let data = try? entryData(url, entry: entry) else { continue }
                let text = ocr(imageData: data)
                blocks.append("Изображение \(entry) (OCR):\n" + (text.isEmpty ? "(текст не распознан)" : Formatted(limit: 4000, text)))
            }
            if media.count > maxOCRImages {
                blocks.append("… ещё \(media.count - maxOCRImages) изображений не распознано.")
            }
            body += "\n\n" + blocks.joined(separator: "\n\n")
        }
        let trimmed = body.trimmingCharacters(in: .whitespacesAndNewlines)
        let header = "Документ \(ext.uppercased()): \(url.lastPathComponent)\n\n"
        if trimmed.isEmpty {
            return header + "(текст не найден)"
        }
        return header + Formatting.truncated(trimmed, limit: limit)
    }

    private static func Formatted(limit: Int, _ text: String) -> String {
        Formatting.truncated(text, limit: limit)
    }

    // MARK: - PDF and images

    private static func readPDF(_ url: URL) -> String {
        guard let document = PDFDocument(url: url) else { return "" }
        let pageCount = min(document.pageCount, 50)
        var blocks: [String] = []
        var ocrPages = 0
        for index in 0..<pageCount {
            guard let page = document.page(at: index) else { continue }
            let text = (page.string ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            if !text.isEmpty {
                blocks.append("Страница \(index + 1):\n" + text)
            } else if ocrPages < 3 {
                // Scanned page without a text layer: OCR its preview.
                let thumbnail = page.thumbnail(of: NSSize(width: 1200, height: 1600), for: .mediaBox)
                if let tiff = thumbnail.tiffRepresentation, let cgImage = NSImage(data: tiff)?.cgImage(forProposedRect: nil, context: nil, hints: nil) {
                    let recognized = ocr(cgImage: cgImage)
                    if !recognized.isEmpty {
                        ocrPages += 1
                        blocks.append("Страница \(index + 1) (OCR):\n" + Formatting.truncated(recognized, limit: 4000))
                    }
                }
            }
        }
        if document.pageCount > 50 {
            blocks.append("… показаны первые 50 страниц из \(document.pageCount).")
        }
        return blocks.joined(separator: "\n\n")
    }

    private static func ocr(imageData: Data) -> String {
        guard let image = NSImage(data: imageData),
              let cgImage = image.cgImage(forProposedRect: nil, context: nil, hints: nil) else { return "" }
        return ocr(cgImage: cgImage)
    }

    private static func ocr(cgImage: CGImage) -> String {
        let request = VNRecognizeTextRequest()
        request.recognitionLevel = .accurate
        request.usesLanguageCorrection = true
        let handler = VNImageRequestHandler(cgImage: cgImage, options: [:])
        do {
            try handler.perform([request])
        } catch {
            return ""
        }
        let lines = (request.results ?? []).compactMap { $0.topCandidates(1).first?.string }
        return lines.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
    }

    // MARK: - Formats

    private static func readDocx(_ url: URL, entries: [String]) throws -> String {
        guard entries.contains("word/document.xml") else {
            throw OfficeDocumentError("\(url.lastPathComponent): в .docx нет word/document.xml.")
        }
        let xml = String(decoding: try entryData(url, entry: "word/document.xml"), as: UTF8.self)
        var lines: [String] = []
        for paragraph in groups("(?is)<w:p\\b[^>]*>(.*?)</w:p>", in: xml) {
            let runs = groups("(?is)<w:t\\b[^>]*>(.*?)</w:t>", in: paragraph[1]).map { decodeEntities($0[1]) }
            let line = runs.joined().replacingOccurrences(of: "[ \\t]+$", with: "", options: .regularExpression)
            if !line.isEmpty { lines.append(line) }
        }
        if lines.isEmpty {
            let runs = groups("(?is)<w:t\\b[^>]*>(.*?)</w:t>", in: xml)
                .map { decodeEntities($0[1]).trimmingCharacters(in: .whitespacesAndNewlines) }
                .filter { !$0.isEmpty }
            return runs.joined(separator: " ")
        }
        return lines.joined(separator: "\n")
    }

    private static func readPptx(_ url: URL, entries: [String]) throws -> String {
        let slides = entries.compactMap { entry -> (Int, String)? in
            guard entry.range(of: "^ppt/slides/slide[0-9]+\\.xml$", options: .regularExpression) != nil else { return nil }
            let digits = entry.replacingOccurrences(of: "[^0-9]", with: "", options: .regularExpression)
            return (Int(digits) ?? 0, entry)
        }.sorted { $0.0 < $1.0 }
        guard !slides.isEmpty else {
            throw OfficeDocumentError("\(url.lastPathComponent): в .pptx нет слайдов (ppt/slides/slideN.xml).")
        }
        var blocks: [String] = []
        for (number, entry) in slides {
            let xml = String(decoding: try entryData(url, entry: entry), as: UTF8.self)
            var lines: [String] = []
            for paragraph in groups("(?is)<a:p\\b[^>]*>(.*?)</a:p>", in: xml) {
                let runs = groups("(?is)<a:t\\b[^>]*>(.*?)</a:t>", in: paragraph[1]).map { decodeEntities($0[1]) }
                let line = runs.joined().trimmingCharacters(in: .whitespacesAndNewlines)
                if !line.isEmpty { lines.append(line) }
            }
            blocks.append("Слайд \(number):\n" + (lines.isEmpty ? "(без текста)" : lines.joined(separator: "\n")))
        }
        return blocks.joined(separator: "\n\n")
    }

    private static func readXlsx(_ url: URL, entries: [String]) throws -> String {
        var shared: [String] = []
        if entries.contains("xl/sharedStrings.xml"), let data = try? entryData(url, entry: "xl/sharedStrings.xml") {
            let xml = String(decoding: data, as: UTF8.self)
            for si in groups("(?is)<si\\b[^>]*>(.*?)</si>", in: xml) {
                let parts = groups("(?is)<t\\b[^>]*>(.*?)</t>", in: si[1]).map { decodeEntities($0[1]) }
                shared.append(parts.joined())
            }
        }
        var sheetNames: [String] = []
        if entries.contains("xl/workbook.xml"), let data = try? entryData(url, entry: "xl/workbook.xml") {
            let xml = String(decoding: data, as: UTF8.self)
            sheetNames = groups("(?is)<sheet\\b[^>]*\\bname=\"([^\"]*)\"", in: xml).map { decodeEntities($0[1]) }
        }
        let sheets = entries.compactMap { entry -> (Int, String)? in
            guard entry.range(of: "^xl/worksheets/sheet[0-9]+\\.xml$", options: .regularExpression) != nil else { return nil }
            let digits = entry.replacingOccurrences(of: "[^0-9]", with: "", options: .regularExpression)
            return (Int(digits) ?? 0, entry)
        }.sorted { $0.0 < $1.0 }
        guard !sheets.isEmpty else {
            throw OfficeDocumentError("\(url.lastPathComponent): в .xlsx нет листов (xl/worksheets/sheetN.xml).")
        }
        var blocks: [String] = []
        for (offset, sheet) in sheets.enumerated() {
            let xml = String(decoding: try entryData(url, entry: sheet.1), as: UTF8.self)
            let title = offset < sheetNames.count ? sheetNames[offset] : "лист \(sheet.0)"
            var rows: [String] = []
            for row in groups("(?is)<row\\b[^>]*>(.*?)</row>", in: xml) {
                var cells: [String] = []
                for cell in groups("(?is)<c\\b([^>]*?)(?:/>|>(.*?)</c>)", in: row[1]) {
                    let type = attribute("t", in: cell[1])
                    let body = cell.count > 2 ? cell[2] : ""
                    var value = ""
                    if type == "inlineStr" {
                        value = groups("(?is)<t\\b[^>]*>(.*?)</t>", in: body).map { decodeEntities($0[1]) }.joined()
                    } else if let raw = groups("(?is)<v\\b[^>]*>(.*?)</v>", in: body).first {
                        let rawValue = decodeEntities(raw[1]).trimmingCharacters(in: .whitespacesAndNewlines)
                        if type == "s", let index = Int(rawValue), index >= 0, index < shared.count {
                            value = shared[index]
                        } else {
                            value = rawValue
                        }
                    } else if let inline = groups("(?is)<t\\b[^>]*>(.*?)</t>", in: body).first {
                        value = decodeEntities(inline[1])
                    }
                    cells.append(value)
                }
                let line = cells.joined(separator: " | ").trimmingCharacters(in: .whitespaces)
                if !line.isEmpty { rows.append(line) }
            }
            blocks.append("Лист «\(title)»:\n" + (rows.isEmpty ? "(пусто)" : rows.joined(separator: "\n")))
        }
        return blocks.joined(separator: "\n\n")
    }

    private static func attribute(_ name: String, in attrs: String) -> String? {
        let pattern = "(?is)\\b" + NSRegularExpression.escapedPattern(for: name) + "\\s*=\\s*[\"']([^\"']*)[\"']"
        return groups(pattern, in: attrs).first?[1]
    }

    // MARK: - XML helpers

    private static func groups(_ pattern: String, in text: String) -> [[String]] {
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return [] }
        let ns = text as NSString
        let range = NSRange(location: 0, length: ns.length)
        return regex.matches(in: text, range: range).map { match in
            (0..<match.numberOfRanges).map { index in
                let part = match.range(at: index)
                return part.location == NSNotFound ? "" : ns.substring(with: part)
            }
        }
    }

    static func decodeEntities(_ input: String) -> String {
        var text = input
        if let regex = try? NSRegularExpression(pattern: "&#(x?)([0-9A-Fa-f]+);") {
            let ns = text as NSString
            let matches = regex.matches(in: text, range: NSRange(location: 0, length: ns.length))
            for match in matches.reversed() {
                let hex = ns.substring(with: match.range(at: 1)).lowercased() == "x"
                let digits = ns.substring(with: match.range(at: 2))
                guard let value = UInt32(digits, radix: hex ? 16 : 10), let scalar = UnicodeScalar(value) else { continue }
                text = (text as NSString).replacingCharacters(in: match.range, with: String(scalar))
            }
        }
        let named: [(String, String)] = [("&lt;", "<"), ("&gt;", ">"), ("&quot;", "\""), ("&apos;", "'")]
        for (key, value) in named {
            text = text.replacingOccurrences(of: key, with: value)
        }
        return text.replacingOccurrences(of: "&amp;", with: "&")
    }

    // MARK: - ZIP via system unzip

    private static func listEntries(_ url: URL) throws -> [String] {
        let result = runUnzip(["-Z1", url.path])
        guard result.status == 0 else {
            let reason = result.errorText.isEmpty ? "код \(result.status)" : result.errorText
            throw OfficeDocumentError("\(url.lastPathComponent): не удалось открыть ZIP (\(reason)).")
        }
        return String(decoding: result.output, as: UTF8.self)
            .split(whereSeparator: \.isNewline)
            .map { String($0).trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
    }

    private static func entryData(_ url: URL, entry: String) throws -> Data {
        let result = runUnzip(["-p", url.path, entry])
        guard result.status == 0 else {
            let reason = result.errorText.isEmpty ? "код \(result.status)" : result.errorText
            throw OfficeDocumentError("\(url.lastPathComponent): не удалось прочитать \(entry) (\(reason)).")
        }
        return result.output
    }

    private static func runUnzip(_ arguments: [String], outputLimit: Int = maxEntryBytes, timeout: TimeInterval = 15) -> (status: Int32, output: Data, errorText: String) {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/unzip")
        process.arguments = arguments
        let outPipe = Pipe()
        let errPipe = Pipe()
        process.standardOutput = outPipe
        process.standardError = errPipe
        do {
            try process.run()
        } catch {
            return (-1, Data(), error.localizedDescription)
        }
        let pid = process.processIdentifier
        let watchdog = DispatchWorkItem {
            if process.isRunning {
                kill(pid, SIGTERM)
                DispatchQueue.global().asyncAfter(deadline: .now() + 0.4) { kill(pid, SIGKILL) }
            }
        }
        DispatchQueue.global().asyncAfter(deadline: .now() + timeout, execute: watchdog)

        // Drain stderr concurrently: a chatty unzip can otherwise fill the
        // 64 KB pipe buffer and block while we read stdout.
        let errLock = NSLock()
        var errData = Data()
        let errDone = DispatchSemaphore(value: 0)
        DispatchQueue.global(qos: .utility).async {
            let data = errPipe.fileHandleForReading.readDataToEndOfFile()
            errLock.lock()
            errData = data
            errLock.unlock()
            errDone.signal()
        }

        var output = Data()
        let outHandle = outPipe.fileHandleForReading
        while true {
            let chunk: Data
            do {
                guard let part = try outHandle.read(upToCount: 65_536), !part.isEmpty else { break }
                chunk = part
            } catch {
                break
            }
            if output.count < outputLimit {
                output.append(chunk.prefix(outputLimit - output.count))
            }
        }
        process.waitUntilExit()
        errDone.wait()
        watchdog.cancel()
        errLock.lock()
        let capturedError = errData
        errLock.unlock()
        let errorText = String(decoding: capturedError.prefix(1000), as: UTF8.self)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return (process.terminationStatus, output, errorText)
    }
}
