# Taro user guide

[Back to Taro](../README.md)

## Slash commands

In Rich Text, type `/` at the caret to open the native insert menu. Keep typing to filter by command, alias, English name, or Chinese name. Use **↑/↓** to move through items, **←/→** to switch groups, **Return/Tab** to insert, and **Esc** to dismiss. The menu also supports hover and single-click selection. It does not open in Read Mode, Markdown Source, code blocks, inline code, or during IME composition.

Use `/date` for today's date and `/time` for the local time. Set defaults in **Settings → Insert**, or use `/date:yyyy/MM/dd` and `/time:HH:mm:ss` for a single insertion; the menu previews the formatted value. Uppercase `MM` means month and lowercase `mm` means minutes.

The Blocks group includes `/table`, `/code`, `/math` (`formula`), `/mermaid`, `/hr` (`divider`), `/quote` (`blockquote`), `/task` (`todo`, `checklist`), `/bullet` (`ul`), and `/number` (`ol`). Use `/h1` through `/h6` for headings. Blocks replace an empty paragraph or appear below a non-empty paragraph; headings, quotes, and lists transform the current paragraph.

To create a shortcut for frequently used text, choose **Add Snippet** in **Settings → Insert** and enter a name such as `sig`. Type `/sig` and insert it from the menu. Markdown Source retains Return expansion for date, time, snippets, tables, code blocks, and math blocks without opening the native menu.

## Quick Look in Finder

Open Taro once to share your reading preferences. In Finder, select a Markdown file and press **Space**. Use the arrow keys to change files before clicking in the preview. Click and drag to select text, then press **⌘C**. The lower-right button copies the entire Markdown source. The toolbar opens the file in its default app.

Quick Look uses the saved file and loads local images and Mermaid diagrams offline. Remote images stay unloaded. For files over 2 MiB, it shows the first 256 KiB as read-only text and disables full-document copying.

If a different preview appears, choose **Taro → Settings → General → Manage Quick Look Extensions…**, enable **Taro Quick Look**, and turn off other Markdown preview extensions. The default app for opening files is a separate setting.

## Features

**App language:** Choose **Settings → General → Language** to use a bundled translation independently of your system language. The app offers to restart right away so the choice applies to settings, menus, and document controls; choose **Later** to keep working, and it applies the next time you open the app. **System Default** removes the app override and follows macOS again. This preference persists across launches. Available languages are discovered from the app’s bundled translations.

**Settings** has three tabs. **General** controls language, opening mode, Always on Top, automatic saving, and the default app for Open. **Reading** controls text size, content width, alignment, source line numbers (on by default), and code block wrapping (off by default). **Shortcuts** lets you customize key bindings.

Use **Themes & Settings** in the toolbar to choose a theme, change light or dark appearance, and preview font, spacing, and color adjustments. If a theme fixes the appearance, choose **Original** first. Resetting a theme leaves global Reading preferences unchanged.

**Text alignment:** Choose **Settings → Reading → Text alignment** for Automatic, Left, Center, Right, or Justified prose. Automatic follows the editor’s default alignment. This global preference persists across launches and theme changes and updates open reading views immediately. The setting applies to prose.

- **Opening and editing** — Set a global opening mode in General. The nearest enclosing favorite folder with a mode override takes precedence. Files created on disk in the sidebar follow the same rule. <kbd>⌘N</kbd> starts an untitled Rich Text document and creates the file on the first edit. Click the mode icon or its arrow in the toolbar to choose Rich Text, Read Mode, or Markdown Source. A checkmark shows the current mode. In Rich Text, hover over a top-level heading or place the caret in it to change its level from the left margin. The Format menu offers headings, emphasis, lists, links, quotes, code, and tables.
- **Choose what the file tree shows** — In Settings → General → File Tree, choose Documents Only (Markdown and plain text), Documents and Attachments (the default), or All Files. Customize Display Rules lets you choose attachment types and hide paths such as `**/drafts` or `**/*.generated.md`. All Files bypasses these rules. macOS hidden items stay hidden. Changes apply to every window and the sidebar filter. You can still open hidden documents directly and follow links in your notes.
- **Preview project files** — Click an image, PDF, or another file outside Taro’s document types in the file tree. Use ↑ and ↓ to browse. Press Space for a separate Quick Look panel, or use the Open toolbar button, double-click, or press ⌘O to open the file in its default app. The formats shown depend on macOS and the installed extensions. Press Esc to return to your document with your edits intact.
- **Saving** — Press <kbd>⌘S</kbd> to save. By default, Taro saves about two seconds after you stop typing. Choose a different interval or **Never** in General.
- **Selecting content** — Drag to select continuously through text, tables, and other blocks in Read Mode or Rich Text. Fully selected table cells are highlighted across the cell; partial selections highlight only the selected text. In Rich Text, hold <kbd>Option</kbd> while dragging inside a table to select a rectangle of cells.
- **Links and images** — open HTTP and HTTPS links, follow relative links to other Markdown files, and display images stored beside the document. Relative paths stay in the saved Markdown.
  Drag a selected image’s corner or double-click to set its width precisely. Taro saves the width as `![alt|221](image.png)` and preserves dimensions already written as `![alt|221x140](image.png)`.
