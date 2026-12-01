# VRChat Avatar (Unity) セットアップ GUI 設計仕様書

- **日付**: 2026-12-01
- **対象リポジトリ**: `dsh-vrc-unity-supporter` (`vrc-avatar-ai-supporter`)
- **対象 OS**: Windows 10 / 11（Windows PowerShell 5.1 標準搭載環境）

---

## 1. 目的とゴール

配布 ZIP（GitHub Releases 等）および GitHub リポジトリ利用者が、コマンドライン操作に不慣れでも **ダブルクリックから初回チャット送信まで** を迷わず完了できる、スマホの初期設定（オンボーディング）風スライド型セットアップ GUI を提供する。

### 成功基準
1. Python・Git 未導入の Windows 10/11 PC でも、ZIP 展開直後の `setup.cmd` ダブルクリックで即座に GUI が起動する。
2. 5 つのスライドを横スライドアニメーションで順に進め、環境診断・不足ツール導入（`winget` / 公式リンク）・4 AI アプリへのプラグイン導入/更新/削除・Unity プロジェクト事前確認・初回プロンプトコピーを完結できる。
3. 日本語・英語を OS 言語から自動判定し、画面上（Slide 1 および上部ヘッダー）でいつでも切り替えられる。
4. UI 層とロジック層を分離し、ロジック・XAML・ロケールを自動テストで検証でき、`tools/verify-package.ps1` および `tools/build-release.ps1` の全制約を満たす。
5. 既存の CUI インストーラ（`install.cmd` / `installer/install.ps1` / `installer/uninstall.ps1`）の挙動を壊さない。

---

## 2. 画面構成とユーザーフロー（全 5 スライド）

### 共通レイアウト
- **ウィンドウ**: 初期サイズ `880 x 660`（最小 `780 x 580`、リサイズ可）、白〜淡グレー基調のクリーンなデザイン（アクセントカラー: 青紫系 `#4F46E5`、成功 `#16A34A`、注意 `#D97706`、エラー `#DC2626`）。
- **上部ヘッダー**: アプリ名・バージョン（`package.json` から動的読込）・言語切替トグル（`日本語 / EN`）。
- **中央スライド領域**: 1 画面 1 テーマ。次へ／戻る時に `TranslateTransform.X` ＋ `Opacity` のイージングアニメーション（約 220ms、進むときは右→左、戻るときは左→右）で滑らかに遷移する。
- **下部ナビゲーションバー**:
  - 左: `詳細ログ` 開閉トグル（通常時は閉じて画面をすっきり保つ。開くとリアルタイムログと「ログファイルを開く」ボタンを表示）
  - 中央: ステップインジケーター（5 つのドット `● ○ ○ ○ ○`、現在位置を強調。完了済み／任意のステップへクリック移動も可）
  - 右: `戻る` ボタン、`スキップ`（Slide 4 のみ）、`次へ` / `はじめる` / `完了` ボタン
- **非同期処理オーバーレイ / ステータス帯**: `winget` やプラグイン導入・環境再チェックの実行中は、該当操作ボタンを無効化し、プログレスバーと現在処理中メッセージを表示する（二重実行を防止）。

### Slide 1: ようこそ（Welcome）
- アプリタイトル・アイコン（シンプルなベクターパス）・短い説明文（「AI に頼んで VRChat アバター改変を進めるための初期設定を行います」）。
- 画面中央に大きめの **言語選択カード（日本語 / English）**。選択した瞬間に UI 全体の文言を即時切り替える。
- 処理の 4 ステップ概要を短いアイコン付きリストで表示（環境チェック → プラグイン導入 → プロジェクト確認 → はじめ方）。
- メイン CTA: **「はじめる →」** ボタン。

### Slide 2: パソコンの環境チェック（Environment Check）
- Slide 2 に初めて入ったとき自動でスキャンを実行。右上に **「すべて再チェック」** ボタンを配置。
- **必須ツール** と **任意ツール（機能別）** の 2 セクションに分けてカード／行表示する。

