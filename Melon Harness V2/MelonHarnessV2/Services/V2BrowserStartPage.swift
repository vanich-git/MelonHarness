import Foundation
import AppKit
import SwiftUI

extension BrowserModel {
    /// V2 frosted-glass start page, shown before a URL or local preview is opened.
    static func glassStartPageHTML() -> String {
        func css(_ color: Color) -> String {
            let rgb = NSColor(color).usingColorSpace(.sRGB) ?? .white
            return String(format: "rgba(%.0f,%.0f,%.0f,%.3f)", locale: Locale(identifier: "en_US_POSIX"),
                          rgb.redComponent * 255, rgb.greenComponent * 255, rgb.blueComponent * 255, rgb.alphaComponent)
        }
        var markTag = ""
        if let url = Bundle.main.url(forResource: "melon-mark-web", withExtension: "png"),
           let data = try? Data(contentsOf: url) {
            let base64 = data.base64EncodedString()
            markTag = "<img class=\"mark\" alt=\"Melon\" src=\"data:image/png;base64,\(base64)\">"
        }
        return """
        <!doctype html>
        <html lang="ru">
        <head>
        <meta charset="utf-8">
        <meta name="viewport" content="width=device-width, initial-scale=1">
        <title>Melon Browser V2</title>
        <style>
          :root { color-scheme: dark; --bg: \(css(GlassTheme.chatSurface)); --panel: \(css(GlassTheme.surface)); --text: \(css(GlassTheme.text)); --muted: \(css(GlassTheme.secondary)); --dim: \(css(GlassTheme.tertiary)); --yellow: \(css(GlassTheme.accent)); --border: \(css(GlassTheme.border)); }
          * { box-sizing: border-box; }
          html, body { margin: 0; width: 100%; height: 100%; overflow: hidden; }
          body { background: var(--bg); color: var(--text); font-family: -apple-system, BlinkMacSystemFont, "SF Pro Display", "Helvetica Neue", Arial, sans-serif; -webkit-font-smoothing: antialiased; }
          main { position: relative; width: 100%; height: 100%; display: flex; flex-direction: column; align-items: center; justify-content: center; text-align: center; padding: 36px 34px 28px; gap: 14px; }
          .mark { width: 72px; height: 72px; border-radius: 22px; background: var(--panel); border: 1px solid var(--border); display: flex; align-items: center; justify-content: center; font-size: 30px; font-weight: 800; color: var(--yellow); }
          .eyebrow { font: 600 11px ui-monospace, "SF Mono", Menlo, monospace; letter-spacing: 2px; color: var(--dim); }
          h1 { font-size: clamp(28px, 4.6vw, 44px); line-height: 1.06; letter-spacing: -1.2px; font-weight: 800; margin: 0; }
          h1 span { color: var(--yellow); }
          p { font-size: 13.5px; line-height: 1.6; color: var(--muted); max-width: 480px; margin: 0 auto; }
          .links { display: flex; flex-wrap: wrap; align-items: center; justify-content: center; gap: 10px; }
          a { text-decoration: none; color: var(--text); font-size: 13px; font-weight: 600; padding: 10px 17px; border-radius: 999px; border: 1px solid var(--border); background: var(--panel); transition: background .15s, border-color .15s, color .15s; }
          a:hover { background: \(css(GlassTheme.tile)); border-color: \(css(GlassTheme.borderStrong)); }
          a.primary { background: var(--yellow); border-color: transparent; color: \(css(GlassTheme.accentInk)); }
          a.primary:hover { background: \(css(GlassTheme.accentHover)); }
          .hint { display: flex; align-items: center; gap: 8px; color: var(--dim); font-size: 11.5px; }
          .hint kbd { font: 500 10.5px ui-monospace, "SF Mono", Menlo, monospace; background: var(--panel); border: 1px solid var(--border); padding: 4px 7px; border-radius: 6px; color: var(--muted); }
          .foot { position: fixed; left: 0; right: 0; bottom: 16px; text-align: center; color: var(--dim); font-size: 10.5px; letter-spacing: .2px; }
          @media (max-height: 520px) { main { justify-content: flex-start; padding-top: 26px; overflow-y: auto; } .mark { width: 54px; height: 54px; } h1 { font-size: 30px; } .foot { display: none; } }
        </style>
        </head>
        <body>
          <main>
            \(markTag)
            <div class="eyebrow">MELON BROWSER</div>
            <h1>Страница<br><span>откроется здесь.</span></h1>
            <p>Введите адрес сайта в строке ниже или запустите проект кнопкой ▶ — локальный сервер откроется в этой панели автоматически. Агент может открыть страницу и управлять ею через browser_open и browser_*.</p>
            <div class="links">
              <a class="primary" href="https://melon.su">Melon.su</a>
              <a href="https://melon.su/docs">Документация API</a>
              <a href="https://melon.su/catalog">Каталог моделей</a>
              <a href="https://melon.su/keys">Получить ключ</a>
            </div>
            <div class="hint"><kbd>localhost:3000</kbd> откроется по http, остальные адреса — по https</div>
          </main>
          <div class="foot">Браузер находится внутри Melon Harness · страницы открываются в этой панели</div>
        </body>
        </html>
        """
    }
}
