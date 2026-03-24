local utf8 = require("utf8")

local sockLoadError = nil
local SockClient = nil
local hasSockClient, sockModuleOrErr = pcall(require, "sock_client")
if hasSockClient then
  SockClient = sockModuleOrErr
else
  sockLoadError = tostring(sockModuleOrErr)
end

local GRID_SIZE = 4
local TILE_SIZE = 110
local TILE_GAP = 12
local BOARD_PADDING = 24
local SIDE_PANEL_WIDTH = 360

local DEFAULT_SERVER_HOST = os.getenv("GAME_SERVER_HOST") or "127.0.0.1"
local DEFAULT_SERVER_PORT = tonumber(os.getenv("GAME_SERVER_PORT") or "22122") or 22122

local JELLY_AMPLITUDE_MOVE = 0.48
local JELLY_AMPLITUDE_MERGE = 0.78
local JELLY_AMPLITUDE_SPAWN = 0.34
local JELLY_DURATION_MOVE = 0.18
local JELLY_DURATION_MERGE = 0.26
local JELLY_DURATION_SPAWN = 0.16

local board = {}
local jelly = {}
local particles = {}
local score = 0
local gameOver = false
local won = false

local scene = "login" -- login, lobby, playing
local input = {
  userId = "",
  roomId = "room1",
  serverHost = DEFAULT_SERVER_HOST,
  serverPort = tostring(DEFAULT_SERVER_PORT),
}
local focusField = "userId"
local loginFocusOrder = { "userId", "roomId", "serverHost", "serverPort" }
local statusMessage = "Enter your user ID to start online play"
local errorMessage = ""

local net = nil
local pendingAction = nil -- createRoom / joinRoom
local pendingRoomId = ""
local roomRequestSent = false
local activeServerHost = DEFAULT_SERVER_HOST
local activeServerPort = DEFAULT_SERVER_PORT
local localUserId = ""
local currentRoomId = ""
local currentHostId = ""
local roomState = "lobby"

local playersById = {}
local playerOrder = {}

local palette = {
  bg = { 250 / 255, 248 / 255, 239 / 255 },
  board = { 187 / 255, 173 / 255, 160 / 255 },
  empty = { 205 / 255, 193 / 255, 180 / 255 },
  textDark = { 119 / 255, 110 / 255, 101 / 255 },
  textLight = { 249 / 255, 246 / 255, 242 / 255 },
  title = { 119 / 255, 110 / 255, 101 / 255 },
  panelBg = { 236 / 255, 232 / 255, 222 / 255 },
  panelBorder = { 205 / 255, 198 / 255, 184 / 255 },
  good = { 58 / 255, 136 / 255, 90 / 255 },
  warn = { 167 / 255, 95 / 255, 42 / 255 },
}

local tileColors = {
  [2] = { 238 / 255, 228 / 255, 218 / 255 },
  [4] = { 237 / 255, 224 / 255, 200 / 255 },
  [8] = { 242 / 255, 177 / 255, 121 / 255 },
  [16] = { 245 / 255, 149 / 255, 99 / 255 },
  [32] = { 246 / 255, 124 / 255, 95 / 255 },
  [64] = { 246 / 255, 94 / 255, 59 / 255 },
  [128] = { 237 / 255, 207 / 255, 114 / 255 },
  [256] = { 237 / 255, 204 / 255, 97 / 255 },
  [512] = { 237 / 255, 200 / 255, 80 / 255 },
  [1024] = { 237 / 255, 197 / 255, 63 / 255 },
  [2048] = { 237 / 255, 194 / 255, 46 / 255 },
}

local fonts = {}
local boardX = 0
local boardY = 0
local boardPixelSize = GRID_SIZE * TILE_SIZE + (GRID_SIZE + 1) * TILE_GAP
local panelX = 0

local function loadUiFont(size)
  return love.graphics.newFont(size)
end

local function sanitizeId(raw, maxLen)
  local id = tostring(raw or ""):gsub("[^%w_%-]", "")
  if #id > maxLen then
    id = id:sub(1, maxLen)
  end
  return id
end

local function sanitizeHost(raw, maxLen)
  local host = tostring(raw or ""):gsub("[^%w%._%-%:]", "")
  if #host > maxLen then
    host = host:sub(1, maxLen)
  end
  return host
end

local function sanitizePort(raw, maxLen)
  local port = tostring(raw or ""):gsub("[^%d]", "")
  if #port > maxLen then
    port = port:sub(1, maxLen)
  end
  return port
end

local function createEmptyBoard()
  local newBoard = {}
  for r = 1, GRID_SIZE do
    newBoard[r] = {}
    for c = 1, GRID_SIZE do
      newBoard[r][c] = 0
    end
  end
  return newBoard
