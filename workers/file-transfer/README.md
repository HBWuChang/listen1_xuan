# Listen1 跨设备传输

Flutter 通过同一 Supabase 账号的私有频道 `l1ft:v2:<uid>` 发现设备并发送请求。
频道上的设备都可以看到文件名、大小、设备名称和临时公钥。客户端收到同意后才连接
`wss://l1ft.040905.xyz/v2`。账号内设备及 Supabase 信令服务是信任边界。
自动接收会允许同一账号的其他设备写入剪贴板或下载目录，请按设备分别开启。

## 配置

从仓库根目录运行以下命令。先核对目标 Supabase 项目、Worker 的 Auth URL 与自定义域名。
SQL 只配置 Realtime 权限，重复执行会重建同名策略。已由迁移工具应用时无需重复执行。

```sh
supabase db query --linked --project-ref jtvxrwybwvgpqobyhaoy --file supabase/migrations/20261225000200_device_transfer_v2.sql
npm ci --prefix workers/supabase-proxy
cd workers/file-transfer
../supabase-proxy/node_modules/.bin/wrangler deploy
curl -fsS https://l1ft.040905.xyz/health
```

Worker 从请求头读取用户访问令牌和公开的项目 API key，调用固定的 Supabase Auth
地址验证用户。无需设置 service role 或 Cloudflare 管理令牌。请勿记录请求头。
每个用户一个 Durable Object，最多 128 条并发 WebSocket 连接。每条通道通过 X-Lane 区分，一发一收。
约两小时后清理会话。客户端使用 X25519、HKDF 和 ChaCha20-Poly1305。
每次传输生成新密钥。分块按全局序号独立认证，确认消息使用独立的 nonce 空间。
双方均需使用 v2。文件和图片默认 16 路，可设置 1 到 64 路，仅由发送端设置，实际并发不超过分块数，文本单路。
每块 256 KiB，常规窗口每路 4 块，全局最多 64 个未确认分块。每个写入确认释放一个位置。
断线立即尝试转移，尾部等待 2、4、6 秒后优先换路补发相同密文，最多补发 3 次。
接收端按偏移写入临时文件，去重后整批发布，最后通过可用通道回传提交确认。

## 额度口径

`GET /quota` 需要同样的身份验证。这个普通 HTTP 查询不会加入文件传输房间。
使用单独的计数对象按 UTC 日期汇总，仅保存当天的计数和累计时间。
每日基准为 100,000 次请求及 13,000 GB·s。传入消息每 20 条折算一次，
计入握手、告警和计数调用。中转连接定期和结束时批量上报。
运行时长按账号内发送端连接重叠时间去重后的秒数乘以 0.125 估算。客户端缓存 60 秒。

休眠、重叠连接、上报延迟、跨日、其他应用的用量以及查询和写入限制均可能影响估算。
进度环显示两项剩余比例中的较小值。计数失败时不阻止传输。
如更换套餐，应同步更新 Worker 基准、重置周期和客户端说明。
参考 [Durable Objects 计费文档](https://developers.cloudflare.com/durable-objects/platform/pricing/)。
