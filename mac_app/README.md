# 声语（BreezeVoice）Mac 原生客户端

全原生 SwiftUI 打造的 Mac 本地语音聊天客户端（macOS 14+），采用自适应浅色/深色极简界面，内置完整对话、人物记忆、声音库与设置主窗口，并可分离出一个始终置顶、可自由拖动的极光玻璃悬浮语音球进行实时语音聊天。

## 构建、测试与安装

```sh
cd mac_app
swift test
chmod +x build_app.sh
./build_app.sh
```

打包完成后会在 `mac_app/dist/BreezeVoice.app` 生成可直接双击运行的原生 `.app`。如果已安装到「应用程序」目录，更新后可覆盖同步：

```sh
rm -rf /Applications/BreezeVoice.app && cp -R dist/BreezeVoice.app /Applications/BreezeVoice.app
open -a /Applications/BreezeVoice.app
```

## 主要特性

- **原生果味极简主界面**：统一透明标题栏 + 顶部居中 4 项分段导航（对话 / 人物 / 声音 / 设置），自动适配系统浅色与深色模式；右上角唯一控制胶囊集中切换当前语音对象、呼出/收起语音球与查看/重启本地引擎。
- **高效的对话与音频体验**：对话列表支持实时搜索与「主题优先 + 彩色首字头像」展示；聊天区居中限宽阅读，内置轻量语音播放胶囊、悬停导出 WAV 与底部悬浮圆角输入框。
- **可自由拖动的类灵动岛悬浮球**：默认按 `Option + Space` 随时呼出，即使在前台是其他软件时也可直接按住球体、状态胶囊或实时字幕跨屏平滑拖动（`< 4pt` 轻点静音/打断，`≥ 4pt` 拖动并记住位置）；常态仅保留极光球与实时字幕，悬停、静音、报错或点开语气弹窗时平滑展开顶部状态条与底部控制栏。
- **全双工自然插话 + 硬件回声消除**：基于 macOS `AVAudioEngine` VoiceProcessingIO，电脑外放和耳机都支持自然对话与开口打断。
- **Mac 系统原生实时识别**：边说边出极简毛玻璃实时字幕，不占用 Breeze 语音合成显卡线程；如未授权系统语音识别，自动兜底复用后台本地 Whisper。
- **后台自动托管**：打开 App 自动在后台拉起项目 `.venv/bin/python voice_app.py`（若本地 `8000` 端口已启动则自动复用），彻底退出 App 时自动释放后台内存。
