# 肥鱼伴侣 · DSH 电脑桥接

把手机上的大肥鱼接到电脑上的 **DeepSeek Harness（dsh）**，让她帮你在电脑上查资料、写文件、跑命令。

## 一、第一次使用

1. **安装 Node.js 22.19 或更新版本**（https://nodejs.org ，装 LTS 即可；23.x 不行）。
2. 把整个 `dsh-bridge` 文件夹拷到电脑上，比如 `D:\qiyu\dsh-bridge\`。
3. **以管理员身份**双击 `allow-firewall.bat` 一次（放行 3210 端口，仅家庭/专用网络）。
4. 双击 `start-dsh-bridge.bat`。
   - 没装 dsh 会自动执行 `npm i -g @deepseek-ai/dsh`。
   - 第一次启动会生成 `config.json` 和一个随机**连接令牌**。
5. 窗口会显示：
   ```
   电脑地址：http://192.168.1.10:3210
   连接令牌：xxxxxxxxxxxxxxxx
   ```
6. 手机打开 App →「设置 → 电脑桥接 · DSH」，填地址和令牌，点「测试连接」看到绿色 ✓ 就好了。
7. 打开「DSH 模式」后，聊天会交给电脑上的 DSH 执行。

> 第一次使用前，先在电脑上运行一次 `dsh web` 配好 DeepSeek API Key 和模型，确认 DSH 本身能跑。

## 二、config.json

| 字段 | 默认 | 说明 |
|---|---|---|
| `port` | 3210 | 监听端口 |
| `token` | 随机 | 连接令牌，删掉会重新生成 |
| `dshCommand` | `dsh` | 也可以写 `npx @deepseek-ai/dsh` 或 dsh.cmd 的完整路径 |
| `profile` | `headless` | 一次性执行任务的 profile |
| `workdir` | `~/dsh-workspace` | DSH 的工作目录，文件会写在这里 |
| `permissionMode` | 空 | 例如 `workspace-write`，见 `dsh headless --help` |
| `approvalPolicy` | `never` | 手机上没法点“允许”，所以默认不询问 |
| `addDirs` | `[]` | 额外允许访问的目录（绝对路径） |
| `jsonEvents` | false | true 时使用 `--json`，手机上能看到“调用工具”等进度 |
| `taskTimeoutMinutes` | 20 | 单个任务最长时间 |

改完重启 `start-dsh-bridge.bat` 生效。

## 三、接口

```
GET  http://电脑IP:3210/v1/health      Header: X-Bridge-Token: 你的token
POST http://电脑IP:3210/v1/chat        Header: X-Bridge-Token: 你的token
     Body: {"message":"帮我整理桌面上的 PDF","sessionId":"session-…（可选，续接上次）"}
     返回: text/event-stream
       data: {"type":"status","text":"DSH 已接到任务…"}
       data: {"type":"delta","text":"……"}
       data: {"type":"session","id":"session-…"}
       data: {"type":"done","text":"最终回复","sessionId":"session-…","seconds":12}
       data: {"type":"error","message":"……"}
       data: [DONE]
POST http://电脑IP:3210/v1/stop        停止正在执行的任务
```

- 同一时间只执行一个任务；手机断开连接（点停止、关 App）会自动结束电脑上的任务。
- 任务文字通过 stdin 传给 `dsh --profile headless -`，不会拼进命令行。
- 令牌连续输错 5 次，该 IP 锁 1 分钟。

## 四、安全

**权限很大**：知道地址和令牌的人可以让 DSH 在这台电脑上读写文件、执行命令。

- 只在自己家的可信 Wi-Fi 使用，不要做端口映射到公网。
- 令牌要保密；泄露了就删掉 `config.json` 里的 `token` 重启，生成新的。
- 不用时关掉桥接窗口。
- 建议在 `config.json` 里把 `workdir` 设成专用文件夹，并用 `permissionMode` 限制范围。

## 五、常见问题

- **测试连接超时**：手机和电脑不在同一 Wi-Fi；防火墙没放行（运行 `allow-firewall.bat`）；路由器开了 AP 隔离。iPhone 第一次访问局域网会弹「本地网络」权限，要点允许（之后可在 iPhone 设置 → 隐私 → 本地网络 里打开）。
- **找不到 dsh**：在新开的命令行运行 `dsh --version`；npm 全局目录不在 PATH 时，把 `dshCommand` 改成完整路径，或改成 `npx @deepseek-ai/dsh`。
- **dsh 报错**：见 https://dshdocs.com 的错误列表；先在电脑上用 `dsh headless "你好"` 确认能跑通。