| 区分 | ID | 表示名 | 検出方法 | `winget` ID | 公式 URL |
|---|---|---|---|---|---|
| 必須 | `git` | Git for Windows | `Get-Command git` / 既定パス → `git --version` | `Git.Git` | `https://git-scm.com/install/win` |
| 必須 | `python` | Python 3.10 以上 | `python` / `py -3` → バージョン `>= 3.10` 判定 | `Python.Python.3.12` | `https://www.python.org/downloads/windows/` |
| 必須 | `unity_hub` | Unity Hub | `%ProgramFiles%\Unity Hub\Unity Hub.exe` | `Unity.UnityHub` | `https://creators.vrchat.com/sdk/upgrade/current-unity-version/` |
| 必須 | `unity_editor` | Unity 2022.3.22f1 | `tools/unity-environment.ps1` の `Find-DshUnityEditor '2022.3.22f1'` | なし（Unity Hub 経由） | `https://creators.vrchat.com/sdk/upgrade/current-unity-version/` |
| 必須 | `vpm_client` | VCC または ALCOM | `%LOCALAPPDATA%\VRChatCreatorCompanion` / `%LOCALAPPDATA%\Programs\ALCOM` | なし | ALCOM: `https://vrc-get.anatawa12.com/alcom/` / VCC: `https://vcc.docs.vrchat.com/guides/getting-started/` |
| 任意 | `blender` | Blender（非対応衣装・小物用） | `DSH_BLENDER` / `Get-Command blender` / `%ProgramFiles%\Blender Foundation` | `BlenderFoundation.Blender` | `https://www.blender.org/download/` |
| 任意 | `photocraft` | PhotoCraft（PSD 色替え用） | `PHOTOCRAFT_CLI` / 既定パス / `Get-Command photocraft-cli` | なし | `https://getartcraft.com/apps/photocraft` |

- 各行の表示: ステータスバッジ（`OK` / `未導入` / `バージョン不足` / `任意・未導入`）、検出したバージョンまたはパス、アクションボタン。
- `winget` 利用可否を事前検出し、利用可能な PC で `winget` ID がある未導入ツールには **「自動導入 (winget)」** ボタン＋ **「公式サイト」** リンクを表示。
  - `winget install --id <ID> -e --accept-package-agreements --accept-source-agreements` を実行。
  - 実行前に対象ツール名とコマンドを明示した確認ダイアログを表示する。
  - 完了後、レジストリの Machine / User `Path` から現在のプロセスの `$env:PATH` を再構築し、自動で再チェックを実行する。
- 未導入の必須項目が残っていても「次へ」はブロックせず、軽い注意表示にとどめる（後から戻って導入できるようにする）。

### Slide 3: AI アプリを選んでプラグインを導入（AI Agent Setup）
- 上部に **導入元の選択**（Claude Code / Codex 向け、ラジオボタン）:
  - **GitHub から導入（おすすめ・自動更新しやすい）**: `mistraparutenaste/vrc-avatar-ai-supporter`
  - **このフォルダから導入（オフライン / 展開済み ZIP の場所を使用）**: パッケージルートパス
- 4 つの AI アプリを 2x2（または縦並びカード）で表示。複数アプリへの導入に対応。

| アプリ | 検出方法 | 導入 / 更新 | 削除 | 補足案内 |
|---|---|---|---|---|
| **Claude Code** | `Get-Command claude` ＋ `claude plugin list`（または `~/.claude/plugins/` 確認） | `claude plugin marketplace add <source>` → `claude plugin install dsh-vrc-unity-supporter@dsh-vrc-unity-supporter`（更新時は `marketplace update` + `plugin update`） | `claude plugin uninstall dsh-vrc-unity-supporter@dsh-vrc-unity-supporter` | 導入後、新しいセッションを開始 |
| **Codex** | `Get-Command codex` | `codex plugin marketplace add <source>`（更新時は `codex plugin marketplace upgrade dsh-vrc-unity-supporter`） | `codex plugin marketplace remove dsh-vrc-unity-supporter`（コマンド非対応時は手順案内） | Codex アプリの **Plugins** で「VRChat Avatar (Unity)」を有効化 |
| **Antigravity** | `%USERPROFILE%\.gemini` または `agy` コマンドの有無 ＋ `%USERPROFILE%\.gemini\config\plugins\dsh-vrc-unity-supporter\.antigravity-plugin\plugin.json` のバージョン確認 | パッケージルートから `%USERPROFILE%\.gemini\config\plugins\dsh-vrc-unity-supporter` へ一時フォルダ経由で安全にコピー配置・更新 | `%USERPROFILE%\.gemini\config\plugins\dsh-vrc-unity-supporter` を確認のうえ削除 | Antigravity の **Plugins** で「VRChat Avatar (Unity)」が有効か確認 |
| **DeepSeek Harness (DSH)** | `installer/install.ps1` と同等のインストール先検出 ＋ `%USERPROFILE%\.dsh\profiles\desktop\package.json` 確認 | 既存の `installer/install.ps1` を呼び出し（DSH 起動中なら終了を案内） | 既存の `installer/uninstall.ps1` を呼び出し | 新しいセッションでプリセット **VRChat Avatar** を選択 |

