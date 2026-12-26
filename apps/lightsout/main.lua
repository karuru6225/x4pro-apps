-- ライツアウト。押したマスと上下左右の白黒が入れ替わる。全部白にすればクリア。
local N = 5
local CELL = 80
local LEFT = (x4.W - N * CELL) // 2
local TOP = 140
local BUTTON = { x = 40, y = 660, w = 400, h = 72 }

local cells, moves, solved

local function flip(col, row)
  for _, d in ipairs({ { 0, 0 }, { 1, 0 }, { -1, 0 }, { 0, 1 }, { 0, -1 } }) do
    local c, r = col + d[1], row + d[2]
    if c >= 0 and c < N and r >= 0 and r < N then
      cells[r * N + c] = not cells[r * N + c]
    end
  end
end

local function isClear()
  for i = 0, N * N - 1 do
    if cells[i] then return false end
  end
  return true
end

-- 全部白の状態から押して作るので、必ず解ける
local function newGame()
  repeat
    cells = {}
    for i = 0, N * N - 1 do cells[i] = false end
    for i = 0, N * N - 1 do
      if math.random(2) == 1 then flip(i % N, i // N) end
    end
  until not isClear()
  moves, solved = 0, false
end

function start(saved)
  if saved then
    cells, moves = saved.cells, saved.moves
    solved = isClear()
  else
    newGame()
  end
end

function save()
  return { cells = cells, moves = moves }
end

function tap(x, y)
  local b = BUTTON
  if x >= b.x and x < b.x + b.w and y >= b.y and y < b.y + b.h then
    newGame()
    return
  end
  local col, row = (x - LEFT) // CELL, (y - TOP) // CELL
  if solved or col < 0 or col >= N or row < 0 or row >= N then return end
  flip(col, row)
  moves = moves + 1
  solved = isClear()
end

function draw()
  x4.text(LEFT, 56, "ライツアウト")
  local count = moves .. "手"
  x4.text(LEFT + N * CELL - x4.textWidth(count), 56, count)

  for i = 0, N * N - 1 do
    local x, y = LEFT + i % N * CELL, TOP + i // N * CELL
    x4.frame(x + 3, y + 3, CELL - 6, CELL - 6, 2)
    if cells[i] then x4.fill(x + 3, y + 3, CELL - 6, CELL - 6) end
  end

  x4.textCenter(0, 560, x4.W, 60, solved and "クリア！" or "全部のマスを白にする")
  x4.frame(BUTTON.x, BUTTON.y, BUTTON.w, BUTTON.h, 2)
  x4.textCenter(BUTTON.x, BUTTON.y, BUTTON.w, BUTTON.h, "新しい問題")
end
