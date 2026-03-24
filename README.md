# Love2D 2048 联机对战（sock.lua）

## 功能
- 输入用户ID与房间ID即可创建/加入房间
- 房间内支持多人加入/退出
- 准备机制：玩家按 `R` 准备，房主按 `Enter` 开始
- 对战中实时同步玩家分数、状态与棋盘快照
- 主棋盘保留果冻抖动与合成碎屑效果
- 右侧小面板显示其他玩家棋盘（小尺寸）

## 依赖
- Love2D 11.x+
- 服务端运行环境：Lua + `lua-enet`
- 客户端与服务端均使用项目内置 `vendor/sock.lua` 与 `vendor/bitser.lua`

## 启动服务端
在项目根目录执行：

```bash
lua server/server_sock.lua 0.0.0.0 22122
```

默认监听端口为 `22122`。

## 启动客户端
在项目根目录执行：

```bash
/Applications/love.app/Contents/MacOS/love .
```

如果服务端不在本机，可先设置环境变量：

```bash
export GAME_SERVER_HOST=你的服务端IP
export GAME_SERVER_PORT=22122
/Applications/love.app/Contents/MacOS/love .
```

服务端独立部署细节见 [server/README.md](server/README.md)。

## 客户端操作
- 登录页：
  - `Tab` 切换输入框
  - `J` / `Enter` 加入房间
  - `C` 创建房间
- 房间大厅：
  - `R` 准备/取消准备
  - `Enter`（仅房主）开始游戏
  - `Q` 退出房间
- 对战中：
  - 方向键 / `WASD` 移动
  - `Q` 退出房间

## 中文乱码（方块字）修复
客户端会自动尝试加载系统中文字体（macOS 上如 `PingFang`）。
如果仍有方块字，请放置字体文件到：

```text
assets/fonts/NotoSansSC-Regular.ttf
```

## 协议（事件名）
客户端 -> 服务端：
- `identify`
- `createRoom`
- `joinRoom`
- `setReady`
- `startGame`
- `boardUpdate`
- `leaveRoom`

服务端 -> 客户端：
- `welcome`
- `serverError`
- `roomState`
- `gameStarted`
- `playerBoard`
# love-2048