- 各カードに **ステータスバッジ**（アプリ未検出 / プラグイン未導入 / 導入済み `vX.Y.Z`）、**「導入」または「更新」**ボタン、導入済み時の **「削除」**ボタン、未検出時の **「公式サイト」**リンクを配置。
- 下部に補助アクションとして **「AI に丸投げ導入プロンプトをコピー」** ボタンを配置（CLI 未導入でデスクトップアプリだけ使っている場合など）。

### Slide 4: Unity プロジェクトの事前チェック（任意・スキップ可）
- **読み取り専用**であることを画面上部に明記（「プロジェクトのファイルは一切変更しません」）。
- **「フォルダを選択」** ボタン（`System.Windows.Forms.FolderBrowserDialog`）＋パス入力欄＋ **「チェック実行」** ボタン。
- チェック項目（`tools/doctor.ps1` および `tools/unity-environment.ps1` の判定仕様を踏襲）:
  - フォルダ構造（`Assets` / `ProjectSettings` の存在）
  - プロジェクトの Unity バージョン（`2022.3.22f1` か）と対応 Editor の存在
  - `VRChat SDK - Avatars` (`com.vrchat.avatars`) の導入状態
  - 主要 VPM パッケージ一覧（Modular Avatar / VRCFury / Avatar Optimizer / TexTransTool / Meshia / VRCQuestTools）
  - パッケージ上書き破損 (`Packages/<id>/package.json` と宣言版の不一致) および `Assets/lilToon` 混在警告
  - Git 管理状態（`.git` の有無）
  - Unity 起動ロック状態（`Get-DshUnityLock`）
- 結果を `OK / WARN / FAIL / INFO` の色分けリストで表示。未選択のまま「スキップ / 次へ」で Slide 5 へ進める。

### Slide 5: 準備完了！（Ready to Start）
- 完了ヘッダーと、Slide 3 で導入した（または検出された）AI アプリ別の **次の 3 ステップ** を自動表示。
- **「最初に送るプロンプト」カード**:
  - 定番プロンプトのプリセットを切り替え可能：
    1. 構成を調べる（既定・読み取り専用）：「このプロジェクトのアバター構成を調べて」
    2. 衣装トグルを作る例：「Outfit_Hoodie を『衣装/パーカー』からオン・オフできるようにして。初期状態はオンで」
    3. 性能ランクを調べる例：「性能ランクと、パラメータがあと何 bit 使えるか調べて」
  - ワンクリック **「プロンプトをコピー」** ボタン（コピー後に「コピーしました ✓」を 2 秒表示）。
- 補助ボタン:
  - Slide 4 でプロジェクトを選んでいた場合：**「プロジェクトフォルダを開く」** ボタン
  - **「GitHub の使い方ページを開く」** ボタン
  - **「完了して閉じる」** ボタン

---

## 3. アーキテクチャとファイル構成

UI とビジネスロジックを厳密に分離し、単一責任のモジュール構成とする。

