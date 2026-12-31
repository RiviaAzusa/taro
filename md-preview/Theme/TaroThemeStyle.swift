//
//  TaroThemeStyle.swift
//  md-preview
//
//  Page details of the Taro theme: a letter drawn with the app icon's colors.
//  Every image is an inline SVG, so the page stays offline and prints as vector.
//

import Foundation

nonisolated enum TaroThemeStyle {

    static func css(usesThemeFont: Bool) -> String {
        usesThemeFont ? "\(headingFace)\n\(page)" : page
    }

    /// `ui-rounded` brings its own CJK fallback, so the round Chinese face
    /// needs a family of its own ahead of it. Macs without Yuanti fall through.
    private static let headingFace = """
    @font-face {
      font-family: 'Taro Round'; font-weight: 700;
      src: local('STYuanti-SC-Bold'), local('Yuanti SC Bold');
      unicode-range: U+2E80-9FFF, U+F900-FAFF, U+FF00-FFEF;
    }
    .tiptap :is(h1,h2,h3,h4,h5,h6) { font-family: 'Taro Round', ui-rounded, system-ui, sans-serif; font-weight: 700; }
    """

    private static let page = """
    :root[data-mdp-color-scheme="light"] {
      --secondary: #75657C; --tertiary: #A99BAF; --grid: #E3D5E3; --code-border: #DCCBE0; --quote-border: #B4B1E8;
      --hl-keyword: #7B4FA0; --hl-string: #AD4450; --hl-comment: #75657C; --hl-doc-keyword: #75657C;
      --hl-number: #8A5A1C; --hl-type: #4F54A8; --hl-builtin: #4F54A8; --hl-declaration: #4F54A8;
      --hl-function: #35703A; --hl-variable: #7A5340; --hl-preprocessor: #7A5340; --hl-attribute: #8A5A1C; --hl-url: #4F54A8;
      --taro-outline: #55335A; --taro-band: #DAD8F6; --taro-leaf: #4F7F4B; --taro-note: #FDF0D3; --taro-caret: #C2525C;
      --taro-check: \(check("#FFFAF0"));
      --taro-ribbon: \(ribbon("#7A63B8"));
      --taro-dessert: \(desserts("#7B4FA0", opacity: 0.11));
    }
    :root[data-mdp-color-scheme="dark"] {
      --secondary: #A898B0; --tertiary: #77687F; --grid: #45384E; --code-border: #4C3D56; --quote-border: #8E8AD0;
      --hl-keyword: #CDA9E2; --hl-string: #F0989B; --hl-comment: #A898B0; --hl-doc-keyword: #A898B0;
      --hl-number: #FAE3AC; --hl-type: #AEB4F0; --hl-builtin: #AEB4F0; --hl-declaration: #AEB4F0;
      --hl-function: #93C98A; --hl-variable: #D3A98C; --hl-preprocessor: #D3A98C; --hl-attribute: #FAE3AC; --hl-url: #AEB4F0;
      --taro-outline: #8A6C98; --taro-band: #47437A; --taro-leaf: #7DB574; --taro-note: #30283A; --taro-caret: #E68385;
      --taro-check: \(check("#231C29"));
      --taro-ribbon: \(ribbon("#C3B6F0"));
      --taro-dessert: \(desserts("#CDA9E2", opacity: 0.08));
    }
    body { background-image: var(--taro-dessert); background-position: 50% 0; background-size: 200px 330px; }
    /* Source text scrolls inside its own box and would slide over the pattern. */
    body:has(.source-editor:not([hidden])) { background-image: none; }

    .tiptap { caret-color: var(--taro-caret); }
    .tiptap.ProseMirror-focused[contenteditable="true"].has-line-caret::after,
    .tiptap .ProseMirror-gapcursor,
    .tiptap.ProseMirror-focused .taro-end-caret > span::before { background: var(--taro-caret); }
    .tiptap.ProseMirror-focused[contenteditable="true"] .taro-break-caret::after { border-color: var(--taro-caret); }

    .tiptap > h1 { letter-spacing: .02em; }
    .tiptap h2 {
      text-decoration: underline .42em var(--taro-band);
      text-underline-offset: -.2em; text-decoration-skip-ink: none;
    }
    .tiptap a:where(:not([data-link-kind^="local-"])) {
      text-decoration: underline 1px color-mix(in srgb, var(--link) 45%, transparent); text-underline-offset: .22em;
    }

    .tiptap ol > li::marker { color: var(--link); font-weight: 600; }
    .tiptap ul > li:not([data-checked])::before {
      width: .8em; height: .72em; top: calc(.5lh - .36em); inset-inline-start: calc(-1 * var(--mdp-list-gap) - .6em);
      border: 0; border-radius: 0; opacity: 1; background: \(heart) center / contain no-repeat;
    }
    .tiptap li[data-checked] input[type="checkbox"] {
      appearance: none; border: 1.5px solid var(--taro-outline); border-radius: .36em; background: transparent;
    }
    .tiptap li[data-checked] input[type="checkbox"]:checked {
      border-color: var(--taro-leaf); background: var(--taro-check) center / 100% no-repeat var(--taro-leaf);
    }

    .tiptap blockquote {
      margin-block: 1.2em; padding: .8em 1.2em; border-radius: 12px; background: var(--taro-note); color: var(--text);
    }
    .tiptap blockquote::before { display: none; }
    .tiptap hr {
      height: 42px; margin-block: 1em; border-block-width: 20px;
      background: var(--taro-ribbon) center / min(360px, 100%) auto no-repeat border-box;
    }
    .tiptap pre { border: 1.5px solid var(--taro-outline); border-radius: 14px; }
    .tiptap :not(pre) > code { border-radius: 6px; }
    .tiptap :is(th,td):not(:last-child) { border-inline-end: 0; }
    .tiptap th { border-top: 0; background-color: var(--code-bg); }
    .tiptap th.is-active-cell::after { top: 0; }
    .tiptap th:first-child { border-start-start-radius: 10px; border-end-start-radius: 10px; }
    .tiptap th:last-child { border-start-end-radius: 10px; border-end-end-radius: 10px; }
    .tiptap tr:has(> th) + tr > td { border-top: 0; }
    """

    // MARK: - Drawings

    private static func image(_ svg: String) -> String {
        let encoded = svg.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? ""
        return "url(\"data:image/svg+xml,\(encoded)\")"
    }

    private static func check(_ color: String) -> String {
        image("""
        <svg xmlns='http://www.w3.org/2000/svg' viewBox='0 0 16 16' fill='none' stroke='\(color)' \
        stroke-width='2.4' stroke-linecap='round' stroke-linejoin='round'><path d='m3.6 8.4 3 3 5.8-6.4'/></svg>
        """)
    }

    private static let heart = image("""
    <svg xmlns='http://www.w3.org/2000/svg' width='20' height='18' viewBox='0 0 20 18'>\
    <path d='M10 16.4C4.6 12.6 1.4 9.7 1.4 6.1 1.4 3.5 3.3 1.6 5.7 1.6c1.8 0 3.4 1 4.3 2.7.9-1.7 2.5-2.7 4.3-2.7 \
    2.4 0 4.3 1.9 4.3 4.5 0 3.6-3.2 6.5-8.6 10.3Z' fill='#E68385' stroke='#99505C' stroke-width='1.6' \
    stroke-linejoin='round'/></svg>
    """)

    /// A thin line tied into a small bow: half of it, its mirror image, and the knot.
    private static func ribbon(_ ink: String) -> String {
        image("""
        <svg xmlns='http://www.w3.org/2000/svg' width='360' height='42' viewBox='0 0 360 42' fill='none' \
        stroke='\(ink)' stroke-width='1.7' stroke-linejoin='round' stroke-linecap='round'><defs><g id='half'>\
        <path d='M8 20C44 13 84 14 116 19s44 4 61.5-1.5'/>\
        <path d='M178 17C174 8 163 5 160 9.5c-3 4.5 1 11 6 11.5 5 0 9-2 12-4M178.5 19.5c-2 4.5-5 8-9.5 11'/></g></defs>\
        <use href='#half'/><use href='#half' transform='matrix(-1 0 0 1 360 0)'/>\
        <circle cx='180' cy='17.5' r='2.6'/></svg>
        """)
    }

    /// Ice cream cone, cake, doughnut, taro ball bowl, dango and popsicle.
    private static func desserts(_ color: String, opacity: Double) -> String {
        image("""
        <svg xmlns='http://www.w3.org/2000/svg' width='200' height='330' viewBox='0 0 200 330' fill='none' \
        stroke='\(color)' stroke-width='1.7' stroke-linecap='round' stroke-linejoin='round'><g opacity='\(opacity)'>\
        <g transform='translate(28 10) rotate(-12 20 22)'>\
        <path d='M8 18a12 12 0 0 1 24 0ZM10 18l10 23 10-23M15 29.5l9-11M18 37l9-12'/></g>\
        <g transform='translate(128 65) rotate(8 20 22)'><circle cx='20' cy='11' r='3.6'/>\
        <path d='M10 15 6 32q-.5 4 3 4h22q3.5 0 3-4L30 15ZM8.6 21q2.9 4 5.7 0 2.9 4 5.7 0 2.9 4 5.7 0 2.9 4 5.7 0M2 36h36'/></g>\
        <g transform='translate(28 120) rotate(10 20 22)'><circle cx='20' cy='22' r='15'/><circle cx='20' cy='22' r='5'/>\
        <path d='m11 15 2 2M20 10.5v2.5M29 16l-2 2M30 26l-2.5-1M22 33l-.5-2.5M11 28l2-1.5'/></g>\
        <g transform='translate(128 175) rotate(-8 20 22)'>\
        <path d='M4 21h32c0 9-6 15-16 15S4 30 4 21ZM14 39h12M8 21a6 6 0 0 1 12 0M20 21a6 6 0 0 1 12 0M14.5 16.5a6 6 0 0 1 11 0'/></g>\
        <g transform='translate(28 230) rotate(24 20 22)'><circle cx='20' cy='7' r='6'/><circle cx='20' cy='19' r='6'/>\
        <circle cx='20' cy='31' r='6'/><path d='M20 37v8'/></g>\
        <g transform='translate(128 284) rotate(-6 20 22)'>\
        <path d='M10 29V14a10 10 0 0 1 20 0v15q0 2-2 2H12q-2 0-2-2ZM18 31v8q2 2 4 0v-8M16.5 14v10M23.5 14v10'/></g></g></svg>
        """)
    }
}
