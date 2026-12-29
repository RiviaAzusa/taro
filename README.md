<img src="md-preview/AppIcon.icon/Assets/AppIcon.png" alt="" width="88">

# Taro

English · [简体中文](README.zh-CN.md)

**Read and edit Markdown on your Mac.** Press Space in Finder for a preview, open a file to read it, and make edits right on the page. Taro is free and open source for macOS 15 and later.

[Website](https://tarotaro.cv/en.html) · [Download](https://github.com/RiviaAzusa/taro/releases) · [User guide](docs/user-guide.md) · [Report an issue](https://github.com/RiviaAzusa/taro/issues)

![Island notes in the Paper theme with a file tree, route diagram and field observations](website/public/shots/paper.webp)

## From reading to writing

- **Read your way.** Existing files open in Read Mode by default. Jump between headings in the outline, adjust text size and line width, or pick a theme. Set an opening mode for a favorite folder or let Taro remember your choice for each file.
- **Edit in place.** Edit tables directly and drag a corner to resize an image. Press **⌘N** to start a new document in Rich Text.
- **Share a diagram or the whole document.** Taro renders Mermaid diagrams locally. Copy one as a PNG or export the document as a PDF with bookmarks for each heading. [View the island notes PDF](https://tarotaro.cv/island.pdf)

<img src="website/public/shots/edit.webp" width="582" alt="An island map with resize handles below a table of field observations">

## Work with a folder

- Press **⌘P** to find a document by name or relative path. Follow links between files. Click an image or PDF in the sidebar to preview it and press **Esc** to return.
- Keep files where they are and track them with Git. Taro saves pending changes before opening a file in another editor or sending its path to a supported AI app.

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
