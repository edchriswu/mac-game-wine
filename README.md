# 🍷 MacGameWine：自己編的免費 Mac 遊戲環境

用 **CrossOver 26.3.0 公開原始碼**（CodeWeavers 依 LGPL 發布）編出 Wine，
裝進 **Whisky**（[frankea 社群分支](https://github.com/frankea/Whisky)，GPL-3）當外殼，
先把 **勇者鬥惡龍 III HD-2D**（Steam App 2701660）在 M4 MacBook Air 上調好。

```
CrossOver 26.3.0 原始碼 ─┐
x86_64 依賴（自己編）────┼─▶ 🛠 build-engine.sh ─▶ 📦 Libraries.tar.gz ─▶ 🥃 Whisky ─▶ 🎮 DQ3
DXVK / DXMT / MoltenVK ──┘
```

## 📁 檔案

| 圖示 | 檔案 | 做什麼 |
|---|---|---|
| 🧰 | `scripts/mac-tools.sh` | 準備編譯工具（先列出要裝的東西，問過你才裝） |
| 🛠 | `scripts/build-engine.sh` | 下載原始碼 → 編 Wine → 打包成 Whisky 引擎 |
| 📥 | `scripts/install-engine.sh` | 把引擎裝進 Whisky（舊的自動備份，`--restore` 換回） |
| 🍾 | `dq3/setup-dq3.sh` | 建 DQ3 專用 bottle、選 DXVK、放降溫設定、裝 Steam |
| 🚀 | `dq3/make-launcher.sh` | 做「勇者鬥惡龍III.app」，點兩下就開遊戲 |
| 💾 | `dq3/backup-saves.sh` | 備份存檔到「文件/DQ3存檔備份」（開遊戲時也會自動做） |
| ❄️ | `dq3/dxvk.conf` | 30 幀上限、垂直同步、限制編譯著色器的核心數 |
| ☁️ | `.github/workflows/build.yml` | 用 GitHub 的雲端 Mac 編（repo 公開才免費） |

## 🔧 引擎裡有什麼

- 🍷 Wine：CrossOver 26.3.0 原始碼（Wine 11.0 加上 CodeWeavers 的修改），x86_64，經 Rosetta 執行
- 🎨 DXVK-macOS 1.10.3（D3D11→Vulkan）、DXMT 0.80（D3D11→Metal）、MoltenVK 1.4.2
- 🔤 freetype、🔒 gnutls（從原始碼編 x86_64，整包可搬，不靠 x86 版 Homebrew）
- 🧩 wine-mono、wine-gecko（解開內建，每個 bottle 不用各裝一份）
- 🎬 影片：GStreamer 1.28（含 FFmpeg 解碼），外掛跟著引擎走，遊戲開場動畫能播
- 🎮 手把：SDL2 2.32，Xbox／PS／Switch 手把都認得
- 🏷 版本號 26.3.N：比 Whisky 官方引擎（4.x）大，Whisky 不會把它換掉

**沒有包含的**：CrossOver 的封閉部分（它的 app 介面、Apple 的 D3DMetal）。
D3DMetal 不能重新散布；需要的話從 Apple 下載 Game Porting Toolkit，用 Whisky「設定 → Game Porting Toolkit」匯入。DQ3 用 DXVK 就夠。

## ❄️ M4 Air（無風扇）降溫

| 圖示 | 設定 | 在哪 |
|---|---|---|
| 🎞 | 30 幀上限 | `dxvk.conf`（已自動放好） |
| 🖥 | 遊戲內解析度 1440×900 或 1280×800，畫質中 | DQ3 選項 |
| 🔋 | 低耗電模式 | 系統設定 → 電池 |
| 🔍 | Retina 模式保持關閉 | Whisky → bottle 設定 |

## ⚖️ 授權

腳本：MIT。產出的引擎：Wine 為 LGPL-2.1+，DXVK 為 zlib，DXMT 0.80 為 MIT，MoltenVK 為 Apache-2.0。
公開發布引擎時，Release 會附上對應的 CrossOver 原始碼壓縮檔。

做法參考 [LithMS/lith-wine](https://github.com/LithMS/lith-wine)（CrossOver 26.2 在 Apple Silicon 的編譯）
與 [dappermint/winecx-gptk](https://github.com/dappermint/winecx-gptk)（Whisky 引擎的資料夾格式）。
