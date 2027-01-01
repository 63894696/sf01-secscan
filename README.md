# 手机安全自检 (sf01-secscan)

面向 Android 9+ 设备的规则驱动只读安全扫描工具. 不修改任何系统设置, 不申请网络权限.

## 原则

- 违背用户设置自动运行的程序都是恶意行为.
- 应用商店不等于安全: 应用商店可能被用作恶意分发渠道. 本工具不看应用来源, 只看设备当前状态.
- 不 root, 不做动态插桩, 不做功耗测量.
- 未知设备只显示通用检查项.

## 目录

| 路径 | 内容 |
| --- | --- |
| `app/` | Android 扫描 App 源码, 图标资源和构建脚本 (无 Gradle, 用 aapt2/d8/apksigner) |
| `rules/rules.json` | 唯一规则源: 桌面/输入法白名单, 关注应用, Echap 监控软件名单(包名+证书指纹), 替换参考 |
| `web/` | 引导和规则静态页面, 读取 `rules.json` |
| `dist/secscan.apk` | 构建产物 (已签名, min SDK 28 / target SDK 29) |
| `dist/icon-1024.png` | 应用图标 (1024px, 由项目图标源图导出) |
| `tools/fix-adb.sh` | PC 侧 adb 修复脚本 (默认只读, `--apply` 逐项确认后执行修复) |
| `tools/import-echap.py`, `tools/import-exodus-trackers.py` | 同步 Echap 名单 / Exodus 追踪器特征到规则 |
| `tools/device-scanner/`, `tools/device-scanner.dex`, `tools/build-device-scanner.sh` | 设备端追踪器扫描器 (fix-adb.sh --trackers 推到设备运行) |
| `tools/scan-trackers.py` | 本地按规则扫描单个 APK 的追踪器特征 (离线备用) |
| `tools/secscan-ai-prompt.md` | PC 侧 AI 辅助操作提示词 (复制粘贴给 AI 助手) |

## PC 侧 AI 辅助 (复制提示词)

若你的 AI 助手能运行终端命令, 可复制 `tools/secscan-ai-prompt.md` 中的提示词粘贴给 AI,
让 AI 按 SecScan 流程操作 PC 侧 adb 并解答问题. 默认只读, 修复逐项确认;
确认后 AI 使用 `--apply --yes` 非交互执行. 提示词文件与介绍页 "AI 辅助操作" 区块均可复制.

## PC 侧 adb 修复

默认只读, 不修改设备:

```bash
./tools/fix-adb.sh
```

逐项询问确认后执行修复 (输入 y 才执行, 执行前自动把当前设置存到 `backups/`):

```bash
./tools/fix-adb.sh --apply
```

非交互 (AI/脚本已确认后): `./tools/fix-adb.sh --apply --yes` (执行前仍自动保存快照).


回滚 (从 `backups/` 最新快照恢复监听器, 无障碍, 默认桌面, 输入法; 默认只读, 逐项确认后执行):

```bash
./tools/fix-adb.sh --restore
./tools/fix-adb.sh --restore --apply
```

可选: `--restore-file FILE` 指定快照, `--device SERIAL` 指定设备, `--rules PATH` 指定规则文件.
修复项: 清空通知监听器, 清空无障碍, 禁用关注应用, 撤销关注应用定位权限,
强停进程, 设默认桌面, 设默认输入法并禁用非白名单输入法. 只读检查还包括 Echap 监控软件名单
(包名; 加 `--certs` 时深入检查证书指纹) 和危险权限审计 (用户区应用已授予的麦克风, 相机,
短信, 通讯录, 后台位置权限; 只读, 不自动撤销). 加 `--certs` 还会按规则 `common.signerPins` 核对
已安装应用签名证书 SHA-256; 加 `--trackers` 把轻量扫描器推到设备端按 Exodus Privacy 特征扫描
用户区 APK 内嵌追踪器 (不拉取 APK, 约 20 秒).
规则读取 `rules/rules.json`, 设备不匹配规则时只做通用检查.

## 构建

```bash
cd app && ./build.sh
```

构建时会把 `rules/rules.json`, `app/assets/icon.png` 复制到 App 资源, 把 `rules/rules.json` 复制到
`web/rules.json`, 编译 `app/res/` 图标资源, 并输出 `dist/secscan.apk`.
签名密钥 `app/secscan.keystore` 不入库. 重新构建并用不同密钥签名时, 需先卸载旧版.

## 规则同步

- Echap 监控软件名单: `tools/import-echap.py <stalkerware-indicators 目录>`
- Exodus 追踪器特征: 先下载 `https://reports.exodus-privacy.eu.org/api/trackers`, 再运行
  `tools/import-exodus-trackers.py <json 文件或 URL>`
- `common.signerPins`: 白名单应用的签名证书 SHA-256 (当选安装版本官方可信时记录)

## 外部规则

把规则文件推到设备的应用专属目录即可覆盖内置规则:

```bash
adb push rules/rules.json /sdcard/Android/data/org.sf01.hnr320t.secscan/files/rules.json
```

规则文件不可用时回退到内置规则.

## 规则格式

```json
{
  "schema": 1,
  "updated": "2026-12-31",
  "common": {
    "homeWhitelist": [{"pkg": "...", "name": "...", "note": "..."}],
    "imeWhitelist": ["..."]
  },
  "profiles": [
    {
      "id": "hisense-hnr320t-a10",
      "name": "海信 HNR320T / Android 10",
      "match": {"brand": "Hisense", "model": "HNR320T", "release": "10"},
      "watch": [{"pkg": "...", "label": "...", "locationPerms": true}]
    }
  ]
}
```

## 声明

本工具只做只读检查. 修复操作 (禁用应用, 清空监听器, 强停进程) 不在 App 内完成; 请在 PC 侧使用 `tools/fix-adb.sh`, 从项目仓库 https://github.com/63894696/sf01-secscan 下载.

## 许可

AGPL-3.0, 见 `LICENSE`. 规则数据单独维护.
