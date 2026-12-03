# Taro

Taro is a native macOS app for reading and editing local Markdown files. Open a document to edit it with TipTap, or open a folder to browse its Markdown files.

## Build and run

On macOS 15 or later, with Xcode and Node.js installed, run from the repository root:

```sh
npm --prefix editor ci
./scripts/build.sh
open -a build/DerivedData/Build/Products/Debug/Taro.app samples/full.md
```

Xcode resolves `swift-markdown` and its parser dependency on the first build. Run `./scripts/check.sh` before opening a PR. See the [contribution guide](CONTRIBUTING.md) for branch and review rules and the [developer guide](AGENTS.md) for the project layout and UI verification.

## Features

**App language:** Choose **Settings → General → Language** to use a bundled translation independently of your system language. The app offers to restart right away so the choice applies to settings, menus, and document controls; choose **Later** to keep working, and it applies the next time you open the app. **System Default** removes the app override and follows macOS again. This preference persists across launches. Available languages are discovered from the app’s bundled translations.

Settings uses toolbar tabs. **General** holds the language, how files open, Always on Top, automatic saving, and the app the Open button uses. **Reading** contains text size, content width, and text alignment. **Appearance** contains the light/dark choice, themes, and their font, spacing, and color customization, with a live sample; resetting a theme leaves global Reading preferences unchanged.

**Text alignment:** Choose **Settings → Reading → Text alignment** for Automatic, Left, Center, Right, or Justified prose. Automatic follows the editor’s default alignment. This global preference persists across launches and theme changes and updates open reading views immediately. The setting applies to prose.

- **Editing modes** — files open in Rich Text mode. The native mode menu switches among Rich Text, Read Mode, and Markdown Source without taking any keystroke from the editor, and <kbd>⌘S</kbd> saves the current document. The Format menu and formatting bar offer headings, emphasis, lists, links, quotes, code, and tables.
- **Links and images** — open HTTP and HTTPS links, follow relative links to other Markdown files, and display images stored beside the document. Relative paths stay in the saved Markdown.
  Drag a selected image’s corner or double-click to set its width precisely. Taro saves the width as `![alt|221](image.png)` and preserves dimensions already written as `![alt|221x140](image.png)`.
