<img src="md-preview/AppIcon.icon/Assets/AppIcon.png" alt="" width="88">

# Taro

English · [简体中文](README.zh-CN.md)

**A Markdown reader and editor for macOS 15 and later.** Open a single file or a whole folder. Read a document, edit it visually, or work directly in Markdown. Your files stay where they are, ready for Git, a text editor, or a coding agent.

[User guide](docs/user-guide.md) · [Releases](https://github.com/RiviaAzusa/taro/releases) · [Report an issue](https://github.com/RiviaAzusa/taro/issues)

![Island Survey sidebar and field notes with a Mermaid route, a table, and a checklist in Read Mode](https://github.com/RiviaAzusa/taro/blob/pr-assets/assets/2026-12/395b65b8-reading.png?raw=true)

## From reading to writing

- **Read first.** Existing files open in Read Mode by default. Jump between headings in the outline, adjust the reading width, or choose a theme. Set a different opening mode for a favorite folder. Taro remembers manual mode changes per file. Choose **Editing Mode → Restore Default Mode** to follow folder or app settings again.
- **Edit in place.** Switch to Rich Text to format headings, lists, and tables, or to Markdown Source for precise edits. Press **⌘N** to start a new document in Rich Text.
- **Navigate a project.** Press **⇧⌘O** to find a document by name or relative path. Follow links between files and view images alongside the text.
- **Preview files.** Click an image, PDF, or other file in the sidebar to preview it with Quick Look. Press **Esc** to return to your document.
- **Work with diagrams.** Taro renders Mermaid locally. Edit a diagram in Rich Text or copy it as a PNG.
- **Move between tools.** Open the current file in another editor or send it to a supported AI app. Taro saves pending changes before handing off a file or its path.

![The file tree and field notes in Markdown Source with dark appearance](https://github.com/RiviaAzusa/taro/blob/pr-assets/assets/2026-12/e9a1a6f9-source.png?raw=true)

## Quick Look in Finder

Select a Markdown file and press **Space**. Use the arrow keys to browse files and press **Space** again to close. The button at the bottom right copies the original Markdown. Quick Look loads local images and Mermaid diagrams offline. If another app handles previews, see [Quick Look setup](docs/user-guide.md#quick-look-in-finder).

## Files and privacy

Taro saves plain Markdown. Pasted images go into an `assets/` folder beside the document. The default autosave interval is two seconds after typing stops. Change it in **Settings → General** or press **⌘S** to save immediately.

Reading and editing work offline, with no telemetry. Remote images load from their hosts. Sharing and sending content to another app are actions you initiate.

## Install Taro

Download the file ending in `universal-adhoc.dmg` from [GitHub Releases](https://github.com/RiviaAzusa/taro/releases). Open the disk image and drag **Taro.app** to Applications. A ZIP is also available. The same build runs on Apple silicon and Intel Macs. If your version has no **Check for Updates…** menu item, quit Taro and replace it manually once. Official builds with the updater check GitHub daily, download signed updates in the background and install on quit. Change these options in **Settings → General → Software Update**.

This build uses an ad hoc signature and has no Apple notarization. macOS may block the first launch. If you trust the download, follow [Apple’s instructions](https://support.apple.com/en-us/102445).

### Build from source

Build from source with Xcode, Node.js, and npm installed. The first build downloads dependencies. From the repository root, run:

```sh
npm --prefix editor ci
./scripts/build.sh
open -a build/DerivedData/Build/Products/Debug/Taro.app samples/rendering-layout.md
```

This opens an unsigned Debug build. Try switching modes on the [sample document](samples/rendering-layout.md), or open the [Mermaid examples](samples/mermaid-heavy.md).

For a Universal Release build, run `./scripts/release.sh` after installing dependencies. The DMG, ZIP and SHA-256 checksums are in `build/releases/`.

## Contributing

See the [contribution guide](CONTRIBUTING.md) for the review process and the [developer guide](AGENTS.md) for architecture and testing. Install `uv` and run `./scripts/check.sh` before opening a pull request. For editor changes, also run `npm --prefix editor run test:e2e`.

## Origins and license

Taro began as a fork of [Markdown Preview](https://github.com/pluk-inc/markdown-preview) by Pluk and is independently maintained. Distributed under the [MIT License](LICENSE).
