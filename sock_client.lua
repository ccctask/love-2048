local sock = require("vendor.sock")
local binser = require("vendor.binser")

local SockClient = {}
SockClient.__index = SockClient

function SockClient.new(host, port)
  local raw = sock.newClient(host, port)
  local function serializePacket(message)
    return binser.s(message)
  end

  local function deserializePacket(payload)
    local values, len = binser.d(payload)
    if len and len >= 1 then
      return values[1]
    end
    return nil
  end

  raw:setSerialization(serializePacket, deserializePacket)
  local self = setmetatable({
    client = raw,
    events = {},
  }, SockClient)

  raw:on("connect", function()
    self.events[#self.events + 1] = { type = "connect" }
  end)

  raw:on("disconnect", function(data)
    self.events[#self.events + 1] = { type = "disconnect", reason = tostring(data or "closed") }
  end)

  raw:on("welcome", function(data)
    self.events[#self.events + 1] = { type = "welcome", userId = data and data.userId or "" }
  end)

  raw:on("serverError", function(data)
    self.events[#self.events + 1] = { type = "error", message = data and data.message or "server error" }
  end)

  raw:on("roomState", function(data)
    self.events[#self.events + 1] = {
      type = "roomState",
      roomId = data and data.roomId or "",
      hostId = data and data.hostId or "",
      state = data and data.state or "lobby",
      players = data and data.players or {},
    }
  end)

  raw:on("gameStarted", function(data)
    self.events[#self.events + 1] = { type = "gameStarted", roomId = data and data.roomId or "" }
  end)

  raw:on("playerBoard", function(data)
    self.events[#self.events + 1] = {
      type = "playerBoard",
      id = data and data.id or "",
      score = data and data.score or 0,
      over = data and data.over or false,
      won = data and data.won or false,
      board = data and data.board or "",
    }
  end)

  return self
end

function SockClient:connect()
  self.client:connect()
end

function SockClient:disconnect()
  self.client:disconnect()
end

function SockClient:update()
  self.client:update()
end

function SockClient:getState()
  return self.client:getState()
end

function SockClient:isConnected()
  return self:getState() == "connected"
end

function SockClient:send(eventName, payload)
  if not self.client then
    return false
  end
  self.client:send(eventName, payload)
  return true
end

function SockClient:pollEvents()
  local out = self.events
  self.events = {}
  return out
end

return SockClient