| ファイル | エンコーディング制約 | 責務 |
|---|---|---|
| `setup.cmd` | ASCII のみ (`<= 0x7F`) | ルート配置ランチャー。`start "" powershell.exe -NoProfile -ExecutionPolicy Bypass -STA -WindowStyle Hidden -File "%~dp0installer\setup-gui.ps1"` を起動し、コマンドプロンプト窓を残さない |
| `installer/setup-core.ps1` | UTF-8 **BOM あり** | UI に一切依存しない純粋なロジックモジュール（dot-source 可能） |
| `installer/setup-locale.json` | UTF-8 **BOM なし** | `ja` / `en` の全 UI 文字列・手順ガイド・エラーヒント・公式 URL 定義 |
| `installer/setup-ui.xaml` | UTF-8 | WPF ウィンドウ・共通スタイル・5 スライド・アニメーションリソース定義 |
| `installer/setup-gui.ps1` | UTF-8 **BOM あり** | XAML 読込、多言語適用、スライド遷移アニメーション、非同期 Runspace 管理、イベント接続、ログ出力 |

### `installer/setup-core.ps1` の公開関数インターフェース
すべて構造化オブジェクト（`[pscustomobject]`）を返し、外部コマンド実行やファイルシステム操作はテスト時にパス・実行関数を差し替え可能にする。

1. `Get-SetupPackageInfo -PackageRoot <path>`
   - `package.json` から `Name`, `Version`, `PackageRoot` を取得。
2. `Get-SetupLocale -LocalePath <path> -Language <'ja'|'en'>`
   - ロケール辞書を読み込み、欠損キーがあれば英語→キー名へフォールバック。OS 言語判定用 `Resolve-SetupDefaultLanguage` も提供。
3. `Update-SessionPathFromRegistry`
   - `HKLM` と `HKCU` の `Environment\Path` を結合して重複排除し、現プロセスの `$env:PATH` を更新する。
4. `Get-SetupEnvironmentStatus -PackageRoot <path>`
   - `winget` 利用可否および 7 ツール（必須 5 + 任意 2）の `{ Id, Category, Status, Detail, Version, WingetId, DocsUrl, CanWinget }` 一覧を返す。
5. `Install-SetupToolWithWinget -WingetId <string> [-LogCallback <scriptblock>]`
   - `winget install` を子プロセスで実行し、標準出力/標準エラーをコールバックへ逐次流し、`{ Success, ExitCode, Output }` を返す。
6. `Get-SetupAgentStatus -PackageRoot <path> [-AntigravityTargetDir <path>] [-DshProfileDir <path>]`
   - 4 AI アプリ（`claude`, `codex`, `antigravity`, `dsh`）それぞれの `{ Id, AppDetected, PluginInstalled, InstalledVersion, CanInstall, CanUninstall, Detail, DocsUrl }` を返す。
7. `Install-SetupPluginForAgent -AgentId <id> -PackageRoot <path> -SourceMode <'github'|'local'> [-AntigravityTargetDir <path>] [-LogCallback <scriptblock>]`
   - 指定アプリへプラグインを導入または更新し、結果を `{ Success, Message, NextStepKey, Output }` で返す。
8. `Uninstall-SetupPluginForAgent -AgentId <id> -PackageRoot <path> [-AntigravityTargetDir <path>] [-LogCallback <scriptblock>]`
   - 指定アプリからプラグインを削除し、結果を `{ Success, Message, Output }` で返す。
9. `Get-SetupProjectStatus -ProjectPath <path> -PackageRoot <path>`
   - `tools/unity-environment.ps1` を共用し、Unity プロジェクトの診断結果 `{ ValidProject, ProjectPath, Checks: @({ Key, Status, Detail }), Summary }` を返す。
10. `Get-SetupStarterPrompts -Language <'ja'|'en'> -AgentIds <string[]> [-ProjectPath <path>]`
    - 選択アプリに応じた開始手順と、コピー用スタータープロンプト一覧、AI 丸投げ導入プロンプトを返す。

### 非同期実行と UI スレッド設計（`installer/setup-gui.ps1`）
- 長時間処理（環境スキャン・`winget`・各プラグイン導入/削除・プロジェクト診断）は `[powershell]::Create()` ＋専用 Runspace で実行し、UI スレッドの `DispatcherTimer`（100ms 間隔）で完了とログキューをポーリングして安全に UI を更新する（PowerShell WPF でありがちなクロススレッド例外やデッドロックを回避）。
- ログはメモリ上のコレクションと `%TEMP%\dsh-vrc-setup-YYYYMMDD-HHmmss.log`（UTF-8）の両方へ追記する。
- 起動時に WPF ロードや XAML パースで致命的例外が起きた場合は、ログへ書き出したうえで `System.Windows.MessageBox` でエラー内容とログパスを表示して終了する。

