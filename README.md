# Hello Agent

Hello Agent 是一個 macOS Menu Bar app：它依照你設定的時間，以安全、非互動的方式呼叫本機 Codex CLI，送出一則喚醒訊息。

它是個人使用的 MVP，目前以原生 SwiftUI 實作。app 只會在選定時間執行一次；睡眠或 app 未執行而錯過的排程會被記錄，但不會補送。

## 你需要什麼

- macOS 15 或更新版本
- Xcode（開啟專案或使用 `xcodebuild`）
- 已安裝並登入的 [Codex CLI](https://help.openai.com/en/articles/11096431-api-codex-cli-and-sign-in-with-chatgpt)

安裝 Codex CLI：

```bash
npm install -g @openai/codex
```

之後在終端機執行一次 `codex`，完成登入。Hello Agent 會從目前環境的 `PATH` 與 `~/.local/bin/codex` 尋找 CLI。

## 最快啟動方式

### 用 Xcode

1. 以 Xcode 開啟 `HelloAgent.xcodeproj`。
2. 選擇 `HelloAgent` scheme。
3. 按 `⌘R`。
4. 到螢幕右上角選單列點選 Hello Agent，選擇「設定…」。

Hello Agent 是選單列 app，所以不會出現在 Dock。

### 用終端機

在 repo 根目錄執行：

```bash
xcodebuild \
  -project HelloAgent.xcodeproj \
  -scheme HelloAgent \
  -configuration Debug \
  -derivedDataPath /tmp/hello-agent/derived-data \
  build

open /tmp/hello-agent/derived-data/Build/Products/Debug/HelloAgent.app
```

如果你的 Xcode 不在預設位置，先選擇它：

```bash
sudo xcode-select --switch /Applications/Xcode.app/Contents/Developer
```

## 第一次設定

1. 從選單列開啟「設定…」。
2. 確認或編輯「喚醒訊息」並儲存。預設訊息只要求 Codex 回覆 `OK`，不執行任何操作。
3. 在「日常設定」選擇時間與星期，並開啟「啟用喚醒排程」。首次啟動預設為週一至週五 06:30、但排程停用。
4. 可選擇保留「登入 Mac 時自動啟動 Hello Agent」。關閉此選項不會刪除排程，但 app 必須保持執行才能觸發。

「立即執行」會真的呼叫 Codex，可能消耗額度；它使用隔離工作目錄、`--sandbox read-only` 與 `--ephemeral`。

## 測試

執行完整單元與 UI 測試：

```bash
xcodebuild \
  -parallel-testing-enabled NO \
  -project HelloAgent.xcodeproj \
  -scheme HelloAgent \
  -configuration Debug \
  -derivedDataPath /tmp/hello-agent/test-derived-data \
  test
```

測試會使用假 Codex CLI，不會發出真實互動或消耗額度。

## 專案結構

- `src/HelloAgent/`：SwiftUI app、Codex CLI adapter、排程、執行紀錄、通知與登入時啟動。
- `src/HelloAgentTests/`：核心行為與 CLI contract 測試。
- `src/HelloAgentUITests/`：Menu Bar 與設定視窗的主要旅程測試。
- `docs/agents/`：產品領域語言、Linear 與 triage 協作規則。

## 發行狀態

目前是開發版：尚未建立 DMG、Developer ID 簽署或 notarization 流程。請從 Xcode 或上述終端機指令啟動，不要將 `/tmp` 的產物視為可分發安裝包。
