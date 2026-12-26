import Foundation
import AppKit
import PDFKit
import CoreGraphics
import CoreText

/// Native document tools for the DeepSeek Harness 0.3.0 `document_*` surface:
/// text/CSV conversion, spreadsheet recalculation and page rendering. Uses
/// OfficeDocuments/PDFKit/QuickLook locally; LibreOffice is used when present.
/// LibreOffice and QuickLook run asynchronously outside the main actor with
/// concurrent pipe draining; PDFKit page rendering hops to the main actor.
enum DocumentTools {
    struct DocumentError: LocalizedError {
        let message: String
        init(_ message: String) { self.message = message }
        var errorDescription: String? { message }
    }

    private static var tempRoot: URL {
        FileManager.default.temporaryDirectory.appendingPathComponent("MelonHarness-Documents", isDirectory: true)
    }

    private static func workDir() throws -> URL {
        let dir = tempRoot.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    private static func libreOffice() -> String? {
        let candidates = [
            "/Applications/LibreOffice.app/Contents/MacOS/soffice",
            "/opt/homebrew/bin/soffice",
            "/usr/local/bin/soffice"
        ]
        return candidates.first { FileManager.default.isExecutableFile(atPath: $0) }
    }

    /// Runs a helper process with concurrent pipe draining, timeout and tree
    /// termination. Never busy-waits and never reads a pipe after exit.
    private static func run(_ executable: String, _ arguments: [String], cwd: URL, timeout: TimeInterval = 120) async throws -> String {
        let name = URL(fileURLWithPath: executable).lastPathComponent
        let result = await ShellRunner.capture(
            executable: executable,
            arguments: arguments,
            cwd: cwd.path,
            timeout: timeout
        )
        if result.timedOut {
            throw DocumentError("\(name): таймаут")
        }
        guard result.exitCode == 0 else {
            throw DocumentError("\(name): " + Formatting.truncated(result.output, limit: 500))
        }
        return result.output
    }

    private static func sofficeConvert(input: URL, format: String, dir: URL) async throws -> URL {
        guard let soffice = libreOffice() else {
            throw DocumentError("Для этого преобразования нужен LibreOffice (soffice) в /Applications.")
        }
        var filter = format
        switch format {
        case "txt": filter = "txt:Text"
        case "csv": filter = "csv:Text - txt - csv (StarCalc)"
        default: break
        }
        _ = try await run(soffice, ["--headless", "--convert-to", filter, "--outdir", dir.path, input.path], cwd: dir)
        let ext = format.lowercased()
        let expected = dir.appendingPathComponent(input.deletingPathExtension().lastPathComponent + "." + ext)
        guard FileManager.default.fileExists(atPath: expected.path) else {
            throw DocumentError("LibreOffice не создал \(expected.lastPathComponent).")
        }
        return expected
    }

    static func convert(input: URL, format rawFormat: String, sheet: String?) async throws -> String {
        let format = rawFormat.lowercased()
        let inputExt = input.pathExtension.lowercased()
        guard FileManager.default.fileExists(atPath: input.path) else {
            throw DocumentError("Файл не найден: \(input.path)")
        }
        let dir = try workDir()
        if inputExt == format {
            let dest = dir.appendingPathComponent(input.lastPathComponent)
            try FileManager.default.copyItem(at: input, to: dest)
            return "Файл уже в формате \(format): \(dest.path)"
        }
        if format == "txt" || format == "md" || format == "markdown" {
            let text: String
            if ["txt", "md", "markdown", "html", "htm", "csv", "json", "xml", "log"].contains(inputExt) {
                text = String(decoding: try Data(contentsOf: input), as: UTF8.self)
            } else {
                text = try await Task.detached(priority: .userInitiated) {
                    try OfficeDocuments.extractText(at: input, limit: 500_000)
                }.value
            }
            let ext = format == "markdown" ? "md" : format
            let dest = dir.appendingPathComponent(input.deletingPathExtension().lastPathComponent + "." + ext)
            try text.write(to: dest, atomically: true, encoding: .utf8)
            return "Документ преобразован в \(ext): \(dest.path)"
        }
        if format == "csv", inputExt == "xlsx", sheet == nil, libreOffice() == nil {
            let text = try await Task.detached(priority: .userInitiated) {
                try OfficeDocuments.extractText(at: input, limit: 500_000)
            }.value
            let dest = dir.appendingPathComponent(input.deletingPathExtension().lastPathComponent + ".csv")
            try text.write(to: dest, atomically: true, encoding: .utf8)
            return "Таблица преобразована в текст CSV (без LibreOffice): \(dest.path)"
        }
        do {
            let dest = try await sofficeConvert(input: input, format: format, dir: dir)
            return "Документ преобразован в \(format): \(dest.path)"
        } catch let error as DocumentError where format == "pdf" && ["txt", "md", "markdown", "html", "htm"].contains(inputExt) {
            _ = error
            let text = String(decoding: try Data(contentsOf: input), as: UTF8.self)
            let dest = dir.appendingPathComponent(input.deletingPathExtension().lastPathComponent + ".pdf")
            try renderTextToPDF(text: text, destination: dest)
            return "Текст преобразован в PDF: \(dest.path)"
        }
    }

    private static func renderTextToPDF(text: String, destination: URL) throws {
        var mediaBox = CGRect(x: 0, y: 0, width: 595, height: 842)
        guard let consumer = CGDataConsumer(url: destination as CFURL),
              let context = CGContext(consumer: consumer, mediaBox: &mediaBox, nil) else {
            throw DocumentError("Не удалось создать PDF: \(destination.path)")
        }
        let margin: CGFloat = 36
        let font = CTFontCreateWithName("Helvetica" as CFString, 11, nil)
        let attributes: [NSAttributedString.Key: Any] = [
            NSAttributedString.Key(rawValue: kCTFontAttributeName as String): font,
            NSAttributedString.Key(rawValue: kCTForegroundColorAttributeName as String): CGColor(gray: 0.1, alpha: 1)
        ]
        let attributed = NSAttributedString(string: text, attributes: attributes)
        let framesetter = CTFramesetterCreateWithAttributedString(attributed)
        let total = attributed.length
        if total == 0 {
            context.beginPDFPage(nil)
            context.endPDFPage()
            context.closePDF()
            return
        }
        var location = 0
        while location < total {
            context.beginPDFPage(nil)
            let rect = CGRect(x: margin, y: margin, width: mediaBox.width - margin * 2, height: mediaBox.height - margin * 2)
            let path = CGPath(rect: rect, transform: nil)
            let frame = CTFramesetterCreateFrame(framesetter, CFRange(location: location, length: 0), path, nil)
            CTFrameDraw(frame, context)
            let visible = CTFrameGetVisibleStringRange(frame)
            context.endPDFPage()
            if visible.length <= 0 { break }
            location += visible.length
        }
        context.closePDF()
    }

    static func recalculate(input: URL, format rawFormat: String) async throws -> String {
        let format = rawFormat.lowercased()
        guard ["xlsx", "ods"].contains(format) else {
            throw DocumentError("Поддерживаются форматы xlsx и ods.")
        }
        guard FileManager.default.fileExists(atPath: input.path) else {
            throw DocumentError("Файл не найден: \(input.path)")
        }
        let dir = try workDir()
        if libreOffice() != nil {
            let converted = try await sofficeConvert(input: input, format: format, dir: dir)
            return "Книга пересчитана и сохранена (\(format)): \(converted.path)"
        }
        let dest = dir.appendingPathComponent(input.deletingPathExtension().lastPathComponent + "." + format)
        if input.pathExtension.lowercased() == format {
            try FileManager.default.copyItem(at: input, to: dest)
        } else {
            throw DocumentError("Для пересчёта \(input.pathExtension.uppercased()) → \(format) нужен LibreOffice (soffice).")
        }
        return "Книга скопирована без пересчёта (LibreOffice не установлен; кэшированные значения сохранены): \(dest.path)"
    }

    static func render(input: URL, pages: [Int], dpi: Int) async throws -> String {
        guard FileManager.default.fileExists(atPath: input.path) else {
            throw DocumentError("Файл не найден: \(input.path)")
        }
        let dir = try workDir()
        let ext = input.pathExtension.lowercased()
        let scale = CGFloat(min(600, max(24, dpi))) / 72.0
        if ext == "pdf" {
            return try await MainActor.run {
                try renderPDFPages(input: input, pages: pages, scale: scale, dir: dir)
            }
        }
        if OfficeDocuments.imageExtensions.contains(ext) {
            let dest = dir.appendingPathComponent(input.lastPathComponent)
            try FileManager.default.copyItem(at: input, to: dest)
            return "Изображение готово к просмотру: \(dest.path)"
        }
        if ["doc", "docx", "odt", "xls", "xlsx", "ods", "ppt", "pptx", "odp"].contains(ext) {
            if libreOffice() != nil {
                let pdf = try await sofficeConvert(input: input, format: "pdf", dir: dir)
                return try await render(input: pdf, pages: pages, dpi: dpi)
            }
            _ = try await run("/usr/bin/qlmanage", ["-t", "-s", "1400", "-o", dir.path, input.path], cwd: dir)
            let files = (try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil)) ?? []
            let pngs = files.filter { $0.pathExtension.lowercased() == "png" }.map(\.path).sorted()
            guard !pngs.isEmpty else {
                throw DocumentError("QuickLook не смог отрисовать \(input.lastPathComponent). Установите LibreOffice для полного рендера.")
            }
            return "Отрисовано (QuickLook): \(pngs.count)\n" + pngs.joined(separator: "\n")
        }
        throw DocumentError("Неподдерживаемый тип для document_render: .\(ext)")
    }