- **Markdown content** — headings, nested lists, tasks, quotes, highlighted code, tables, and frontmatter are displayed in the editor. Taro renders Mermaid diagrams locally as SVG. Wide diagrams fit the text column and tall diagrams scroll with the document. Hover over a diagram and click the expand arrows to open it in a card over the document. Drag to pan, pinch or use the scroll wheel to zoom, and double-click to fit. Press Esc or click outside the card to close it. The **…** menu lets you copy code or an image, save a PNG or SVG, and edit the source in Rich Text. If rendering fails, Taro shows the error and source. Math blocks retain their source.
- **Document outline** — sidebar TOC that mirrors your headings; click to jump.
- **Collapsible sidebar** — the outline and file picker hide when the sidebar collapses; the sidebar toggle stays available to reopen it.
- **File navigator** — Click a folder row to expand or collapse it and a file to open it in the current tab. The folder menu above the tree shows the current root, Favorites and Recent folders. Add a favorite there, via *File → Add to Favorites*, or by right-clicking a folder. The tree starts at the outermost enclosing favorite that still exists, keeping the current root if it already shows a parent folder. When launched without a file or reopened from the Dock with no windows, Taro can restore the last favorite and its last file.
- **Creating files** — The **+** menu creates an empty file, a file from the clipboard, or a folder, and can add existing files. It uses the selected folder or the open file’s folder and also offers the tree root when different. Taro remembers granted folder access. Press Return to confirm the name and open a new file (an omitted extension becomes `.md`). Escape leaves the default name and selects the row without opening the file.
- **Filtering** — Filter narrows the tree by filename using the same folder exclusions as Search for Document. Escape clears the text. The clock independently toggles recently opened files.
- **Loading feedback** — For ordinary current-tab opens, a disk read lasting about 0.2 seconds triggers a spinner on the file row and a centered indicator where available. They clear when the text arrives, before the editor loads it. Search for Document reads the file separately before switching the current tab.
- **Sidebar** — Press <kbd>⇧⌘E</kbd> to show or hide the sidebar. Use <kbd>⇧⌘F</kbd> for the file tree or <kbd>⇧⌘D</kbd> for the outline. Press the same shortcut again while the list has focus, or press Escape, to return to the document.
- **Current file** — Press <kbd>⌥⌘L</kbd> to locate the document in the file tree or <kbd>⌥⌘R</kbd> to show it in Finder. Use <kbd>⌥⌘P</kbd> to pin or unpin the tab and <kbd>⌥⌘E</kbd> to export a PDF.
- **Closed tabs** — Press <kbd>⌘Z</kbd> to undo closing a tab or <kbd>⇧⌘Z</kbd> to close it again. After editing or switching documents, use <kbd>⇧⌘T</kbd> (*File → Reopen Closed Tab*) to bring back the last closed file. Each window remembers up to 30 individually closed files until the window closes. Taro reads the latest file from disk and restores your place where possible.
- **Lists in Rich Text** — Press <kbd>⌘L</kbd> for a checklist, <kbd>⇧⌘7</kbd> for a numbered list, or <kbd>⇧⌘8</kbd> for a bulleted list.
- **Copy and cut** — With no selection, <kbd>⌘C</kbd> copies and <kbd>⌘X</kbd> cuts the current paragraph, heading, or list item including nested items. In Markdown Source and code blocks, the shortcuts act on a single logical line. In tables, select the text first. Read Mode only allows copying.
- **Inspector panel** — toggleable side panel with file metadata.
- **In-document search** — toolbar search field plus standard <kbd>⌘F</kbd> / <kbd>⌘G</kbd> / <kbd>⌘⇧G</kbd> for next/previous match.
- **Search for Document** — Search by filename or include `/` to fuzzy-match relative paths. <kbd>⌘P</kbd>, or a toolbar button you can drag in via *View → Customize Toolbar…*, opens a draggable floating palette over the current document, with native Liquid Glass on macOS 26 and later (Escape or clicking outside dismisses it); the palette remembers where you drag it relative to the document window and stays on that window’s current screen; the empty query shows up to 10 recently opened files across folders, newest first, including when no document is open. Typing keeps matching recents above project file results without duplicates; clearing the query restores recents. History persists across launches and follows *File → Open Recent → Clear Menu*. Results update in place when each search finishes, with the matched letters picked out in bold and a breadcrumb path beneath each filename. <kbd>↑</kbd> and <kbd>↓</kbd> move through the results (<kbd>Home</kbd>, <kbd>End</kbd>, <kbd>Page Up</kbd> and <kbd>Page Down</kbd> work too). <kbd>↩</kbd> opens the highlighted file in the current tab, <kbd>⌘↩</kbd> in a new tab, <kbd>⌥↩</kbd> in a new window. It searches the folder the sidebar has mounted and recognizes the same Markdown extensions as the navigator, but leaves out dependency and build folders (`node_modules`, `vendor`, `build`, `DerivedData`, `Pods`, `target`, and similar), the contents of packages such as `.app` or `.rtfd` bundles, and folders more than 12 levels deep. The index stops at 20,000 files. A truncation notice appears when a nonempty query returns results. Without an active document window, all three Return combinations use the system open action. A new-tab or new-window request may bring an already open document forward.
- **Open** — Click the app icon to open the document in the app selected in General. Click the arrow to choose an editor or AI app for this document just once.
- **External apps** — Before opening the current file in an editor or passing its path or file to Codex or ChatGPT, Taro automatically saves pending edits, even with timed saving off. An untitled document gets a file first. If saving fails or input is still composing, the handoff stops. Claude receives the current Markdown directly. When a prompt is too long for a link, Taro copies it and opens the app so you can paste it.
- **Text zoom** — Use <kbd>⌘+</kbd> / <kbd>⌘−</kbd> / <kbd>⌘0</kbd> in Read Mode, Rich Text, or Markdown Source. Zoom ranges from 50% to 300%.
- **Customizable toolbar** — Use *View → Customize Toolbar…* to add Zoom, Copy, or Search for Document. The layout persists across launches.
- **System sharing** — the share toolbar feeds the picker the Markdown text itself, so **Copy** writes the raw source to the clipboard (great for pasting into ChatGPT / Claude), and Mail, Messages, and Notes get the content in the body instead of a file URL. The popover header shows the file name, word count, and size.
- **URL scheme** — open a file or folder from a browser link or another app with `taro://file/<absolute path>` (e.g. `taro://file/Users/me/project/README.md`), the same shape as `cursor://file/…`. Percent-encode special characters in the path (a space becomes `%20`).
- **Default handler** — When a document has a file URL, Taro checks once whether it already handles Markdown by default. If so, the check is complete. Otherwise it asks before registering. You can also set the default in **Settings → General**.

## Supported file types

The Open panel, sidebar, and project search recognize `.md`, `.markdown`, `.mdown`, `.mkd`, `.mkdn`, `.mdwn`, `.mdtxt`, `.mdtext`, and `.mdx`. The Open panel also accepts plain text (`.txt`).

## Local storage

Taro saves the document as plain Markdown and pasted images in an `assets/` folder beside it. Each build stores preferences under its application identifier. In Application Support, `Taro/state.sqlite` stores each document’s reading position, opening mode, code wrapping and folded headings, plus expanded folders for each workspace. Taro deletes the old `view-state.json` file after it verifies and commits the import.

Reading and writing work offline. Remote images in a document load from their source URLs. Sharing and opening in external apps are user-initiated actions.
