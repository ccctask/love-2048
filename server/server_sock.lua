local scriptPath = debug.getinfo(1, "S").source:sub(2)
local root = scriptPath:match("(.+)/server/[^/]+%.lua$") or "."

package.path = table.concat({
  package.path,
  root .. "/vendor/?.lua",
  root .. "/?.lua",
  root .. "/?/init.lua",
}, ";")

local sock = require("sock")
local binser = require("binser")

local host = arg[1] or "0.0.0.0"
local port = tonumber(arg[2]) or 22122

local server = sock.newServer(host, port)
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

server:setSerialization(serializePacket, deserializePacket)
server:setMessageTimeout(20)

local rooms = {}
local stateByClient = {}
local onlineIds = {}

local function sanitize(raw, maxLen)
  local id = tostring(raw or ""):gsub("[^%w_%-]", "")
  if #id > maxLen then
    id = id:sub(1, maxLen)
  end
  return id
end

local function emptyBoardString()
  return "0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0"
end

local function removeFromArray(arr, value)
  for i = #arr, 1, -1 do
    if arr[i] == value then
      table.remove(arr, i)
      return
    end
  end
end

local function roomPayload(room)
  local players = {}
  for _, id in ipairs(room.order) do
    local p = room.players[id]
    if p then
      players[#players + 1] = {
        id = p.id,
        ready = p.ready,
        score = p.score,
        over = p.over,
        won = p.won,
      }
    end
  end
  return {
    roomId = room.id,
    hostId = room.hostId or "",
    state = room.state,
    players = players,
  }
end

local function broadcastRoom(room)
  if not room then
    return
  end

  local payload = roomPayload(room)
  for _, id in ipairs(room.order) do
    local p = room.players[id]
    if p and p.client then
      p.client:send("roomState", payload)
    end
  end
end

local function leaveRoom(client)
  local state = stateByClient[client]
  if not state or not state.roomId then
    return
  end

  local room = rooms[state.roomId]
  if not room then
    state.roomId = nil
    state.ready = false
    return
  end

  room.players[state.userId] = nil
  removeFromArray(room.order, state.userId)

  state.roomId = nil
  state.ready = false

  if room.hostId == state.userId then
    room.hostId = room.order[1]
  end

  if #room.order == 0 then
    rooms[room.id] = nil
  else
    broadcastRoom(room)
  end
end

local function ensureAuthed(client)
  local state = stateByClient[client]
  if not state or not state.userId then
    client:send("serverError", { message = "Please set user ID first" })
    return false
  end
  return true
end

local function getOrCreateRoom(roomId)
  local room = rooms[roomId]
  if room then
    return room
  end

  room = {
    id = roomId,
    hostId = nil,
    state = "lobby",
    players = {},
    order = {},
  }
  rooms[roomId] = room
  return room
end

local function joinRoom(client, roomId)
  if not ensureAuthed(client) then
    return
  end

  local state = stateByClient[client]
  roomId = sanitize(roomId, 24)
  if roomId == "" then
    client:send("serverError", { message = "Invalid room ID" })
    return
  end

  local room = rooms[roomId]
  if not room then
    room = getOrCreateRoom(roomId)
  end

  leaveRoom(client)

  state.roomId = room.id
  state.ready = false

  room.players[state.userId] = {
    id = state.userId,
    client = client,
    ready = false,
    score = 0,
    over = false,
    won = false,
    board = emptyBoardString(),
  }
  room.order[#room.order + 1] = state.userId

  if not room.hostId then
    room.hostId = state.userId
  end

  client:send("welcome", { userId = state.userId })
  broadcastRoom(room)
end

local function allPlayersReady(room)
  if #room.order < 2 then
    return false
  end
  for _, id in ipairs(room.order) do
    local p = room.players[id]
    if not p or not p.ready then
      return false
    end
  end
  return true
end

server:on("connect", function(_, client)
  stateByClient[client] = {
    userId = nil,
    roomId = nil,
    ready = false,
  }
end)

server:on("disconnect", function(_, client)
  local state = stateByClient[client]
  if state then
    leaveRoom(client)
    if state.userId and onlineIds[state.userId] == client then
      onlineIds[state.userId] = nil
    end
  end
  stateByClient[client] = nil
end)

server:on("identify", function(data, client)
  local userId = sanitize(data and data.userId or "", 24)
  if userId == "" then
    client:send("serverError", { message = "Invalid user ID" })
    return
  end

  local existing = onlineIds[userId]
  if existing and existing ~= client then
    -- Session takeover: kick stale/old connection for the same user ID.
    local oldState = stateByClient[existing]
    if oldState then
      leaveRoom(existing)
      stateByClient[existing] = nil
    end
    onlineIds[userId] = nil
    pcall(function()
      existing:disconnect(0)
    end)
  end

  local state = stateByClient[client]
  if not state then
    return
  end

  if state.userId and onlineIds[state.userId] == client then
    onlineIds[state.userId] = nil
  end

  state.userId = userId
  onlineIds[userId] = client
  client:send("welcome", { userId = userId })
end)

server:on("createRoom", function(data, client)
  joinRoom(client, data and data.roomId or "")
end)

server:on("joinRoom", function(data, client)
  joinRoom(client, data and data.roomId or "")
end)

server:on("setReady", function(data, client)
  if not ensureAuthed(client) then
    return
  end

  local state = stateByClient[client]
  local room = rooms[state.roomId or ""]
  if not room then
    client:send("serverError", { message = "Join a room first" })
    return
  end

  if room.state ~= "lobby" then
    client:send("serverError", { message = "Game already started" })
    return
  end

  local player = room.players[state.userId]
  if not player then
    return
  end

  player.ready = data and data.ready == true
  state.ready = player.ready
  broadcastRoom(room)
end)

server:on("startGame", function(_, client)
  if not ensureAuthed(client) then
    return
  end

  local state = stateByClient[client]
  local room = rooms[state.roomId or ""]
  if not room then
    client:send("serverError", { message = "Join a room first" })
    return
  end

  if room.hostId ~= state.userId then
    client:send("serverError", { message = "Only host can start" })
    return
  end

  if room.state ~= "lobby" then
    client:send("serverError", { message = "Game already in progress" })
    return
  end

  if not allPlayersReady(room) then
    client:send("serverError", { message = "Need at least 2 players and everyone ready" })
    return
  end

  room.state = "playing"
  for _, id in ipairs(room.order) do
    local p = room.players[id]
    if p then
      p.ready = false
      p.score = 0
      p.over = false
      p.won = false
      p.board = emptyBoardString()
      p.client:send("gameStarted", { roomId = room.id })
    end
  end

  broadcastRoom(room)
end)

server:on("boardUpdate", function(data, client)
  if not ensureAuthed(client) then
    return
  end

  local state = stateByClient[client]
  local room = rooms[state.roomId or ""]
  if not room or room.state ~= "playing" then
    return
  end

  local player = room.players[state.userId]
  if not player then
    return
  end

  player.score = tonumber(data and data.score or 0) or 0
  player.over = data and data.over == true or false
  player.won = data and data.won == true or false
  player.board = tostring(data and data.board or emptyBoardString())

  local packet = {
    id = player.id,
    score = player.score,
    over = player.over,
    won = player.won,
    board = player.board,
  }

  for _, id in ipairs(room.order) do
    local p = room.players[id]
    if p and p.client then
      p.client:send("playerBoard", packet)
    end
  end
end)

server:on("leaveRoom", function(_, client)
  leaveRoom(client)
end)

print(string.format("[sock-2048] server listening on %s:%d", host, port))
while true do
  server:update()
end
