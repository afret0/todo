# todo

对标 Microsoft To Do 的自持数据待办应用，Flutter 六端（Android/iOS/macOS/Windows/Linux/Web）。

- 零自建服务器：同步走 WebDAV（坚果云等）或 S3 兼容对象存储（阿里云 OSS/MinIO/R2 等）。
- 纯增量同步：分段日志 + head 指针，网络上只传变更；删除走 tombstone 同通道；逐记录 LWW 冲突合并。同步契约见 `.github/copilot-instructions.md`。

## macOS 首次打开

应用未做 Apple 公证，浏览器下载 dmg 安装后首次启动可能被 Gatekeeper 拦（「Apple 无法验证」）：右键点 app →「打开」，或系统设置 → 隐私与安全性 →「仍要打开」。启动后应用会自动清除隔离标记，之后不再弹。

## 开发

```bash
flutter analyze && flutter test
flutter run -d macos
```
