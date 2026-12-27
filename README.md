[README_ja.md](https://github.com/user-attachments/files/36891773/README_ja.md)
<img width="1166" height="721" alt="644_mini2" src="https://github.com/user-attachments/assets/25a5fbeb-4a80-4414-8e7e-d6f788adef43" />
# GAWA Downloader
# GAWA Downloader

[🇺🇸 English Documentation (README.md)](README.md)

AutoHotkey v1.1 で作成された、ダークテーマ採用の多機能 **yt-dlp** 用 GUI フロントエンドです。  
コマンドラインを直接操作することなく、フォーマットの優先順位（`-S`）の細かな指定、URLパターンごとのファイル名テンプレート、`aria2c` による高速ダウンロード、複数URLの一括管理などを直感的に行えます。また、必要に応じて生のコマンドライン引数を直接編集・実行するモードも備えています。

![GAWA Downloader スクリーンショット](ここにスクリーンショット画像をドラッグ＆ドロップしたURLを貼る)

---

## ✨ 主な機能

* **直感的な Sort Priority (`-S`) ビルダー**
  * 解像度、FPS、HDR、ファイルサイズ、映像/音声コーデック、ビットレート、コンテナ形式、プロトコル、音声言語をドロップダウンから簡単に設定できます。
  * **優先順位のカスタマイズ＆プリセット機能：** `-S` パラメータの優先順位を自由に入れ替えられるほか、お好みの設定をプリセット（例：`1080p MP4 (H.264)`、`720p Compact`）として保存・呼び出しできます。
* **スマートな URL 抽出・正規化機能**
  * テキスト内から有効なURLだけを自動抽出し、不完全なプロトコル（`ttp://`）の補完、不要なトラッキングパラメータ（`si`, `pp`）の除去、リダイレクトURLの展開、重複削除を行います。
  * `Ctrl+V` 貼り付け時の自動正規化オプションや、テキストファイルのドラッグ＆ドロップにも対応しています。
* **URLパターン別ファイル名ルール（正規表現対応）**
  * 正規表現（RegEx）を使ってURLごとにカスタム出力テンプレートを定義でき、リアルタイムの正規表現テスターも内蔵しています。
  * キャプチャグループ（`{REGEX_1}` ～ `{REGEX_9}`）、`{LIMIT}`、`{PREFIX}`、`{SUFFIX}` に加え、Prefix/Suffix の有無によって出力を分岐できる `{IF_AFFIX:ありの時;;なしの時}` などの独自タグに対応しています。
* **aria2c 連携と自動除外リスト**
  * `aria2c` による分割ダウンロードのモード（`Off` / `Auto` / `Always`）を切り替えられます。`Auto` モード時に `aria2c` を使用しないURLを正規表現で指定できる除外リスト機能を搭載しています。
* **メディア情報の取得（Metadata Inspector）**
  * 利用可能なフォーマット一覧や各種メタデータ（`Standard` / `All Fields`）をワンクリックで取得できます。取得項目は `.conf` ファイルで自由に編集可能です。
* **Custom CMD モード＆コマンドプレビュー**
  * 現在のGUI設定をコマンドライン引数へ変換して編集したり、実行前に実際に発行される `yt-dlp` コマンドをプレビュー・コピーしたりできます。
* **2種類のUI表示モード**
  * **標準表示（Standard）** と **ミニ表示（Mini）** をワンクリックで切り替え可能。高DPI環境や画面サイズに合わせた自動スケーリングにも対応しています。

---

## 🏷️ カスタム出力テンプレートの独自タグ一覧

**Filename Template** で `Custom (By Site)` を選択した場合、標準の `yt-dlp` 出力テンプレート変数（`%(title)s`、`%(id)s`、`%(uploader)s` など）に加えて、以下の独自タグを使用できます。

| タグ名 | 説明 | 省略時の挙動 |
| :--- | :--- | :--- |
| `{LIMIT}` | **Title Limit** 欄に指定した数値に展開されます（例：`%(title).{LIMIT}s` → `%(title).170s`）。 | 適用されません。 |
| `{REGEX_1}` ～ `{REGEX_9}` | URLパターン（RegEx）内の 1〜9 番目のキャプチャグループ `(...)` で抽出した文字列に展開されます。 | 適用されません。 |
| `{PREFIX}` | **Prefix** 欄の入力値を指定した位置に展開します（`{PREFIX}/%(title)s` のようにサブフォルダ名として使う場合に便利です）。 | テンプレートの先頭に自動付与されます。 |
| `{SUFFIX}` | **Suffix** 欄の入力値を指定した位置に展開します。 | `.%(ext)s` の直前に自動付与されます。 |
| `{IF_AFFIX:A;;B}` | Prefix または Suffix のどちらかが入力されている場合は `A` を、両方とも空欄の場合は `B` を出力します（`{IF_AFFIX: - ;;}` のように片方を空にすることも可能です）。 | 適用されません。 |

### テンプレート記述例

```text
%(uploader)s/{PREFIX}{IF_AFFIX: - ;;}{REGEX_1}_%(title).{LIMIT}s [%(id)s]{SUFFIX}
```

* **Prefix に `[2026]` を入力し、`{REGEX_1}` が `ep01` に一致した場合：**
  `投稿者名/[2026] - ep01_動画タイトル [abc123].mp4`
* **Prefix・Suffix がともに空欄の場合：**
  `投稿者名/ep01_動画タイトル [abc123].mp4`

> **注意：** Prefix / Suffix に含まれる Windows のファイル名禁止文字（`\ / : * ? " < > |`）は自動的に全角文字へ置換されます。

---

## 📦 同梱ファイル（Release ZIP の内容）

最新版のアーカイブは [Releases](../../releases) からダウンロードできます。

| ファイル / フォルダ | 説明 |
| :--- | :--- |
| `GAWA.exe` / `GAWA_x86.exe` | コンパイル済み実行ファイル（64bit版 / 32bit版） |
| `GAWA.ahk` | AutoHotkey v1.1 用ソーススクリプト |
| `README.txt` / `README_ja.txt` | ドキュメント（英語 / 日本語） |
| `resources/` | アイコン等の必須リソースフォルダ *(実行ファイルやスクリプトと同じ階層に配置してください)* |

---

## 🛠️ 動作環境とセットアップ

### 必要なもの
* **OS:** Windows 10 / 11
* **AutoHotkey:** [AutoHotkey v1.1](https://autohotkey.com) *(※`GAWA.ahk` を直接実行する場合のみ必要です。`GAWA.exe` / `GAWA_x86.exe` を使用する場合は不要です)*
* **yt-dlp:** [yt-dlp 公式リポジトリ](https://github.com) から `yt-dlp.exe` をダウンロードしてください。

### 併用を推奨する外部ツール（任意）
* **FFmpeg (`ffmpeg.exe`):** 映像と音声の結合、サムネイル・チャプターの埋め込み、音声抽出（`-x`）に必要です。
* **aria2c (`aria2c.exe`):** 複数コネクションによる高速ダウンロードに使用します。
* **Deno (`deno.exe`):** 外部 JavaScript ランタイム（`--js-runtimes`）として使用します。

### 導入手順
1. ダウンロードした ZIP ファイルを任意のフォルダに展開します。
2. `yt-dlp.exe`（および必要に応じて `ffmpeg.exe`、`aria2c.exe`、`deno.exe`）を以下のいずれかに配置します：
   * `GAWA.exe` / `GAWA_x86.exe` / `GAWA.ahk` と同じフォルダ
   * 同階層内の `\bin\` または `\tools\` フォルダ
   * システムの環境変数 `PATH` が通っているフォルダ *(または画面右上の **Tools & Paths** フォルダアイコンから個別にパスを指定することも可能です)*
3. `GAWA.exe`（または `GAWA_x86.exe` / `GAWA.ahk`）を起動します。

---

## 💡 使い方のヒント

* **Cookies の利用:** `cookies.txt` を使用して認証を行う場合は、エクスポートした `cookies.txt` をアプリと同じフォルダに配置してください。
* **入力履歴の個別削除:** コンボボックス（入力欄）のドロップダウンリストを開き、項目にカーソルを合わせた状態で `Delete` キーを押すと、その履歴だけを個別に削除できます。
* **連続実行と並列実行:** **Sequential (1 Window)** にチェックを入れると、1つのコンソール画面で複数URLを順番に処理します。チェックを外すと、URLごとに別々のウィンドウを同時に開いて処理します。

---

## 🤖 開発について

* 直近数週間の機能追加やリファクタリングは、AIと協力しながら開発を行いました。

---

## 📄 ライセンス

このプロジェクトは [MIT ライセンス](LICENSE) のもとで公開されています。詳細は `LICENSE` ファイルをご覧ください。

[🇯🇵 日本語ドキュメント (README_ja.md)](README_ja.md)

A feature-rich, dark-themed GUI frontend for **yt-dlp** built with AutoHotkey v1.1.  
Designed for users who want fine-grained control over format sorting (`-S`), site-specific filename templates, `aria2c` acceleration, and batch URL management without touching the command line—while still offering full raw CLI flexibility when needed.

![GAWA Downloader Screenshot](ここにスクリーンショット画像をドラッグ＆ドロップしたURLを貼る)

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
* **yt-dlp:** Download `yt-dlp.exe` from the [official yt-dlp repository](https://github.com).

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