---

## 4. 安全性・エッジケース対策

1. **Antigravity コピー時の自己破壊防止**:
   - `PackageRoot` と `AntigravityTargetDir` が同一（または親子関係）の場合はコピー・削除を拒否し、安全にメッセージ表示する。
   - コピー時は `.git`, `dist`, `tests`, `node_modules`, `__pycache__`, `docs\superpowers` を除外し、一時フォルダへコピー完了後に既存フォルダと入れ替える。
2. **DSH 起動中ガード**:
   - 既存の `installer/install.ps1` / `uninstall.ps1` を呼び出す前に `DeepSeek Harness` プロセス起動中を検知した場合、アプリ終了を促すわかりやすいメッセージを表示する。
3. **配布 ZIP の Zone.Identifier（ブロック）対策**:
   - 起動できた時点で実行自体は通っているが、失敗時や `release/00_README_JA.txt` には引き続きブロック解除手順と `setup.cmd` の案内を明記する。
4. **Unity プロジェクト非破壊**:
   - Slide 4 のプロジェクト診断は完全な読み取り専用とし、`.git` 作成や Editor スクリプト配置は一切行わない。
5. **パッケージ検証・リリースビルドとの整合**:
   - `tools/verify-package.ps1` の `$required` に `setup.cmd`, `installer/setup-core.ps1`, `installer/setup-gui.ps1`, `installer/setup-ui.xaml`, `installer/setup-locale.json` を追加する。
   - `tools/build-release.ps1` の `$include` に `setup.cmd` を追加し、`$exclude` に `docs/superpowers/*` パターン（内部設計書・実装計画）を除外する処理を追加する。
   - `release/00_README_JA.txt` と `README.md` に `setup.cmd`（セットアップ GUI）の起動案内を追記する。

---

## 5. テスト戦略

既存の回帰テストスイート（`python -B -m unittest discover -s tests -v`）に `tests/test_setup_gui.py` を追加する。

1. **ロケール整合性テスト**:
   - `installer/setup-locale.json` が BOM なし UTF-8 の有効 JSON であること。
   - `ja` と `en` でトップレベルおよびネスト内の全キーが完全一致し、空文字が存在しないこと。
2. **XAML 構文・ロードテスト**:
   - PowerShell `-STA` から `PresentationFramework` を使って `installer/setup-ui.xaml` を `XamlReader::Parse` し、名前付きコントロール（5 つのスライド、進捗ドット、ナビボタン、ログパネル等）がすべて解決できること。
3. **コアロジック単体テスト（モック／一時ディレクトリ使用）**:
   - `Get-SetupPackageInfo` が `package.json` の名前とバージョンを正しく返すこと。
   - `Install-SetupPluginForAgent` / `Uninstall-SetupPluginForAgent`（`antigravity`）が一時ターゲットディレクトリへ正しく配置・更新・削除でき、`.git` 等を除外し、同一パス指定時は安全に拒否すること。
   - `Get-SetupProjectStatus` が仮設 Unity プロジェクト（2022.3.22f1 / 非対応版 / SDK 欠落 / パッケージ上書き破損 / `Assets/lilToon` あり）を期待通りの `PASS / WARN / FAIL` で判定すること。
   - `Get-SetupStarterPrompts` が日英それぞれでアプリ別手順とプロンプトを返すこと。
4. **パッケージ整合テスト**:
   - `powershell -NoProfile -ExecutionPolicy Bypass -File tools\verify-package.ps1` が `verify-package: OK` で終了すること。
   - `tools/build-release.ps1 -AllowDirty` で生成される ZIP に `setup.cmd` と `installer/setup-*` が含まれ、`docs/superpowers/` が含まれないこと。
5. **手動スモーク確認**:
   - 実機 Windows で `setup.cmd` を起動し、5 スライドの横スライド遷移、日/英リアルタイム切替、環境チェック、プロジェクト診断、プロンプトコピーの動作を確認する。