end

local function cloneBoard(src)
  local out = {}
  for r = 1, GRID_SIZE do
    out[r] = {}
    for c = 1, GRID_SIZE do
      out[r][c] = src[r][c]
    end
  end
  return out
end

local function boardToCsv(src)
  local values = {}
  for r = 1, GRID_SIZE do
    for c = 1, GRID_SIZE do
      values[#values + 1] = tostring(src[r][c])
    end
  end
  return table.concat(values, ",")
end

local function csvToBoard(raw)
  local values = {}
  for token in tostring(raw or ""):gmatch("([^,]+)") do
    values[#values + 1] = tonumber(token) or 0
  end

  local out = createEmptyBoard()
  local idx = 1
  for r = 1, GRID_SIZE do
    for c = 1, GRID_SIZE do
      out[r][c] = values[idx] or 0
      idx = idx + 1
    end
  end
  return out
end

local function createEffectGrid()
  local grid = {}
  for r = 1, GRID_SIZE do
    grid[r] = {}
    for c = 1, GRID_SIZE do
      grid[r][c] = { t = 0, duration = 0, amp = 0 }
    end
  end
  return grid
end

local function tileColor(value)
  if tileColors[value] then
    return tileColors[value]
  end
  return { 60 / 255, 58 / 255, 50 / 255 }
end

local function tileTextColor(value)
  if value <= 4 then
    return palette.textDark
  end
  return palette.textLight
end

local function cellPosition(r, c)
  local x = boardX + TILE_GAP + (c - 1) * (TILE_SIZE + TILE_GAP)
  local y = boardY + TILE_GAP + (r - 1) * (TILE_SIZE + TILE_GAP)
  return x, y
end

local function cellCenter(r, c)
  local x, y = cellPosition(r, c)
  return x + TILE_SIZE / 2, y + TILE_SIZE / 2
end

local function triggerJelly(r, c, amp, duration)
  local effect = jelly[r][c]
  if effect.t <= 0 or amp >= effect.amp then
    effect.amp = amp
    effect.duration = duration
    effect.t = duration
  end
end

local function getEmptyCells()
  local cells = {}
  for r = 1, GRID_SIZE do
    for c = 1, GRID_SIZE do
      if board[r][c] == 0 then
        cells[#cells + 1] = { r = r, c = c }
      end
    end
  end
  return cells
end

local function addRandomTile()
  local empty = getEmptyCells()
  if #empty == 0 then
    return false, nil, nil, nil
  end

  local picked = empty[love.math.random(#empty)]
  local value = (love.math.random() < 0.9) and 2 or 4
  board[picked.r][picked.c] = value
  return true, picked.r, picked.c, value
end

local function canMove()
  for r = 1, GRID_SIZE do
    for c = 1, GRID_SIZE do
      if board[r][c] == 0 then
        return true
      end
      if c < GRID_SIZE and board[r][c] == board[r][c + 1] then
        return true
      end
      if r < GRID_SIZE and board[r][c] == board[r + 1][c] then
        return true
      end
    end
  end
  return false
end

local function spawnMergeParticles(r, c, value)
  local base = tileColor(value)
  local cx, cy = cellCenter(r, c)

  for _ = 1, 14 do
    local angle = love.math.random() * math.pi * 2
    local speed = love.math.random(130, 320)
    local life = 0.24 + love.math.random() * 0.28
    local size = love.math.random(4, 10)

    local tint = 0.08 + love.math.random() * 0.16
    local particleR = math.min(1, base[1] + tint)
    local particleG = math.min(1, base[2] + tint)
    local particleB = math.min(1, base[3] + tint)

    particles[#particles + 1] = {
      x = cx,
      y = cy,
      vx = math.cos(angle) * speed,
      vy = math.sin(angle) * speed - love.math.random(20, 120),
      life = life,
      maxLife = life,
      size = size,
      rotation = love.math.random() * math.pi * 2,
      spin = (love.math.random() * 2 - 1) * 9,
      r = particleR,
      g = particleG,
      b = particleB,
    }
  end
end

local function updateParticles(dt)
  for i = #particles, 1, -1 do
    local p = particles[i]
    p.life = p.life - dt
    if p.life <= 0 then
      table.remove(particles, i)
    else
      p.vy = p.vy + 420 * dt
      p.x = p.x + p.vx * dt
      p.y = p.y + p.vy * dt
      p.rotation = p.rotation + p.spin * dt
      p.vx = p.vx * (1 - math.min(1, dt * 2.4))
      p.vy = p.vy * (1 - math.min(1, dt * 1.3))
    end
  end
end

local function updateJelly(dt)
  for r = 1, GRID_SIZE do
    for c = 1, GRID_SIZE do
      local effect = jelly[r][c]
      if effect.t > 0 then
        effect.t = math.max(0, effect.t - dt)
      end
    end
  end
end

local function processLine(line)
  local compact = {}
  for i = 1, #line do
    if line[i] ~= 0 then
      compact[#compact + 1] = line[i]
    end
  end

  local merged = {}
  local mergeTargets = {}
  local i = 1
  while i <= #compact do
    if compact[i] == compact[i + 1] then
      local value = compact[i] * 2
      merged[#merged + 1] = value
      mergeTargets[#merged] = true
      score = score + value
      if value == 2048 then
        won = true
      end
      i = i + 2
    else
      merged[#merged + 1] = compact[i]
      i = i + 1
    end
  end

  while #merged < GRID_SIZE do
    merged[#merged + 1] = 0
  end

  local changed = false
  for idx = 1, GRID_SIZE do
    if merged[idx] ~= line[idx] then
      changed = true
      break
    end
  end

  return merged, changed, mergeTargets
end

local function reverseLine(line)
  local out = {}
  for i = 1, #line do
    out[i] = line[#line - i + 1]
  end
  return out
end

local function slideLeft()
  local moved = false
  for r = 1, GRID_SIZE do
    local line = {}
    for c = 1, GRID_SIZE do
      line[c] = board[r][c]
    end

    local merged, changed, mergeTargets = processLine(line)
    if changed then
      moved = true
      for c = 1, GRID_SIZE do
        board[r][c] = merged[c]
      end

      for c = 1, GRID_SIZE do
        local isMerge = mergeTargets[c] == true
        if merged[c] ~= 0 and (line[c] ~= merged[c] or isMerge) then
          triggerJelly(r, c, isMerge and JELLY_AMPLITUDE_MERGE or JELLY_AMPLITUDE_MOVE, isMerge and JELLY_DURATION_MERGE or JELLY_DURATION_MOVE)
        end
        if isMerge then
          spawnMergeParticles(r, c, merged[c])
        end
      end
    end
  end
  return moved
end

local function slideRight()
  local moved = false
  for r = 1, GRID_SIZE do
    local line = {}
    for c = 1, GRID_SIZE do
      line[c] = board[r][c]
    end

    local reversed = reverseLine(line)
    local merged, changed, mergeTargetsReversed = processLine(reversed)
    local final = reverseLine(merged)

    local mergeTargets = {}
    for idx = 1, GRID_SIZE do
      if mergeTargetsReversed[idx] then
        mergeTargets[GRID_SIZE - idx + 1] = true
      end
    end

    if changed then
      moved = true
      for c = 1, GRID_SIZE do
        board[r][c] = final[c]
      end

      for c = 1, GRID_SIZE do
        local isMerge = mergeTargets[c] == true
        if final[c] ~= 0 and (line[c] ~= final[c] or isMerge) then
          triggerJelly(r, c, isMerge and JELLY_AMPLITUDE_MERGE or JELLY_AMPLITUDE_MOVE, isMerge and JELLY_DURATION_MERGE or JELLY_DURATION_MOVE)
        end
        if isMerge then
          spawnMergeParticles(r, c, final[c])
        end
      end
    end
  end
  return moved
end

local function slideUp()
  local moved = false
  for c = 1, GRID_SIZE do
    local line = {}
    for r = 1, GRID_SIZE do
      line[r] = board[r][c]
    end

    local merged, changed, mergeTargets = processLine(line)
    if changed then
      moved = true
      for r = 1, GRID_SIZE do
        board[r][c] = merged[r]
      end

      for r = 1, GRID_SIZE do
        local isMerge = mergeTargets[r] == true
        if merged[r] ~= 0 and (line[r] ~= merged[r] or isMerge) then
          triggerJelly(r, c, isMerge and JELLY_AMPLITUDE_MERGE or JELLY_AMPLITUDE_MOVE, isMerge and JELLY_DURATION_MERGE or JELLY_DURATION_MOVE)
        end
        if isMerge then
          spawnMergeParticles(r, c, merged[r])
        end
      end
    end
  end
  return moved
end

local function slideDown()
  local moved = false
  for c = 1, GRID_SIZE do
    local line = {}
    for r = 1, GRID_SIZE do
      line[r] = board[r][c]
    end

    local reversed = reverseLine(line)
    local merged, changed, mergeTargetsReversed = processLine(reversed)
    local final = reverseLine(merged)

    local mergeTargets = {}
    for idx = 1, GRID_SIZE do
      if mergeTargetsReversed[idx] then
        mergeTargets[GRID_SIZE - idx + 1] = true
      end
    end

    if changed then
      moved = true
      for r = 1, GRID_SIZE do
        board[r][c] = final[r]
      end

      for r = 1, GRID_SIZE do
        local isMerge = mergeTargets[r] == true
        if final[r] ~= 0 and (line[r] ~= final[r] or isMerge) then
          triggerJelly(r, c, isMerge and JELLY_AMPLITUDE_MERGE or JELLY_AMPLITUDE_MOVE, isMerge and JELLY_DURATION_MERGE or JELLY_DURATION_MOVE)
        end
        if isMerge then
          spawnMergeParticles(r, c, final[r])
        end
      end
    end
  end
  return moved
end

local function ensurePlayer(id)
  if id == "" then
    return nil
  end
  if not playersById[id] then
    playersById[id] = {
      id = id,
      ready = false,
      score = 0,
      over = false,
      won = false,
      board = createEmptyBoard(),
    }
  end
  return playersById[id]
end

local function applyRoomPlayers(list)
  local alive = {}
  playerOrder = {}

  for _, item in ipairs(list) do
    local id = tostring(item.id or "")
    if id ~= "" then
      local player = ensurePlayer(id)
      player.ready = item.ready == true
      player.score = tonumber(item.score) or player.score or 0
      player.over = item.over == true
      player.won = item.won == true
      playerOrder[#playerOrder + 1] = id
      alive[id] = true
    end
  end

  for id, _ in pairs(playersById) do
    if not alive[id] then
      playersById[id] = nil
    end
  end
end

local function clearRoomState()
  currentRoomId = ""
  currentHostId = ""
  roomState = "lobby"
  playersById = {}
  playerOrder = {}
end

local function isHost()
  return localUserId ~= "" and currentHostId == localUserId
end

local function meReady()
  local me = playersById[localUserId]
  return me and me.ready == true or false
end

local function sendBoardUpdate()
  local me = ensurePlayer(localUserId)
  if me then
    me.score = score
    me.over = gameOver
    me.won = won
    me.board = cloneBoard(board)
  end

  if net and net:isConnected() and scene == "playing" then
    net:send("boardUpdate", {
      score = score,
      over = gameOver,
      won = won,
      board = boardToCsv(board),
    })
  end
end

local function resetRound()
  board = createEmptyBoard()
  jelly = createEffectGrid()
  particles = {}
  score = 0
  gameOver = false
  won = false

  local ok1, r1, c1 = addRandomTile()
  local ok2, r2, c2 = addRandomTile()
  if ok1 then
    triggerJelly(r1, c1, JELLY_AMPLITUDE_SPAWN, JELLY_DURATION_SPAWN)
  end
  if ok2 then
    triggerJelly(r2, c2, JELLY_AMPLITUDE_SPAWN, JELLY_DURATION_SPAWN)
  end
end

local function leaveToLogin(message)
  if net and net:isConnected() then
    net:send("leaveRoom", {})
    net:disconnect()
  end
  net = nil
  pendingAction = nil
  pendingRoomId = ""
  clearRoomState()
  scene = "login"
  statusMessage = message or "Returned to login"
end

local function handleNetworkEvent(event)
  if event.type == "connect" then
    statusMessage = "Connected. Authorizing..."
    errorMessage = ""

    net:send("identify", { userId = localUserId })

  elseif event.type == "welcome" then
    if event.userId and event.userId ~= "" then
      localUserId = event.userId
      input.userId = event.userId
      ensurePlayer(localUserId)
    end
    if pendingAction and not roomRequestSent then
      if pendingAction == "createRoom" then
        net:send("createRoom", { roomId = pendingRoomId })
        statusMessage = "Creating room..."
      else
        net:send("joinRoom", { roomId = pendingRoomId })
        statusMessage = "Joining room..."
      end
      roomRequestSent = true
    end

  elseif event.type == "roomState" then
    currentRoomId = event.roomId or currentRoomId
    currentHostId = event.hostId or ""
    roomState = event.state or "lobby"
    applyRoomPlayers(event.players or {})

    if scene == "login" then
      scene = (roomState == "playing") and "playing" or "lobby"
    elseif roomState == "playing" then
      scene = "playing"
    else
      scene = "lobby"
    end

    if roomState == "lobby" then
      statusMessage = "Room synced. Ready up and wait for host."
    else
      statusMessage = "Match in progress"
    end
    pendingAction = nil

  elseif event.type == "gameStarted" then
    scene = "playing"
    roomState = "playing"
    resetRound()
    sendBoardUpdate()
    statusMessage = "Match started"

  elseif event.type == "playerBoard" then
    local id = tostring(event.id or "")
    if id ~= "" then
      local player = ensurePlayer(id)
      player.score = tonumber(event.score) or 0
      player.over = event.over == true
      player.won = event.won == true
      player.board = csvToBoard(event.board)
    end

  elseif event.type == "error" then
    errorMessage = event.message or "Server error"
    if pendingAction == "createRoom" and tostring(errorMessage):find("Room already exists", 1, true) and net and net:isConnected() then
      pendingAction = "joinRoom"
      roomRequestSent = true
      net:send("joinRoom", { roomId = pendingRoomId })
      statusMessage = "Room exists. Joining..."
      errorMessage = ""
    end

  elseif event.type == "disconnect" then
    net = nil
    pendingAction = nil
    pendingRoomId = ""
    roomRequestSent = false
    clearRoomState()
    scene = "login"
    statusMessage = "Disconnected"
    errorMessage = event.reason or "Connection closed"
  end
end

local function startNetwork(action)
  if not hasSockClient then
    errorMessage = "sock.lua load failed: " .. tostring(sockLoadError)
    return
  end

  localUserId = sanitizeId(input.userId, 24)
  if localUserId == "" then
    errorMessage = "Please enter user ID (letters/numbers/_/-)"
    return
  end

  pendingRoomId = sanitizeId(input.roomId, 24)
  if pendingRoomId == "" then
    pendingRoomId = "room1"
    input.roomId = pendingRoomId
  end

  local targetHost = sanitizeHost(input.serverHost, 64)
  if targetHost == "" then
    errorMessage = "Please enter server host (IP or domain)"
    return
  end

  local targetPortText = sanitizePort(input.serverPort, 5)
  local targetPort = tonumber(targetPortText)
  if not targetPort or targetPort < 1 or targetPort > 65535 then
    errorMessage = "Please enter valid server port (1-65535)"
    return
  end

  input.serverHost = targetHost
  input.serverPort = tostring(targetPort)
  activeServerHost = targetHost
  activeServerPort = targetPort

  errorMessage = ""
  statusMessage = string.format("Connecting to %s:%d...", activeServerHost, activeServerPort)
  pendingAction = action
  roomRequestSent = false

  if net then
    net:disconnect()
    net = nil
  end

  clearRoomState()
  net = SockClient.new(activeServerHost, activeServerPort)
  net:connect()
end

local function toggleReady()
  if not (net and net:isConnected() and scene == "lobby") then
    return
  end
  net:send("setReady", { ready = not meReady() })
end

local function startGameByHost()
  if not (net and net:isConnected() and scene == "lobby" and isHost()) then
    return
  end
  net:send("startGame", {})
end

local function move(direction)
  if scene ~= "playing" or gameOver then
    return
  end

  local moved = false
  if direction == "left" then
    moved = slideLeft()
  elseif direction == "right" then
    moved = slideRight()
  elseif direction == "up" then
    moved = slideUp()
  elseif direction == "down" then
    moved = slideDown()
  end

  if moved then
    local added, r, c = addRandomTile()
    if added then
      triggerJelly(r, c, JELLY_AMPLITUDE_SPAWN, JELLY_DURATION_SPAWN)
    end
    if not canMove() then
      gameOver = true
    end
    sendBoardUpdate()
  elseif not canMove() then
    gameOver = true
    sendBoardUpdate()
  end
end

function love.load()
  love.window.setTitle("2048 Battle - Love2D + sock.lua")
  love.window.setMode(boardPixelSize + BOARD_PADDING * 3 + SIDE_PANEL_WIDTH, boardPixelSize + 180, {
    resizable = false,
    vsync = true,
  })

  fonts.title = loadUiFont(46)
  fonts.ui = loadUiFont(22)
  fonts.tile = loadUiFont(34)
  fonts.tileSmall = loadUiFont(28)
  fonts.tileTiny = loadUiFont(22)
  fonts.tip = loadUiFont(18)
  fonts.small = loadUiFont(15)
  fonts.mini = loadUiFont(10)

  boardX = BOARD_PADDING
  boardY = 130
  panelX = boardX + boardPixelSize + BOARD_PADDING

  resetRound()

  if not hasSockClient then
    errorMessage = "Networking unavailable. Check enet/sock.lua: " .. tostring(sockLoadError)
  end
end

function love.update(dt)
  updateJelly(dt)
  updateParticles(dt)

  if net then
    net:update()
    local events = net:pollEvents()
    for i = 1, #events do
      handleNetworkEvent(events[i])
    end
  end
end

function love.textinput(t)
  if scene ~= "login" then
    return
  end

  if focusField == "userId" or focusField == "roomId" then
    if t:match("[%w_%-]") then
      input[focusField] = sanitizeId(input[focusField] .. t, 24)
    end
  elseif focusField == "serverHost" then
    if t:match("[%w%._%-%:]") then
      input.serverHost = sanitizeHost(input.serverHost .. t, 64)
    end
  elseif focusField == "serverPort" then
    if t:match("%d") then
      input.serverPort = sanitizePort(input.serverPort .. t, 5)
    end
  end
end

local function backspaceField(name)
  local text = input[name]
  local byteoffset = utf8.offset(text, -1)
  if byteoffset then
    input[name] = text:sub(1, byteoffset - 1)
  end
end

function love.keypressed(key)
  if scene == "login" then
    if key == "tab" then
      local found = false
      for idx, name in ipairs(loginFocusOrder) do
        if name == focusField then
          focusField = loginFocusOrder[(idx % #loginFocusOrder) + 1]
          found = true
          break
        end
      end
      if not found then
        focusField = loginFocusOrder[1]
      end
    elseif key == "backspace" then
      backspaceField(focusField)
    elseif key == "return" or key == "kpenter" or key == "j" then
      startNetwork("joinRoom")
    elseif key == "c" then
      startNetwork("createRoom")
    end
    return
  end

  if key == "q" then
    leaveToLogin("You left the room")
    return
  end

  if scene == "lobby" then
    if key == "r" then
      toggleReady()
    elseif (key == "return" or key == "kpenter") and isHost() then
      startGameByHost()
    end
    return
  end

  if key == "left" or key == "a" then
    move("left")
  elseif key == "right" or key == "d" then
    move("right")
  elseif key == "up" or key == "w" then
    move("up")
  elseif key == "down" or key == "s" then
    move("down")
  end
end

local function drawCenteredText(text, font, x, y, w, h, color)
  love.graphics.setFont(font)
  love.graphics.setColor(color)
  local textY = y + (h - font:getHeight()) / 2
  love.graphics.printf(text, x, textY, w, "center")
end

local function fontForTile(value)
  if value >= 10000 then
    return fonts.tileTiny
  elseif value >= 1000 then
    return fonts.tileSmall
  end
  return fonts.tile
end

local function drawParticles()
  for i = 1, #particles do
    local p = particles[i]
    local alpha = math.min(1, p.life / p.maxLife * 1.25)
    love.graphics.setColor(p.r, p.g, p.b, alpha)
    love.graphics.push()
    love.graphics.translate(p.x, p.y)
    love.graphics.rotate(p.rotation)
    love.graphics.rectangle("fill", -p.size * 0.5, -p.size * 0.22, p.size, p.size * 0.44, 1, 1)
    love.graphics.pop()
  end
end

local function drawTile(r, c, value)
  local x, y = cellPosition(r, c)

  if value == 0 then
    love.graphics.setColor(palette.empty)
    love.graphics.rectangle("fill", x, y, TILE_SIZE, TILE_SIZE, 6, 6)
    return
  end

  local effect = jelly[r][c]
  local tx = x + TILE_SIZE / 2
  local ty = y + TILE_SIZE / 2
  local sx = 1
  local sy = 1
  local rotation = 0

  if effect.t > 0 then
    local progress = (effect.duration - effect.t) / effect.duration
    local decay = (effect.t / effect.duration) ^ 1.35
    local wobble = math.sin(progress * 16) * effect.amp * decay
    local jitter = math.sin(progress * 23 + 0.4) * effect.amp * decay

    tx = tx + jitter * 1.0
    ty = ty + math.cos(progress * 18) * effect.amp * decay * 0.7
    sx = sx + wobble * 0.045
    sy = sy - wobble * 0.035
    rotation = math.sin(progress * 14) * effect.amp * decay * 0.01
  end

  love.graphics.push()
  love.graphics.translate(tx, ty)
  love.graphics.rotate(rotation)
  love.graphics.scale(sx, sy)

  love.graphics.setColor(tileColor(value))
  love.graphics.rectangle("fill", -TILE_SIZE / 2, -TILE_SIZE / 2, TILE_SIZE, TILE_SIZE, 6, 6)

  local font = fontForTile(value)
  local text = tostring(value)
  local textWidth = font:getWidth(text)
  local textHeight = font:getHeight()
  love.graphics.setFont(font)
  love.graphics.setColor(tileTextColor(value))
  love.graphics.print(text, -textWidth / 2, -textHeight / 2)
  love.graphics.pop()
end

local function drawPanelContainer()
  local x = panelX
  local y = 20
  local w = SIDE_PANEL_WIDTH
  local h = boardPixelSize + 110

  love.graphics.setColor(palette.panelBg)
  love.graphics.rectangle("fill", x, y, w, h, 10, 10)
  love.graphics.setColor(palette.panelBorder)
  love.graphics.setLineWidth(2)
  love.graphics.rectangle("line", x, y, w, h, 10, 10)

  return x, y, w, h
end

local function drawInputField(label, value, focused, x, y, w)
  love.graphics.setFont(fonts.small)
  love.graphics.setColor(palette.textDark)
  love.graphics.print(label, x, y)

  local boxY = y + 20
  love.graphics.setColor(focused and { 0.93, 0.87, 0.72 } or { 1, 1, 1 })
  love.graphics.rectangle("fill", x, boxY, w, 34, 6, 6)
  love.graphics.setColor(palette.panelBorder)
  love.graphics.rectangle("line", x, boxY, w, 34, 6, 6)

  love.graphics.setFont(fonts.ui)
  love.graphics.setColor(palette.textDark)
  love.graphics.print(value ~= "" and value or "_", x + 10, boxY + 4)
end

local function drawStatusLines(x, y, w)
  if statusMessage ~= "" then
    love.graphics.setFont(fonts.small)
    love.graphics.setColor(palette.textDark)
    love.graphics.printf(statusMessage, x, y, w, "left")
    y = y + 24
  end

  if errorMessage ~= "" then
    love.graphics.setFont(fonts.small)
    love.graphics.setColor(palette.warn)
    love.graphics.printf(errorMessage, x, y, w, "left")
  end
end

local function drawLoginPanel(x, y, w)
  love.graphics.setColor(palette.title)
  love.graphics.setFont(fonts.ui)
  love.graphics.print("Online Lobby", x + 16, y + 14)

  love.graphics.setFont(fonts.small)
  love.graphics.setColor(palette.textDark)
  love.graphics.print("Target server", x + 16, y + 50)

  drawInputField("User ID", input.userId, focusField == "userId", x + 16, y + 78, w - 32)
  drawInputField("Room ID", input.roomId, focusField == "roomId", x + 16, y + 146, w - 32)
  drawInputField("Server Host", input.serverHost, focusField == "serverHost", x + 16, y + 214, w - 32)
  drawInputField("Server Port", input.serverPort, focusField == "serverPort", x + 16, y + 282, w - 32)

  love.graphics.setFont(fonts.small)
  love.graphics.setColor(palette.textDark)
  love.graphics.printf("Tab switch field\nJ/Enter join room\nC create room", x + 16, y + 356, w - 32, "left")

  drawStatusLines(x + 16, y + 430, w - 32)
end

local function drawLobbyPanel(x, y, w)
  love.graphics.setColor(palette.title)
  love.graphics.setFont(fonts.ui)
  love.graphics.print("Room: " .. (currentRoomId ~= "" and currentRoomId or "-"), x + 16, y + 14)

  love.graphics.setColor(palette.textDark)
  love.graphics.setFont(fonts.small)
  love.graphics.print("User: " .. localUserId, x + 16, y + 48)
  love.graphics.print("Host: " .. (currentHostId ~= "" and currentHostId or "-"), x + 16, y + 68)

  local connState = net and net:getState() or "disconnected"
  love.graphics.print("Connection: " .. connState, x + 16, y + 88)

  love.graphics.setFont(fonts.small)
  love.graphics.setColor(palette.textDark)
  love.graphics.print("Players", x + 16, y + 122)

  local lineY = y + 146
  for _, id in ipairs(playerOrder) do
    local p = playersById[id]
    if p then
      local flag = p.ready and "Ready" or "Not ready"
      local hostMark = (id == currentHostId) and " [Host]" or ""
      love.graphics.setColor(p.ready and palette.good or palette.warn)
      love.graphics.printf(id .. hostMark .. " - " .. flag, x + 16, lineY, w - 32, "left")
      lineY = lineY + 22
    end
  end

  love.graphics.setColor(palette.textDark)
  love.graphics.printf("R ready/unready\nQ leave room\nHost: Enter to start", x + 16, y + 320, w - 32, "left")

  drawStatusLines(x + 16, y + 400, w - 32)
end

local function drawMiniBoard(boardData, x, y, size)
  local gap = 2
  local cell = (size - gap * 5) / 4

  love.graphics.setColor(palette.board)
  love.graphics.rectangle("fill", x, y, size, size, 5, 5)

  for r = 1, GRID_SIZE do
    for c = 1, GRID_SIZE do
      local value = boardData[r][c]
      local cx = x + gap + (c - 1) * (cell + gap)
      local cy = y + gap + (r - 1) * (cell + gap)

      if value == 0 then
        love.graphics.setColor(palette.empty)
      else
        love.graphics.setColor(tileColor(value))
      end
      love.graphics.rectangle("fill", cx, cy, cell, cell, 2, 2)

      if value ~= 0 then
        love.graphics.setFont(fonts.mini)
        love.graphics.setColor(tileTextColor(value))
        love.graphics.printf(tostring(value), cx, cy + (cell - fonts.mini:getHeight()) / 2, cell, "center")
      end
    end
  end
end

local function drawPlayingPanel(x, y, w)
  love.graphics.setColor(palette.title)
  love.graphics.setFont(fonts.ui)
  love.graphics.print("In Match - " .. currentRoomId, x + 16, y + 14)

  love.graphics.setColor(palette.textDark)
  love.graphics.setFont(fonts.small)
  love.graphics.print("You: " .. localUserId .. "   Score: " .. score, x + 16, y + 46)
  love.graphics.print("Q leave room", x + 16, y + 66)

  love.graphics.setColor(palette.textDark)
  love.graphics.print("Player Status", x + 16, y + 98)

  local listY = y + 120
  for _, id in ipairs(playerOrder) do
    local p = playersById[id]
    if p then
      local mark = (id == localUserId) and "(You)" or ""
      local over = p.over and " | Over" or ""
      local win = p.won and " | Reached 2048" or ""
      love.graphics.setColor(p.ready and palette.good or palette.textDark)
      love.graphics.printf(string.format("%s %s  Score:%d%s%s", id, mark, p.score or 0, over, win), x + 16, listY, w - 32, "left")
      listY = listY + 20
    end
  end

  love.graphics.setColor(palette.title)
  love.graphics.setFont(fonts.small)
  love.graphics.print("Other Boards", x + 16, listY + 10)

  local cardY = listY + 34
  local shown = 0
  for _, id in ipairs(playerOrder) do
    if id ~= localUserId then
      local p = playersById[id]
      if p then
        shown = shown + 1
        local cardX = x + 16
        local cardW = w - 32
        local cardH = 120

        love.graphics.setColor({ 1, 1, 1, 0.65 })
        love.graphics.rectangle("fill", cardX, cardY, cardW, cardH, 6, 6)
        love.graphics.setColor(palette.panelBorder)
        love.graphics.rectangle("line", cardX, cardY, cardW, cardH, 6, 6)

        love.graphics.setColor(palette.textDark)
        love.graphics.setFont(fonts.small)
        love.graphics.print(id .. "  Score:" .. (p.score or 0), cardX + 8, cardY + 8)

        drawMiniBoard(p.board or createEmptyBoard(), cardX + cardW - 106, cardY + 8, 94)

        cardY = cardY + cardH + 10
      end
    end
  end

  if shown == 0 then
    love.graphics.setColor(palette.textDark)
    love.graphics.setFont(fonts.small)
    love.graphics.print("No other players", x + 16, cardY)
  end

  drawStatusLines(x + 16, y + boardPixelSize + 50, w - 32)
end

function love.draw()
  love.graphics.clear(palette.bg)

  love.graphics.setColor(palette.title)
  love.graphics.setFont(fonts.title)
  love.graphics.print("2048", BOARD_PADDING, 20)

  love.graphics.setColor(palette.title)
  love.graphics.setFont(fonts.ui)
  love.graphics.printf("Score: " .. score, BOARD_PADDING, 78, boardPixelSize, "right")

  love.graphics.setColor(palette.title)
  love.graphics.setFont(fonts.tip)
  if scene == "playing" then
    love.graphics.printf("Arrow Keys / WASD to move", BOARD_PADDING, 105, boardPixelSize, "left")
  elseif scene == "lobby" then
    love.graphics.printf("In lobby, waiting for start", BOARD_PADDING, 105, boardPixelSize, "left")
  else
    love.graphics.printf("Login to play online", BOARD_PADDING, 105, boardPixelSize, "left")
  end

  love.graphics.setColor(palette.board)
  love.graphics.rectangle("fill", boardX, boardY, boardPixelSize, boardPixelSize, 8, 8)

  for r = 1, GRID_SIZE do
    for c = 1, GRID_SIZE do
      drawTile(r, c, board[r][c])
    end
  end

  drawParticles()

  local px, py, pw = drawPanelContainer()
  if scene == "login" then
    drawLoginPanel(px, py, pw)
  elseif scene == "lobby" then
    drawLobbyPanel(px, py, pw)
  else
    drawPlayingPanel(px, py, pw)
  end

  if scene == "playing" and (won or gameOver) then
    love.graphics.setColor(0, 0, 0, 0.35)
    love.graphics.rectangle("fill", boardX, boardY, boardPixelSize, boardPixelSize, 8, 8)

    local message = won and "You reached 2048!" or "Your board is over"
    drawCenteredText(message, fonts.ui, boardX, boardY + boardPixelSize / 2 - 30, boardPixelSize, 30, palette.textLight)
    drawCenteredText("Keep watching or press Q to leave", fonts.tip, boardX, boardY + boardPixelSize / 2 + 8, boardPixelSize, 24, palette.textLight)
  end
end
