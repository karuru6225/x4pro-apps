-- マインスイーパー。どの盤面も、運に頼らず推理だけで最後まで開ける。
-- 盤面は tools/apps/gen_mines.py が作り、「推理だけで解ける」の決まりもそこに書いてある。
-- マスは 1 から（左上から右へ）数える。
local CLOSED, OPEN, FLAG = 0, 1, 2

local LEVELS = {
  { name = "初級", file = "easy.txt", w = 8, h = 10, mines = 12, cell = 57 },
  { name = "中級", file = "normal.txt", w = 10, h = 13, mines = 22, cell = 46 },
  { name = "上級", file = "hard.txt", w = 10, h = 13, mines = 30, cell = 46 },
}

-- ---- 状態（どれも保存する） ----

-- games[難易度] = { number = 何番目の盤面か, data = 盤面の 1 行, turn = 裏返し方, cells[マス],
--   started = 最初のマスを開いた, state = "play" | "hit" | "won" | "lost", hits = 踏んだマス, steps = 踏んだ回数 }
local games = {}
local records = {}       -- records[難易度] = { win, back, lose }
local level = 1          -- 開いている、または最後に開いた難易度
local playing = false
local flagging = false   -- 旗を立てる側
local confirming = false -- 「あきらめる」を 1 回押した
local message

-- 開いている盤面から求める。保存しない
local mines, numbers, first = {}, {}, 0

local function game() return games[level] end

-- ---- 盤面 ----