    /// PDFKit must stay on the main actor (moving PDFDocument off main
    /// crashed AppKit registration in headless self-tests).
    @MainActor
    private static func renderPDFPages(input: URL, pages: [Int], scale: CGFloat, dir: URL) throws -> String {
        guard let doc = PDFDocument(url: input) else { throw DocumentError("PDF не открылся: \(input.path)") }
        let selected = pages.isEmpty ? Array(1...max(1, min(doc.pageCount, 12))) : pages
        var outputs: [String] = []
        for number in selected {
            guard number >= 1, number <= doc.pageCount, let page = doc.page(at: number - 1) else { continue }
            let box = page.bounds(for: .mediaBox)
            let size = NSSize(width: max(1, box.width * scale), height: max(1, box.height * scale))
            let image = page.thumbnail(of: size, for: .mediaBox)
            guard let tiff = image.tiffRepresentation, let rep = NSBitmapImageRep(data: tiff),
                  let png = rep.representation(using: .png, properties: [:]) else { continue }
            let out = dir.appendingPathComponent(input.deletingPathExtension().lastPathComponent + "-p\(number).png")
            try png.write(to: out)
            outputs.append(out.path)
        }
        return outputs.isEmpty ? "PDF не отрисован." : "Отрисовано страниц: \(outputs.count)\n" + outputs.joined(separator: "\n")
    }
}
