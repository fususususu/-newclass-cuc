# 协和课表私有备份

Android、Windows 自动同步和网页手动备份共用七牛私有空间。配对设备在打开、返回前台或联网时检查快照。只读码可以解密课表，请仅在本人设备使用。

**多设备绑定不限制数量**：第一台 Android/Windows 设备用写入邀请码绑定并开启自动上传；在任意已绑定设备（Android 的“课表云备份”页，或 Windows 的“课表同步与手机授权”页）复制**完整配对码**，粘贴到其他 Android/Windows 设备即可绑定同一份备份。网页使用**只读码**，可同时在多个浏览器绑定。邀请码只用于第一台设备，不要转发；完整配对码和只读码都包含解密所需信息。设备丢失时请在旧设备解除绑定；需要彻底隔离时请重新 enroll 一个新账户。

**Windows 本地开发版**在“课表同步与手机授权”中提供两个操作。“刷新教务课表并备份”需要有效的教务登录。“仅备份本机课表”可在教务会话过期时使用，仍需联网并已开启自动同步。上传前请核对本机课表，尤其是其他设备也在写入时。页面按本机上次成功上传的内容判断是否有变化，不会读取或比较其他设备刚上传的快照。首次绑定遇到超时，请保留配对信息并稍后重试。

## 按学号找课表

七牛文件管理中输入前缀 `backups/00123456/`。示例文件 `2026-12-30_10-15-02_课表_5.bin` 按北京时间排序，末位是账户序号，区分同一学号的不同配对账户。明文学号仅用于查找，不作为登录凭证或恢复依据。内容仍为加密课表，下载后不能直接当表格打开。

Windows 从登录账号取数字学号，升级后即使课表未变化也会补传一次。网页在「我的数据」填写学号，留空沿用该写入账户上一次的目录，首次未填使用「待补学号-序号」。学号为 5 至 20 位数字，保留前导零。手填学号未经校方认证。教务密码、验证码和教务会话不参与备份。

先部署 Worker，再更新客户端。原有快照可直接恢复，不要求迁移。管理脚本使用本机已有 Windows 加密凭证。在 PowerShell 7 运行 `./cloud/archive.ps1` 只列本机映射。加 `-PreviewRemote` 预览每个账户下一份旧快照，加 `-Apply` 逐份复制并回读核验后更新 D1 路径，最多每账户 100 份。个人网页和 Windows 分别传入核实后的 `-WebStudent`、`-WindowsStudent`，未提供时跳过对应账户。Windows 还核对本机绑定。原件保留，会额外占用空间。管理端走原 Worker 的 /admin/archive，公开 Pages 中转不提供管理操作。

## 上线前

1. 新建七牛 Kodo 私有空间，关闭公共访问，保持 backups/ 自动删除关闭。使用仅限该空间的读写凭证。核实免费额度、下行流量和预算告警。按 [七牛 S3 文档](https://developer.qiniu.com/products/kodo/development-guidelines/aws-s3-compatible/0-s3-access-domainname) 记录区域和 **S3 空间名**。
2. 使用 Node 24 在 cloud 下执行 npm ci 和 npm test。复制 wrangler.toml.example 到 wrangler.toml。用 Wrangler 创建 D1 数据库 cuc-schedule，填入 database_id。执行 npx wrangler d1 execute cuc-schedule --remote --file schema.sql。确认 ORIGIN 为网页所在的 HTTPS 源，不包含路径。部署前按账户配置请求和存储限制。
3. 用密码管理器生成随机 32 字节的标准 Base64 管理凭证。只在本地保存原文，将这串文本的 SHA-256 摘要以标准 Base64 写入 Worker 的 ADMIN_HASH。使用 Wrangler secret put 分别设置 ACCESS_KEY、SECRET_KEY、BUCKET、REGION 和 ADMIN_HASH。可选设置 BREVO_KEY 和已验证的 SENDER。不得放入仓库、页面或日志。
4. 执行 npx wrangler deploy。先用合成数据确认私有空间匿名不可读、上传及恢复、邮件和生命周期。再将 pwa/config.mjs 的 api 设置为 Worker HTTPS 源（不带尾斜线），更新 sw.js 缓存版本并发布网页。没有配置时云端界面隐藏，不发送请求。

## 管理操作

仅通过 HTTPS 以 Authorization Bearer 管理凭证请求。不要把密钥放进 URL。管理端与用户端使用不同的凭证。

- POST /admin/enroll 接收空对象或含自愿提供的 email 的 JSON。返回 owner、writer 和 proof。管理员先在独立渠道核实本人身份，将这三项私下交给用户。服务端只保留写入凭证和恢复验证凭证的摘要。邮箱用于失败告警。
- 用户先导入 .ics，在「我的数据」中粘贴 writer，点「生成配对码」，保存完整配对码后上传。再次导入会断开配对，需粘贴先前完整配对码再上传。新设备只需粘贴只读码并连接。多台 Android/Windows 共用同一份备份时，首台用 writer 邀请码绑定，其余设备在已绑定端复制完整配对码后粘贴绑定，数量不限；网页只读码可多浏览器使用。每次上传上限 512000 字节，每个账户间隔至少一分钟。
- 恢复时管理员核实本人后 POST /admin/grant，JSON 包含 owner、proof，可指定 version，默认最近一份。D1 snapshots 以 owner 和 version 查询历史。将返回的一次性凭证交给用户。用户在保存的配对码末尾追加英文句点和凭证，点「用恢复凭证取回备份」。5 分钟内限用一次，网络失败需重新签发。管理员无需用户的解密密钥。丢失全部配对码且无可用设备时无法解密。
- 服务端限制 15 分钟窗口内 5 次验证失败。已配置邮件时在阈值触发一次告警。仅发送一次请求，429、5xx 和网络错误由用户稍后手动重试，其他 4xx 先修正权限或输入。用响应 X-Request-Id 排查。D1 仅定时清理过期恢复凭证和超过 30 天的操作日志。快照和索引不设自动删除，注意存储用量。

日历解析使用 [ical.js 2.2.1](https://www.npmjs.com/package/ical.js/v/2.2.1) 的原始 dist/ical.min.js，许可见 pwa/ICAL-LICENSE.txt。
