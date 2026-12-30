# LingoClass 原生 iPad 版

这个分支从原生 macOS 版 5e7a38f 分出。iPad target 和 App Playground 共用课堂数据库、语音识别、翻译、口音分类和回听逻辑。它们都能独立运行，无需 Windows 上的转写服务。

## 免费在本机运行

1. 在 iPad 安装 Apple 的 [Swift Playground](https://apps.apple.com/cn/app/swift-playground/id908519492)。
2. 在“文件”中解压 LingoClass.swiftpm.zip，把 LingoClass.swiftpm 保存在固定位置。若从 GitHub Actions 下载，先解开外层产物 ZIP。
3. 在 Swift Playground 里浏览并打开 LingoClass.swiftpm。按上方运行按钮，首次编译请保持应用在前台。Apple 提供了[在独立窗口运行的说明](https://support.apple.com/en-lamr/guide/playgrounds-ipad/itc650868b1f/ipados)。
4. 打开课程或快速录音，允许麦克风和语音识别权限。默认仅在设备上转写。若没有系统翻译语言包，请先在系统翻译 App 下载所需语言。首次启用本机音频留存前请取得录音许可。

这种方式从 Playground 打开工程。主屏幕上没有独立安装的 LingoClass 图标，也无需在第三方工具中保留 Apple 账户。课后先在应用内点“结束”并导出重要课堂，再停止 Playground。替换工程、删除应用或清理其数据前，请先验证导出和备份。不要假定不同工程或独立 IPA 能访问相同的课堂库。

## 使用与区别

- 首页可按课表选择课程、恢复上次课堂或快速录音。课程支持术语、口音、单次、每周和每月排课。
- 录音时有试音、双语字幕、冻结阅读、回到实时和重点标记。轻点双矩形按钮显示浮动字幕，拖动顶部横条调整位置。开启触控穿透后仍可用底部按钮隐藏浮层。
- iPad 的字幕浮层在应用内显示，与课件并排时可使用 iPad 多任务窗口。离开前台、音频中断或输入设备断开会暂停采集，回到应用后手动继续。
- 历史详情支持搜索、原文与译文校对、笔记、课堂提纲、术语、按句回听、倍速、重新识别、补译和分享导出。音频保留默认关闭，启用后可另设自动清理规则。
- macOS 与 iPad 之间没有自动同步。IPA 是另一个交付形式，独立安装需要有效签名，无法把未签名的 IPA 直接作为 App 安装。

## 构建与验证

在仓库根目录运行以下命令，生成器使用 Python 3.10 及以上。口音模型来自固定的原生分支提交。

~~~sh
git fetch origin codex/fix-recording-start
git restore --source=df0c9a02e86caabbc7730660226880c6507b9cc3 --worktree -- ClassroomTranslator/Resources/AccentECAPA.mlpackage
python3 Tools/generate-ipad-project.py --check
python3 Tools/pack-ipad-playground.py Build
cd Build/LingoClass.swiftpm
xcodebuild -scheme LingoClass -destination 'generic/platform=iOS' -derivedDataPath ../PlaygroundDerived CODE_SIGNING_ALLOWED=NO build
~~~

[Playground 构建](https://github.com/LeoZhou0423/ClassroomTranslator/actions/runs/52739552268)验证了权限与模型资源。[真机 IPA 构建](https://github.com/LeoZhou0423/ClassroomTranslator/actions/runs/52737726939)验证了 iPad 设备类型、ARM64 和包完整性。编译结果不能证明设备上的转写准确度、系统语言包可用性或长期稳定性。
