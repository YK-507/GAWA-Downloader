[README.md](https://github.com/user-attachments/files/36891923/README.md)
# GAWA Downloader

[🇯🇵 日本語ドキュメント (README_ja.md)](README_ja.md)

A feature-rich, dark-themed GUI frontend for **yt-dlp** built with AutoHotkey v1.1.  
Designed for users who want fine-grained control over format sorting (`-S`), site-specific filename templates, `aria2c` acceleration, and batch URL management without touching the command line—while still offering full raw CLI flexibility when needed.

## Screenshots

| Standard View (Default) | Compact Layout |
| :---: | :---: |
| <img src="https://github.com/YK-507/GAWA-Downloader/blob/main/images/MaineWindow_std.png" alt="Standard View" width="420"> | <img src="https://github.com/YK-507/GAWA-Downloader/blob/main/images/MaineWindow_mini.png" alt="Custom Rules View" width="420"> |

---

## ✨ Key Features

* **Intuitive Sort Priority (`-S`) Builder**
  * Easily configure Resolution, FPS, HDR, File Size, Video/Audio Codecs, Bitrates, Containers, Protocol, and Audio Language via dropdowns.
  * **Customizable Priority Order & Presets:** Reorder `-S` parameters via buttons and save or load your own presets (e.g., `1080p MP4 (H.264)`, `720p Compact`).
* **Smart URL Input & Normalization**
  * Automatically extracts valid URLs from text, fixes incomplete protocols (`ttp://`), removes common tracking query parameters (`si`, `pp`), expands redirect links, and deduplicates entries.
  * Supports optional auto-normalization on `Ctrl+V` and drag-and-drop for text files.
* **Site-Specific Filename Rules (RegEx)**
  * Define custom output templates per URL pattern using Regular Expressions, complete with a real-time RegEx tester.
  * Supports custom placeholders including capture groups (`{REGEX_1}` - `{REGEX_9}`), `{LIMIT}`, `{PREFIX}`, `{SUFFIX}`, and conditional affix branching (`{IF_AFFIX:with_affix;;no_affix}`).
* **aria2c Integration with Auto-Exclusion**
  * Supports `Off`, `Auto`, and `Always` modes for `aria2c` multi-connection downloads, including a RegEx-based exclusion list for URLs where `aria2c` should be skipped.
* **Media Metadata Inspector**
  * Fetch available formats and metadata (`Standard` or `All Fields`) in one click using customizable `.conf` templates.
* **Custom CMD Mode & Command Preview**
  * Convert your current GUI settings into raw CLI arguments, edit them in a multi-line formatter, or preview exact `yt-dlp` commands before execution.
* **Responsive UI Modes**
  * Switch seamlessly between **Standard** and **Mini** layouts with automatic DPI and screen-size scaling.

---

## 🏷️ Custom Filename Template Placeholders

When **Filename Template** is set to `Custom (By Site)`, you can combine standard `yt-dlp` output template fields (such as `%(title)s`, `%(id)s`, `%(uploader)s`) with the following custom placeholders:

| Placeholder | Description | Behavior if Omitted |
| :--- | :--- | :--- |
| `{LIMIT}` | Expands to the number set in the **Title Limit** field (e.g., `%(title).{LIMIT}s` → `%(title).170s`). | Not applied. |
| `{REGEX_1}` – `{REGEX_9}` | Expands to the 1st–9th RegEx capture group `(...)` matched from the input URL. | Not applied. |
| `{PREFIX}` | Places the sanitized **Prefix** value at this exact position (useful for subfolder paths like `{PREFIX}/%(title)s`). | Automatically prepended to the start of the template. |
| `{SUFFIX}` | Places the sanitized **Suffix** value at this exact position. | Automatically appended right before `.%(ext)s`. |
| `{IF_AFFIX:A;;B}` | Outputs `A` if either Prefix or Suffix is non-empty; otherwise outputs `B` (can be empty, e.g., `{IF_AFFIX: - ;;}`). | Not applied. |

### Example Template

```text
%(uploader)s/{PREFIX}{IF_AFFIX: - ;;}{REGEX_1}_%(title).{LIMIT}s [%(id)s]{SUFFIX}
```

* **When Prefix is `[2026]` and `{REGEX_1}` matches `ep01`:**
  `UploaderName/[2026] - ep01_VideoTitle [abc123].mp4`
* **When both Prefix and Suffix are empty:**
  `UploaderName/ep01_VideoTitle [abc123].mp4`

> **Note:** Characters invalid in Windows filenames (`\ / : * ? " < > |`) in Prefix/Suffix are automatically converted to full-width equivalents.

---

## 📦 Package Contents (Release ZIP)

Download the latest archive from [Releases](../../releases).

| File / Folder | Description |
| :--- | :--- |
| `GAWA.exe` / `GAWA_x86.exe` | Standalone compiled executables (64-bit / 32-bit) |
| `GAWA.ahk` | Source script for AutoHotkey v1.1 |
| `README.txt` / `README_ja.txt` | Offline documentation (English / Japanese) |
| `resources/` | Required icon and UI asset files *(keep in the same directory as the executable/script)* |

---

## 🛠️ Requirements & Setup

### Prerequisites
* **OS:** Windows 10 / 11
* **AutoHotkey:** [AutoHotkey v1.1](https://autohotkey.com) *(Only required if running `GAWA.ahk` directly; not needed for `GAWA.exe` / `GAWA_x86.exe`)*
* **yt-dlp:** Download `yt-dlp.exe` from the [official yt-dlp repository](https://github.com/yt-dlp/yt-dlp).

### Optional Recommended Tools
* **FFmpeg (`ffmpeg.exe`):** Required for merging separate video/audio streams, embedding thumbnails/chapters, and audio extraction (`-x`).
* **aria2c (`aria2c.exe`):** For accelerated multi-connection downloading.
* **Deno (`deno.exe`):** External JavaScript runtime support (`--js-runtimes`).

### Installation
1. Extract the release ZIP archive to any folder.
2. Place `yt-dlp.exe` (and optionally `ffmpeg.exe`, `aria2c.exe`, `deno.exe`) in:
   * The same folder as `GAWA.exe` / `GAWA_x86.exe` / `GAWA.ahk`, **OR**
   * A `\bin\` or `\tools\` subfolder, **OR**
   * Anywhere in your system `PATH` *(or configure custom executable paths manually via the **Tools & Paths** folder icon in the top-right corner)*.
3. Launch `GAWA.exe` (or `GAWA_x86.exe` / `GAWA.ahk`).

---

## 💡 Usage Tips

* **Cookies:** To use `cookies.txt` authentication, place your exported `cookies.txt` file in the same directory as the application.
* **History Management:** You can delete individual history items from dropdown ComboBoxes by opening the dropdown list, highlighting an item, and pressing the `Delete` key.
* **Sequential vs. Parallel:** Check **Sequential (1 Window)** to process multiple URLs one after another in a single console window, or uncheck it to launch separate windows simultaneously.

---

## 🤖 Development Note

* Recent updates and refactoring over the past few weeks were developed collaboratively with AI assistance.

---

## 📄 License

This project is licensed under the [MIT License](LICENSE). See the `LICENSE` file for details.
