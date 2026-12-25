# Listen1 跨设备传输

Flutter 通过同一 Supabase 账号的私有频道 `l1ft:v1:<uid>` 发现设备并发送请求。
频道上的设备都可以看到文件名、大小、设备名称和临时公钥。客户端收到同意后才连接
`wss://l1ft.040905.xyz/v1`。账号内设备及 Supabase 信令服务是信任边界。
自动接收会允许同一账号的其他设备写入剪贴板或下载目录，请按设备分别开启。

## 配置

从仓库根目录运行以下命令。先核对目标 Supabase 项目、Worker 的 Auth URL 与自定义域名。
SQL 只配置 Realtime 权限，重复执行会重建同名策略。已由迁移工具应用时无需重复执行。

```sh
supabase db query --linked --project-ref jtvxrwybwvgpqobyhaoy --file supabase/migrations/20261225000100_device_transfer.sql
npm ci --prefix workers/supabase-proxy
cd workers/file-transfer
../supabase-proxy/node_modules/.bin/wrangler deploy
curl -fsS https://l1ft.040905.xyz/health
```

Worker 从请求头读取用户访问令牌和公开的项目 API key，调用固定的 Supabase Auth
地址验证用户。无需设置 service role 或 Cloudflare 管理令牌。请勿记录请求头。
每个用户一个 Durable Object，最多 8 条并发 WebSocket 连接，同一房间每个角色仅一条。
约两小时后清理会话。客户端使用 X25519、HKDF 和 ChaCha20-Poly1305。
每次传输生成新密钥，独立的分块与确认序号绑定传输顺序。中转只转发密文。

## 额度口径

`GET /quota` 需要同样的身份验证。这个普通 HTTP 查询不会加入文件传输房间。
使用单独的计数对象按 UTC 日期汇总，仅保存当天的计数和累计时间。
每日基准为 100,000 次请求及 13,000 GB·s。传入消息每 20 条折算一次，
计入握手、告警和计数调用。中转连接定期和结束时批量上报。
运行时长按发送端连接秒数乘以 0.125 估算。客户端缓存 60 秒。

休眠、重叠连接、上报延迟、跨日、其他应用的用量以及查询和写入限制均可能影响估算。
进度环显示两项剩余比例中的较小值。计数失败时不阻止传输。
如更换套餐，应同步更新 Worker 基准、重置周期和客户端说明。
参考 [Durable Objects 计费文档](https://developers.cloudflare.com/durable-objects/platform/pricing/)。