local function around(i)
  local w, h = LEVELS[level].w, LEVELS[level].h
  local x, y = (i - 1) % w, (i - 1) // w
  local list = {}
  for b = math.max(0, y - 1), math.min(h - 1, y + 1) do
    for a = math.max(0, x - 1), math.min(w - 1, x + 1) do
      if a ~= x or b ~= y then list[#list + 1] = b * w + a + 1 end
    end
  end
  return list
end

-- 左右（turn の 1）と上下（turn の 2）に裏返した位置
local function turned(i, turn)
  local w, h = LEVELS[level].w, LEVELS[level].h
  local x, y = (i - 1) % w, (i - 1) // w
  if turn & 1 ~= 0 then x = w - 1 - x end
  if turn & 2 ~= 0 then y = h - 1 - y end
  return y * w + x + 1
end

-- game().data から mines・numbers・first を作る
local function unpackBoard()
  local g, l = game(), LEVELS[level]
  local text, start = g.data:match("^(%w+) (%d+)$")
  assert(text and #text * 5 == l.w * l.h, "盤面が壊れています")
  mines, numbers = {}, {}
  for k = 1, #text do
    local five = tonumber(text:sub(k, k), 32)
    for b = 0, 4 do
      mines[turned(k * 5 - 4 + b, g.turn)] = five >> 4 - b & 1 == 1
    end
  end
  first = turned(math.tointeger(tonumber(start)), g.turn)
  for i = 1, l.w * l.h do
    local n = 0
    for _, j in ipairs(around(i)) do
      if mines[j] then n = n + 1 end
    end
    numbers[i] = n
  end
end

-- 4 通りの裏返しを使い切るまで、同じ盤面は出ない
local function newGame()
  local l = LEVELS[level]
  local lines = {}
  for line in x4.read(l.file):gmatch("[^\r\n]+") do lines[#lines + 1] = line end
  local number = game() and game().number + 1 or 1
  local k = (number - 1) % #lines
  local g = { number = number, data = lines[k + 1], turn = ((number - 1) // #lines + k) % 4, cells = {} }
  for i = 1, l.w * l.h do g.cells[i] = CLOSED end
  g.started, g.state, g.hits, g.steps = false, "play", {}, 0
  games[level] = g
  flagging = false
  unpackBoard()
end

local function openLevel(l)
  level, playing = l, true
  local g = game()
  if g and g.state == "play" then
    unpackBoard()
  else
    newGame()
  end
end

local function count(cells, value)
  local n = 0
  for _, c in ipairs(cells) do
    if c == value then n = n + 1 end
  end
  return n
end

-- i の周りにある value のマスの数
local function countAround(i, value)
  local n = 0
  for _, j in ipairs(around(i)) do
    if game().cells[j] == value then n = n + 1 end
  end
  return n
end

-- ---- 操作 ----

local function finish(state, column)
  game().state = state
  records[level][column] = records[level][column] + 1
end

-- 地雷があれば、どのマスも開かずに踏んだ場所だけを示す。だから「踏む前に戻る」は印を消すだけでよい
local function openCells(list)
  local g = game()
  local cells = g.cells
  for _, i in ipairs(list) do
    if mines[i] then g.hits[#g.hits + 1] = i end
  end
  if #g.hits > 0 then
    g.state, g.steps = "hit", g.steps + 1
    return
  end
  while #list > 0 do
    local i = table.remove(list)
    if cells[i] ~= OPEN then
      cells[i] = OPEN
      -- 0 の周りは安全と決まっているので、間違えて立てた旗も外して開く
      if numbers[i] == 0 then
        for _, j in ipairs(around(i)) do list[#list + 1] = j end
      end
    end
  end
  if count(cells, OPEN) == #cells - LEVELS[level].mines then
    for i = 1, #cells do
      if mines[i] then cells[i] = FLAG end
    end
    finish("won", g.steps == 0 and "win" or "back")
  end
end

local function goBack()
  game().state, game().hits = "play", {}
  message = "踏む前に戻った"
end

local function giveUp()
  if confirming then
    confirming = false
    finish("lost", "lose")
    playing = true
    unpackBoard()
  else
    confirming = true
  end
end

local function tapNumber(i)
  if countAround(i, CLOSED) == 0 then return end
  local lack = numbers[i] - countAround(i, FLAG)
  if lack > 0 then
    message = "周りの旗があと" .. lack .. "本足りない"
  elseif lack < 0 then
    message = "周りの旗が" .. -lack .. "本多い"
  else
    local list = {}
    for _, j in ipairs(around(i)) do
      if game().cells[j] == CLOSED then list[#list + 1] = j end
    end
    openCells(list)
  end
end

local function tapCell(i)
  local g = game()
  if not g.started then
    if i == first then
      g.started = true
      openCells({ i })
    end
  elseif g.cells[i] == OPEN then
    tapNumber(i)
  elseif flagging then
    g.cells[i] = g.cells[i] == FLAG and CLOSED or FLAG
  elseif g.cells[i] == FLAG then
    message = "旗を立てたマスは開かない"
  else
    openCells({ i })
  end
end

-- ---- 配置 ----

local MODES = { { x = 6, y = 706, w = 174, h = 88 }, { x = 184, y = 706, w = 174, h = 88 } }
local MENU = { x = 362, y = 706, w = 112, h = 88 }
local HALVES = { { x = 6, y = 706, w = 232, h = 88 }, { x = 242, y = 706, w = 232, h = 88 } }
local CARDS = {}
for i = 1, 3 do CARDS[i] = { x = 6, y = i * 172 - 108, w = 468, h = 164 } end
local GIVE_UP = { x = 6, y = 706, w = 468, h = 88 }

-- 盤面の左上。60〜658 の中央に置く
local function corner()
  local l = LEVELS[level]
  return (x4.W - l.w * l.cell) // 2, 60 + (598 - l.h * l.cell) // 2
end

local function inside(r, x, y)
  return x >= r.x and x < r.x + r.w and y >= r.y and y < r.y + r.h
end

local function hit(rects, x, y)
  for i, r in ipairs(rects) do
    if inside(r, x, y) then return i end
  end
end

-- 途中の盤面だけがあきらめられる
local function canGiveUp()
  local g = game()
  return g and g.started and g.state == "play"
end

local function tapMenu(x, y, wasConfirming)
  local card = hit(CARDS, x, y)
  if card then
    openLevel(card)
  elseif inside(GIVE_UP, x, y) and canGiveUp() then
    confirming = wasConfirming
    giveUp()
  end
end

local function tapPlay(x, y, wasConfirming)
  local state = game().state
  if state == "play" then
    local l = LEVELS[level]
    local left, top = corner()
    local column, row = (x - left) // l.cell, (y - top) // l.cell
    if column >= 0 and column < l.w and row >= 0 and row < l.h then
      tapCell(row * l.w + column + 1)
    elseif inside(MENU, x, y) then
      playing = false
    else
      local mode = hit(MODES, x, y)
      if mode then flagging = mode == 2 end
    end
    return
  end
  local half = hit(HALVES, x, y)
  if state == "hit" then
    if half == 1 then
      goBack()
    elseif half == 2 then
      confirming = wasConfirming
      giveUp()
    end
  elseif half == 1 then
    newGame()
  elseif half == 2 then
    playing = false
  end
end

-- ---- 描画 ----

local function drawButton(r, label, on)
  if on then x4.fill(r.x, r.y, r.w, r.h) else x4.frame(r.x, r.y, r.w, r.h, 2) end
  x4.textCenter(r.x, r.y, r.w, r.h, label, on and "white" or "black")
end

local function drawMode(r, label, on)
  if on then x4.fill(r.x, r.y, r.w, r.h) else x4.frame(r.x, r.y, r.w, r.h, 2) end
  x4.textCenter(r.x, r.y, r.w, r.h, label, on and "white" or "black", "title")
end

local function textRight(right, y, s)
  x4.text(right - x4.textWidth(s), y, s)
end

-- 一辺 s のマスの中央に描く
local function drawFlag(x, y, s, ink)
  -- 旗は棒の右に付ける。左だと数字の 1 に見える
  local top, height, pole = y + s * 9 // 46, s * 29 // 46, x + s * 15 // 46
  x4.fill(pole, top, 3, height, ink)
  local half = s * 9 // 46
  for k = 0, half * 2 do
    local w = (half - math.abs(k - half)) * 2
    x4.fill(pole + 3, top + k, w, 1, ink)
  end
end

local function drawMine(x, y, s, ink, hole)
  local cx, cy, r = x + s // 2, y + s // 2, s * 11 // 46
  for k = -r, r do
    local w = math.floor(math.sqrt(r * r - k * k) + 0.5)
    x4.fill(cx - w, cy + k, w * 2 + 1, 1, ink)
  end
  local arm = r + s * 5 // 46
  x4.fill(cx - arm, cy - 1, arm * 2 + 1, 3, ink)
  x4.fill(cx - 1, cy - arm, 3, arm * 2 + 1, ink)
  local d = r * 4 // 5 + 2
  for k = -d, d do
    x4.fill(cx + k - 1, cy + k, 3, 1, ink)
    x4.fill(cx + k - 1, cy - k, 3, 1, ink)
  end
  x4.fill(cx - r // 2, cy - r // 2, 4, 4, hole)
end

local function drawCross(x, y, s)
  for k = 6, s - 6 do
    x4.fill(x + k - 2, y + k, 5, 1)
    x4.fill(x + k - 2, y + s - k, 5, 1)
  end
end

local function drawCell(i, x, y, s)
  local g = game()
  local cell = g.cells[i]
  if cell == OPEN then
    if numbers[i] > 0 then
      -- 周りが片付いた数字は薄くして、まだ考える所を目立たせる
      local done = g.state == "play" and countAround(i, CLOSED) == 0
      x4.textCenter(x, y, s, s, numbers[i], done and "half" or "black", "digit")
    end
    return
  end
  for _, j in ipairs(g.hits) do
    if i == j then
      x4.fill(x + 1, y + 1, s - 1, s - 1)
      return drawMine(x, y, s, "white", "black")
    end
  end
  if g.state == "lost" and mines[i] and cell == CLOSED then return drawMine(x, y, s, "black", "white") end
  x4.frame(x + 3, y + 3, s - 5, s - 5, 2)
  if cell == FLAG then
    local wrong = g.state == "lost" and not mines[i]
    drawFlag(x, y, s, wrong and "half" or "black")
    if wrong then drawCross(x, y, s) end
  elseif not g.started and i == first then
    x4.textCenter(x, y, s, s, "★", "black", "title")
  else
    x4.fill(x + 5, y + 5, s - 9, s - 9, "light")
  end
end

local function drawBoard()
  local l = LEVELS[level]
  local left, top = corner()
  local s = l.cell
  for i = 1, l.w * l.h do drawCell(i, left + (i - 1) % l.w * s, top + (i - 1) // l.w * s, s) end
  for k = 0, l.w do x4.fill(left + k * s, top, 1, l.h * s + 1) end
  for k = 0, l.h do x4.fill(left, top + k * s, l.w * s + 1, 1) end
end

local function battery()
  local percent = x4.battery()
  return percent and "電池 " .. percent .. "%" or ""
end

local function hint()
  local g = game()
  if g.state == "hit" then return "地雷を踏んだ。戻れば続きから解ける" end
  if g.state == "won" then
    return g.steps == 0 and "一度も踏まずに解けた" or g.steps .. "回踏んだが、最後まで解けた"
  end
  if g.state == "lost" then
    for i, c in ipairs(g.cells) do
      if c == FLAG and not mines[i] then return "これが答え。×は間違えた旗" end
    end
    return "これが答え"
  end
  if not g.started then return "★のマスから開く。周りに地雷はない" end
  return message or flagging and "押したマスに旗を立てる・外す" or "押したマスを開く"
end

local function drawPlay()
  local g, l = game(), LEVELS[level]
  local right = 0
  if g.state == "won" or g.state == "lost" then
    x4.text(10, 14, g.state == "won" and "完成" or "負け", "black", "title")
  else
    local rest = "残り " .. l.mines - count(g.cells, FLAG)
    drawMine(4, 4, 46, "black", "white")
    x4.text(54, 14, rest, "black", "title")
    right = 54 + x4.textWidth(rest, "title")
  end
  local name = l.name .. " No." .. g.number
  local full = name .. "　" .. battery()
  textRight(470, 18, 470 - x4.textWidth(full) > right + 12 and full or name)
  drawBoard()
  x4.text(10, 673, hint())
  if g.state == "play" then
    drawMode(MODES[1], "開く", not flagging)
    drawMode(MODES[2], "旗", flagging)
    drawButton(MENU, "メニュー")
  elseif g.state == "hit" then
    drawButton(HALVES[1], "踏む前に戻る")
    drawButton(HALVES[2], confirming and "もう一度で負け" or "あきらめる", confirming)
  else
    drawButton(HALVES[1], "次の盤面")
    drawButton(HALVES[2], "メニュー")
  end
end

local function drawMenu()
  x4.text(8, 14, "マインスイーパー", "black", "title")
  textRight(472, 18, battery())
  for i, l in ipairs(LEVELS) do
    local r, g, record = CARDS[i], games[i], records[i]
    x4.frame(r.x, r.y, r.w, r.h, 2)
    x4.text(r.x + 16, r.y + 18, l.name, "black", "title")
    textRight(r.x + r.w - 16, r.y + 22, l.w .. "×" .. l.h .. "　地雷 " .. l.mines)
    local status = "No.1 を始める"
    if g and g.started and g.state == "play" then
      status = "No." .. g.number .. " の続き　残り地雷 " .. l.mines - count(g.cells, FLAG)
    elseif g then
      status = "No." .. g.number + (g.state == "play" and 0 or 1) .. " を始める"
    end
    x4.text(r.x + 16, r.y + 72, status)
    x4.fill(r.x + 16, r.y + 110, r.w - 32, 1)
    x4.text(r.x + 16, r.y + 125, "勝ち " .. record.win)
    x4.text(r.x + 146, r.y + 125, "踏んで完成 " .. record.back)
    x4.text(r.x + 346, r.y + 125, "負け " .. record.lose)
  end
  x4.text(10, 590, "どの盤面も、推理だけで最後まで開ける。")
  x4.text(10, 622, "右ボタン: 開く・旗の切り替え")
  x4.text(10, 654, "左ボタン: 戻る")
  if canGiveUp() then
    drawButton(GIVE_UP, confirming and "もう一度押すと、負けにして答えを出す"
      or LEVELS[level].name .. " No." .. game().number .. " をあきらめる", confirming)
  end
end

-- ---- 本体から呼ばれる関数 ----

function start(saved)
  for i = 1, #LEVELS do records[i] = { win = 0, back = 0, lose = 0 } end
  if not saved then return end
  games, records, level = saved.games, saved.records, saved.level
  playing, flagging, confirming, message = saved.playing, saved.flagging, saved.confirming, saved.message
  if game() then unpackBoard() end
end

function save()
  return {
    games = games, records = records, level = level,
    playing = playing, flagging = flagging, confirming = confirming, message = message,
  }
end

function tap(x, y)
  local wasConfirming = confirming
  confirming, message = false, nil
  if playing then tapPlay(x, y, wasConfirming) else tapMenu(x, y, wasConfirming) end
end

-- 左: 1 つ前に戻る（盤面からメニュー、メニューから盤面、踏んだときは踏む前）　右: 開くと旗の切り替え
function button(name)
  confirming, message = false, nil
  if name == "left" then
    if playing and game().state == "hit" then
      goBack()
    elseif playing then
      playing = false
    elseif game() then
      playing = true
    end
  elseif playing and game().state == "play" then
    flagging = not flagging
  end
end

function draw()
  if not playing then
    x4.page("menu")
    drawMenu()
  else
    local state = game().state
    x4.page((state == "won" or state == "lost") and "end" or state)
    drawPlay()
  end
end
