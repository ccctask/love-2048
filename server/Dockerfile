FROM alpine:3.20

RUN apk add --no-cache \
    lua5.1 \
    lua5.1-dev \
    luarocks \
    gcc \
    musl-dev \
    make \
    enet-dev

RUN if command -v luarocks >/dev/null 2>&1; then \
      luarocks --lua-version=5.1 install enet; \
    elif command -v luarocks-5.1 >/dev/null 2>&1; then \
      luarocks-5.1 --lua-version=5.1 install enet; \
    elif command -v luarocks-5.4 >/dev/null 2>&1; then \
      luarocks-5.4 --lua-version=5.1 install enet; \
    else \
      echo "luarocks executable not found"; \
      ls -la /usr/bin | grep luarocks || true; \
      exit 1; \
    fi

WORKDIR /app
COPY vendor /app/vendor
COPY server/server_sock.lua /app/server/server_sock.lua

EXPOSE 22122/udp

CMD ["lua5.1", "/app/server/server_sock.lua", "0.0.0.0", "22122"]