- **Markdown content** — headings, nested lists, tasks, quotes, highlighted code, tables, and frontmatter are displayed in the editor. Mermaid and math remain available as Markdown source.
- **Document outline** — sidebar TOC that mirrors your headings; click to jump.
- **Collapsible sidebar** — the outline and file picker hides when the sidebar collapses; the sidebar toggle stays available to reopen it.
- **File navigator** — browse Markdown files in the sidebar. Click a folder's name, icon, or empty row space to expand or collapse it, or use its disclosure triangle. Click a file to open it in the current tab. A file that takes a moment to load, such as one iCloud Drive is still downloading, shows a spinner beside its name until it opens. The folder button above the tree shows the folder the tree starts at; its menu lists your **Favorites** and the **Recent** folders, and adds the current folder to Favorites or removes it (also *File → Add to Favorites*, or right-click a folder in the tree). A file inside a favorite folder always opens with that whole folder in the tree, instead of only the file's own folder. With a favorite folder, the app also skips the file chooser when it has no window to show (at launch without a file, or when you click the Dock icon after closing the last window): it opens the favorite the tree showed last (the outer one, when that favorite is inside another favorite), with the last file you opened in it. The bar at the bottom has a **+** menu (New Empty File, New File from Clipboard, New Folder, Add Files to the folder) and a **Filter** field that narrows the tree to matching file names (Escape clears it); the clock button shows only recently opened files. The filter uses the same folder walk as Search for Document, so it skips the same dependency and build folders. New files and folders appear in the tree at once with their name ready to type, as in Xcode: Return keeps the typed name (a file without an extension gets `.md`), Escape keeps the default name, and a new file then opens. They go into the selected folder, or else the open file's folder. When that is a folder inside the tree's folder, the **+** menu also has New File and New Folder items for the tree's folder itself. If the app has no write access to that folder (for example, when you opened a single file from it), it asks once for access to the project folder and remembers it, so later launches do not ask again.
- **Loading feedback** — while a file takes a moment to load, a Loading panel with a spinner sits in the middle of the window until the page appears. This includes files opened from a link or with Back and Forward, not just from the sidebar.
- **Inspector panel** — toggleable side panel with file metadata.
- **In-document search** — toolbar search field plus standard <kbd>⌘F</kbd> / <kbd>⌘G</kbd> / <kbd>⌘⇧G</kbd> for next/previous match.
- **Search for Document** — find a file by name, as against searching inside one. <kbd>⇧⌘O</kbd>, or a toolbar button you can drag in via *View → Customize Toolbar…*, opens a draggable floating palette over the current document, with native Liquid Glass on macOS 26 and later (Escape or clicking outside dismisses it); the palette remembers where you drag it relative to the document window and stays on that window’s current screen; the empty query shows up to 10 recently opened files across folders, newest first, including when no document is open. Typing keeps matching recents above project file results without duplicates; clearing the query restores recents. History persists across launches and follows *File → Open Recent → Clear Menu*. Results update in place when each search finishes, with the matched letters picked out in bold and a breadcrumb path beneath each filename. <kbd>↑</kbd> and <kbd>↓</kbd> move through the results (<kbd>Home</kbd>, <kbd>End</kbd>, <kbd>Page Up</kbd> and <kbd>Page Down</kbd> work too). <kbd>↩</kbd> opens the highlighted file in the current tab, <kbd>⌘↩</kbd> in a new tab, <kbd>⌥↩</kbd> in a new window. It searches the folder the sidebar has mounted and recognizes the same Markdown extensions as the navigator, but leaves out dependency and build folders (`node_modules`, `vendor`, `build`, `DerivedData`, `Pods`, `target`, and similar), the contents of packages such as `.app` or `.rtfd` bundles, and folders more than 12 levels deep. In very large projects it indexes the first 20,000 files and says so.
- **Open With** — switch to your real editor (VS Code, Cursor, Zed, Sublime, BBEdit, Nova, CotEditor, TextMate, MacVim, Xcode, TextEdit) without leaving the preview. The list filters to apps that actually declare an editor role for Markdown, and remembers your pick.
- **Open in LLM** — send the current Markdown file to Codex, Claude, or ChatGPT from the toolbar. Supported apps open with file or folder context where possible, with a copy-and-open fallback for longer prompts.
- **Text zoom** — bump text up or down in Read or Edit mode with the toolbar's <kbd>A A</kbd> control or <kbd>⌘+</kbd> / <kbd>⌘−</kbd> / <kbd>⌘0</kbd>. Discrete Safari-style stops from 50% to 300%.
- **Customizable toolbar** — drag in the items you actually use (Copy, Zoom, Sidebar Mode, Open With, Inspector, Share, Search, Search for Document) via *View → Customize Toolbar…* Standard AppKit affordance, your layout sticks across launches.
- **System sharing** — the share toolbar feeds the picker the Markdown text itself, so **Copy** writes the raw source to the clipboard (great for pasting into ChatGPT / Claude), and Mail, Messages, and Notes get the content in the body instead of a file URL. The popover header shows the file name, word count, and size.
- **URL scheme** — open a file or folder from a browser link or another app with `taro://file/<absolute path>` (e.g. `taro://file/Users/me/project/README.md`), the same shape as `cursor://file/…`. Percent-encode special characters in the path (a space becomes `%20`).
- **Default handler** — the first `.md` file Taro opens asks once whether Taro should become the system's `.md` opener; the answer is remembered for good, and nothing is registered unless you say so.

## Supported file types

Taro registers `.md`, `.markdown`, `.mdown`, `.mkd`, `.mkdn`, `.mdwn`, `.mdtxt`, `.mdtext`, and `.mdx`. It can also open plain-text files from the Open panel.

## Local storage

Documents are read and saved as Markdown files. Preferences are stored locally for each build's application identifier. Remote images embedded in a document are fetched from their source URLs.

## License

[MIT](LICENSE)
