extension ThemePreset {
    func editorCSS(colors: ThemeColorsSetting, surface: ThemeSurfaceSetting,
                   font: DocumentFontSetting, reduceTransparency: Bool) -> String {
        let base = surface.combinedEditorCSS(colors: colors, reduceTransparency: reduceTransparency)
        guard let rhythm else { return base }
        return [base, rhythm.css, details(font: font)].joined(separator: "\n")
    }

    /// Width excludes the editor's two 40px gutters. The reader layout slot
    /// follows the theme slot, so Full Width and custom padding still win.
    private struct Rhythm {
        let width: Int
        let title: Double
        let section: Double
        let weight: Int
        let before: Double
        let after: Double
        let blank: Double
        let radius: Int

        var css: String {
            """
            .workspace { max-width: \(width + 80)px; }
            .tiptap > h1 { font-size: \(title)em; font-weight: \(weight); }
            .tiptap h2 { font-size: \(section)em; font-weight: \(weight); line-height: 1.35; }
            .tiptap h3 { font-size: 1.14em; line-height: 1.45; }
            .tiptap h4 { font-size: 1.05em; }
            .tiptap > :is(h1,h2) { margin-top: calc(\(before) * var(--mdp-body-em)); }
            .tiptap > :is(h3,h4,h5,h6) { margin-top: calc(\(before * 0.7) * var(--mdp-body-em)); }
            .tiptap > :is(h1,h2,h3,h4,h5,h6) + :is(p,ul,ol,pre,blockquote,.tableWrapper) {
              margin-top: calc(\(after) * var(--mdp-body-em));
            }
            .tiptap > h1:first-child + :is(p,ul,ol,pre,blockquote,.tableWrapper) {
              margin-top: calc(\(before * 0.7) * var(--mdp-body-em));
            }
            .tiptap > p + p:has(> br.ProseMirror-trailingBreak:only-child):has(+ p),
            .tiptap > p + p:empty:has(+ p) { line-height: \(blank); }
            .tiptap :is(img,.image-block) { border-radius: \(radius)px; }
            .tiptap blockquote { color: color-mix(in srgb, var(--text) 78%, transparent); }
            .tiptap :is(ol,ul) > li::marker { color: inherit; }
            .tiptap ul > li:not([data-checked])::before { border-color: currentColor; opacity: .65; }
            """
        }
    }

    private var rhythm: Rhythm? {
        switch design {
        case .original: nil
        case .paper:
            Rhythm(width: 600, title: 1.8, section: 1.35, weight: 600, before: 2.1, after: 0.85, blank: 1.12, radius: 2)
        case .editorial:
            Rhythm(width: 700, title: 2.15, section: 1.45, weight: 600, before: 2.5, after: 0.75, blank: 1, radius: 0)
        case .graphite:
            Rhythm(width: 800, title: 1.65, section: 1.25, weight: 600, before: 1.45, after: 0.5, blank: 1, radius: 4)
        case .frost:
            Rhythm(width: 720, title: 1.9, section: 1.4, weight: 500, before: 2, after: 0.8, blank: 1.3, radius: 12)
        case .smoke:
            Rhythm(width: 640, title: 1.75, section: 1.35, weight: 500, before: 2.15, after: 0.9, blank: 1.2, radius: 8)
        case .taro:
            Rhythm(width: 620, title: 1.95, section: 1.4, weight: 700, before: 2.1, after: 0.8, blank: 1.2, radius: 12)
        }
    }

    private func details(font: DocumentFontSetting) -> String {
        switch design {
        case .original:
            return ""
        case .paper:
            let face = font == self.font ? "font-family: Charter, 'Songti SC', 'Songti TC', serif;" : ""
            return """
            .tiptap { \(face) }
            .tiptap > h1:first-child:not([align]) { text-align: center; letter-spacing: .08em; }
            .tiptap h2 { letter-spacing: .045em; }
            .tiptap blockquote { margin-block: 1.35em; padding: 0 min(7%, 2.5em); }
            .tiptap blockquote::before { display: none; }
            .tiptap hr {
              --dot: radial-gradient(circle, var(--secondary) 1.3px, transparent 1.8px);
              background: var(--dot) center, var(--dot) calc(50% - 16px), var(--dot) calc(50% + 16px);
              background-size: 8px 100%; background-repeat: no-repeat; background-origin: border-box;
              margin-block: 1.4em;
            }
            .tiptap :is(pre,code) { border-radius: 2px; }
            .tiptap :is(th,td):not(:last-child) { border-inline-end: 0; }
            .tiptap td { border-top: 0; }
            .tiptap th { border-block: 1px solid var(--secondary); }
            """
        case .editorial:
            return """
            .tiptap > :is(h2,h3) + :is(h3,h4) { margin-top: .85em; }
            .tiptap blockquote { margin-block: 1.25em; padding: 0 1.4em; }
            .tiptap blockquote::before { inset: .22em auto .22em 0; width: 1px; border-radius: 0; }
            .tiptap hr { margin-block: 1.25em; }
            .tiptap hr + :is(h2,h3) { margin-top: 0; }
            .tiptap :is(pre,code) { border-radius: 0; border-color: transparent; }
            .tiptap :is(th,td):not(:last-child) { border-inline-end: 0; }
            .tiptap th { border-top-color: var(--secondary); }
            .tiptap a { text-decoration: underline; text-decoration-thickness: 1px; text-underline-offset: .22em; }
            """
        case .graphite:
            return """
            .tiptap > :is(ul,ol,pre,.tableWrapper) { margin-top: .7em; }
            .tiptap li + li { margin-top: .1em; }
            .tiptap blockquote { margin-top: .85em; padding: .15em 1em; }
            .tiptap blockquote::before { inset-inline-start: 0; width: 2px; }
            .tiptap pre { border-radius: 6px; }
            .tiptap :not(pre) > code { border-radius: 3px; padding: .08em .24em; }
            .tiptap th { background-color: var(--code-bg); }
            .tiptap :is(th,td) { padding: 5px 10px; font-variant-numeric: tabular-nums; }
            """
        case .frost:
            return """
            .tiptap blockquote { margin-block: 1.15em; padding: .25em 1.25em; }
            .tiptap blockquote::before { width: 2px; inset-inline-start: 0; }
            .tiptap hr { background: linear-gradient(90deg, transparent, var(--grid), transparent) content-box; }
            .tiptap :is(th,td):not(:last-child) { border-inline-end: 0; }
            .tiptap pre { border-radius: 12px; }
            """
        case .smoke:
            let face = font == self.font ? "font-family: 'Iowan Old Style', 'Songti SC', 'Songti TC', serif;" : ""
            return """
            .tiptap { \(face) }
            .tiptap > h1 { letter-spacing: .035em; }
            .tiptap blockquote { margin-block: 1.3em; padding: .2em 1.6em; }
            .tiptap blockquote::before { width: 1px; }
            .tiptap hr { margin-block: 1.3em; background: linear-gradient(90deg, transparent 30%, var(--secondary), transparent 70%) content-box; }
            .tiptap pre { border-radius: 8px; }
            .tiptap :is(th,td):not(:last-child) { border-inline-end: 0; }
            .tiptap :is(th,td) { border-color: color-mix(in srgb, var(--text) 14%, transparent); }
            """
        case .taro:
            return TaroThemeStyle.css(usesThemeFont: font == self.font)
        }
    }
}
