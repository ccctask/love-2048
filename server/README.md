# 2048 Sock Server

## 本地运行
需要 Lua + `enet` 模块（`lua-enet`）。

```bash
lua server/server_sock.lua 0.0.0.0 22122
```

## Docker 部署
在项目根目录执行：

```bash
docker build -t love2048-server -f server/Dockerfile .
docker run --rm -p 22122:22122/udp love2048-server
```

`sock.lua` 基于 ENet（UDP），所以需要暴露 UDP 端口。
