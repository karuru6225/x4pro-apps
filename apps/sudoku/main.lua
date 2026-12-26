-- 数独。解が 1 つであることと難易度は PC 上の Lean で検査済み（lean/README.md）。
-- マスは 1〜81（左上から右へ）、難易度は 1〜3、問題は 1〜100 で数える。
local PER_GRADE = 100
local HISTORY = 128
local GRADES = {
  { key = "easy", name = "初級", note = "1つに決まる手だけで解ける" },
  { key = "medium", name = "中級", note = "ペアまで使えば解ける" },
  { key = "hard", name = "上級", note = "ペアより先の手が要る" },
}

-- ---- 問題集 ----

local puzzles = { {}, {}, {} }  -- puzzles[難易度][問題] = { given = 81 文字, answer = 81 文字 }
local peers = {}                -- peers[マス] = 同じ行・列・ブロックのマス

local function loadPuzzles()
  local index = {}
  for g, grade in ipairs(GRADES) do index[grade.key] = g end
  for given, answer, key in x4.read("puzzles.txt"):gmatch("(%d+) (%d+) (%a+)") do
    assert(#given == 81 and #answer == 81, "問題集が壊れています")
    table.insert(puzzles[index[key]], { given = given, answer = answer })
  end
  for g = 1, #GRADES do assert(#puzzles[g] == PER_GRADE, "問題集が壊れています") end

  for a = 0, 80 do
    local list = {}
    for b = 0, 80 do
      if a ~= b and (a // 9 == b // 9 or a % 9 == b % 9 or (a // 27 == b // 27 and a % 9 // 3 == b % 9 // 3)) then
        list[#list + 1] = b + 1
      end
    end
    peers[a + 1] = list
  end
end

-- ---- 1 問ぶんの進み具合 ----

-- value は自分で入れた数字（0 は空き）、memo は bit d が数字 d。
-- history は変える前の値で、1 つの数に「マス | 数字 << 7 | メモ << 11 | 操作の先頭 << 21」と詰める
local function newRecord(number)
  local r = { number = number, value = {}, memo = {}, history = {} }
  for i = 1, 81 do r.value[i], r.memo[i] = 0, 0 end
  return r
end

local Game = {}
Game.__index = Game

local function gameOf(g, record)
  local p = puzzles[g][record.number]
  return setmetatable({ given = p.given, answer = p.answer, r = record }, Game)
end

function Game:isGiven(i) return self.given:byte(i) ~= 48 end

function Game:digit(i)
  local d = self.given:byte(i) - 48
  return d ~= 0 and d or self.r.value[i]
end

function Game:isWrong(i)
  local d = self:digit(i)
  return d ~= 0 and d ~= self.answer:byte(i) - 48
end

function Game:countDigit(d)
  local n = 0
  for i = 1, 81 do
    if self:digit(i) == d then n = n + 1 end
  end
  return n
end

function Game:countEmpty() return self:countDigit(0) end

function Game:countWrong()
  local n = 0
  for i = 1, 81 do
    if self:isWrong(i) then n = n + 1 end
  end
  return n
end

function Game:solved() return self:countEmpty() == 0 and self:countWrong() == 0 end

function Game:touched()
  for i = 1, 81 do
    if self.r.value[i] ~= 0 or self.r.memo[i] ~= 0 then return true end
  end
  return false
end

-- 1 回の操作で変わるのは最大 21 マス。足りなければ古い操作から捨てる
function Game:begin()
  self.first = 1
  local h = self.r.history
  if #h + 21 <= HISTORY then return end
  local drop = 21
  while drop < #h and h[drop + 1] >> 21 == 0 do drop = drop + 1 end
  self.r.history = table.move(h, drop + 1, #h, 1, {})
end

function Game:change(i, value, memo)
  local r = self.r
  r.history[#r.history + 1] = i | r.value[i] << 7 | r.memo[i] << 11 | self.first << 21
  self.first = 0
  r.value[i], r.memo[i] = value, memo
end

-- d = 0 で空きに戻す。数字を入れたら、同じ行・列・ブロックのメモからその数字を消す
function Game:put(i, d)
  self:begin()
  self:change(i, d, 0)
  if d == 0 then return end
  for _, p in ipairs(peers[i]) do
    local memo = self.r.memo[p]
    if memo >> d & 1 == 1 then self:change(p, self.r.value[p], memo & ~(1 << d)) end
  end
end

function Game:toggleMemo(i, d)
  self:begin()
  self:change(i, 0, self.r.memo[i] ~ (1 << d))
end

-- 直前の操作を戻し、そのマスを返す。戻すものがなければ nil
function Game:undo()
  local r = self.r
  while #r.history > 0 do
    local c = table.remove(r.history)
    local i = c & 127
    r.value[i], r.memo[i] = c >> 7 & 15, c >> 11 & 1023
    if c >> 21 == 1 then return i end
  end
end

-- ---- 画面の状態 ----

local shelves = {}     -- 難易度ごとの { record, solved[問題] }。保存する
local playing = false  -- 保存する
local grade = 1        -- 保存する
local selected         -- 選んでいるマス
local memoMode = false
local reveal = false   -- 違うマスに印を付ける
local checked = false  -- 直前の「確認」で違うマスが見つかった
local armed            -- もう一度押すと前後の問題へ移るボタン（難易度 * 2 + 向き）
local message

local function countSolved(shelf)
  local n = 0
  for i = 1, PER_GRADE do
    if shelf.solved[i] then n = n + 1 end
  end
  return n
end

local function current() return gameOf(grade, shelves[grade].record) end

-- ---- 配置 ----

local MARGIN = 6
local WIDTH = x4.W - MARGIN * 2
local CELL = WIDTH // 9
local BOARD = { x = MARGIN, y = 58, w = WIDTH, h = WIDTH }
local NEXT = { x = MARGIN, y = 700, w = 232, h = 80 }
local LIST = { x = MARGIN + 236, y = 700, w = 232, h = 80 }
local KEYS, TOOLS, SHELVES, STEPS = {}, {}, {}, {}
for i = 0, 9 do KEYS[i + 1] = { x = MARGIN + i % 5 * 94, y = 580 + i // 5 * 76, w = 92, h = 72 } end
for i = 0, 3 do TOOLS[i + 1] = { x = MARGIN + i * 118, y = 736, w = 114, h = 58 } end
for g = 1, 3 do
  local y = 104 + (g - 1) * 230
  SHELVES[g] = { x = MARGIN, y = y, w = WIDTH, h = 218 }
  for dir = 0, 1 do  -- 0 = 前へ、1 = 次へ
    STEPS[g * 2 + dir] = { x = MARGIN + WIDTH - 220 + dir * 108, y = y + 142, w = 100, h = 64 }
  end
end

local function cellRect(i)
  return BOARD.x + (i - 1) % 9 * CELL, BOARD.y + (i - 1) // 9 * CELL
end

local function inside(r, x, y)
  return x >= r.x and x < r.x + r.w and y >= r.y and y < r.y + r.h
end

local function hit(rects, x, y)
  for i, r in pairs(rects) do
    if inside(r, x, y) then return i end
  end
end

-- ---- 操作 ----

local function showMenu()
  playing, message = false, nil
end

local function open(g)
  grade, playing = g, true
  selected, memoMode, reveal, message = nil, false, false, nil
end

local function moveTo(g, number)
  shelves[g].record = newRecord((number - 1) % PER_GRADE + 1)
end

-- まだ解いていない次の問題へ。全部解いていたら順番に進む
local function advance(g)
  local shelf = shelves[g]
  local number = shelf.record.number
  for k = 1, PER_GRADE do
    if not shelf.solved[(number + k - 1) % PER_GRADE + 1] then return moveTo(g, number + k) end
  end
  moveTo(g, number + 1)
end

local function tapMenu(x, y, wasArmed)
  local step = hit(STEPS, x, y)
  if step then
    local g, dir = step // 2, step % 2
    local game = gameOf(g, shelves[g].record)
    if wasArmed ~= step and game:touched() and not game:solved() then
      armed = step
    else
      moveTo(g, game.r.number + (dir == 1 and 1 or -1))
    end
    return
  end
  local g = hit(SHELVES, x, y)
  if g then open(g) end
end

local function finish(game)
  if game:countEmpty() > 0 then return end
  if game:solved() then
    shelves[grade].solved[game.r.number] = true
    selected = nil
  else
    message = "全部埋まったが、違うマスがある"
  end
end

local function press(game, d)
  message = nil
  local i = selected
  if not i then
    message = "先にマスを選ぶ"
  elseif game:isGiven(i) then
    message = "最初からある数字は変えられない"
  elseif d ~= 0 and memoMode then
    if game:digit(i) ~= 0 then message = "数字を消すとメモできる"
    else game:toggleMemo(i, d) end
  elseif d ~= 0 or game:digit(i) ~= 0 or game.r.memo[i] ~= 0 then
    -- 同じ数字をもう一度押したら消す
    game:put(i, d == game:digit(i) and 0 or d)
    reveal = false
    finish(game)
  end
end

local function useTool(game, tool, wasChecked)
  message = nil
  if tool == 1 then
    memoMode = not memoMode
  elseif tool == 2 then
    local i = game:undo()
    if i then selected = i else message = "戻せる操作はない" end
    reveal = false
  elseif tool == 3 then
    local wrong = game:countWrong()
    if wrong == 0 then
      message = "ここまで合っている"
    elseif wasChecked then
      reveal = true
      message = "斜線のマスが違う"
    else
      checked = true
      message = "違うマスが" .. wrong .. "個。もう一度押すと場所を示す"
    end
  else
    showMenu()
  end
end

local function tapPlay(x, y, wasChecked)
  local game = current()
  if game:solved() then
    if inside(LIST, x, y) then
      showMenu()
    elseif inside(NEXT, x, y) then
      advance(grade)
      open(grade)
    end
    return
  end
  if inside(BOARD, x, y) then
    selected = (y - BOARD.y) // CELL * 9 + (x - BOARD.x) // CELL + 1
    message = nil
    return
  end
  local key = hit(KEYS, x, y)
  if key then return press(game, key % 10) end
  local tool = hit(TOOLS, x, y)
  if tool then useTool(game, tool, wasChecked) end
end

-- ---- 描画 ----

local function drawButton(r, label, on)
  if on then x4.fill(r.x, r.y, r.w, r.h) else x4.frame(r.x, r.y, r.w, r.h, 2) end
  x4.textCenter(r.x, r.y, r.w, r.h, label, on and "white" or "black")
end

local function textRight(right, y, s)
  x4.text(right - x4.textWidth(s), y, s)
end

local function header(title)
  x4.text(MARGIN + 2, 16, title, "black", "title")
  local battery = x4.battery()
  if battery then textRight(x4.W - MARGIN - 2, 20, "電池 " .. battery .. "%") end
end

local function drawMenu()
  header("数独")
  for g, r in ipairs(SHELVES) do
    local shelf = shelves[g]
    local game = gameOf(g, shelf.record)
    local number = shelf.record.number
    x4.frame(r.x, r.y, r.w, r.h, 3)
    x4.text(r.x + 16, r.y + 22, GRADES[g].name, "black", "large")
    textRight(r.x + r.w - 16, r.y + 36, countSolved(shelf) .. " / " .. PER_GRADE .. " 完成")
    local note = GRADES[g].note
    if armed and armed // 2 == g then note = "書きかけは消える。もう一度押すと移る" end
    x4.text(r.x + 16, r.y + 88, note)
    x4.text(r.x + 16, r.y + 142, "No." .. number, "black", "title")
    local status
    if game:solved() then status = "完成"
    elseif game:touched() then status = "続きから 残り" .. game:countEmpty()
    elseif shelf.solved[number] then status = "前に完成させた"
    else status = "まだ手つかず" end
    x4.text(r.x + 16, r.y + 184, status)
    drawButton(STEPS[g * 2], "前へ", armed == g * 2)
    drawButton(STEPS[g * 2 + 1], "次へ", armed == g * 2 + 1)
  end
end

local function drawBoard(game)
  local focus = selected and game:digit(selected) or 0
  for i = 1, 81 do
    local x, y = cellRect(i)
    local d = game:digit(i)
    if d ~= 0 then
      if d == focus then x4.fill(x, y, CELL, CELL, "light") end
      x4.textCenter(x, y, CELL, CELL, d, "black", game:isGiven(i) and "digit" or "digitThin")
    elseif game.r.memo[i] ~= 0 then
      for m = 0, 8 do
        if game.r.memo[i] >> (m + 1) & 1 == 1 then
          x4.textCenter(x + 3 + m % 3 * 15, y + 3 + m // 3 * 15, 16, 16, m + 1, "black", "digitSmall")
        end
      end
    end
    if reveal and game:isWrong(i) then
      for k = 6, CELL - 7 do x4.fill(x + k - 1, y + CELL - 1 - k, 3, 1) end
    end
  end
  for k = 1, 8 do
    local t = k % 3 == 0 and 3 or 1
    x4.fill(BOARD.x + k * CELL - t // 2, BOARD.y, t, BOARD.h)
    x4.fill(BOARD.x, BOARD.y + k * CELL - t // 2, BOARD.w, t)
  end
  x4.frame(BOARD.x - 2, BOARD.y - 2, BOARD.w + 4, BOARD.h + 4, 4)
  if selected then
    local x, y = cellRect(selected)
    x4.frame(x - 2, y - 2, CELL + 4, CELL + 4, 5)
  end
end

local function drawPlay(game, solved)
  header(GRADES[grade].name .. " No." .. game.r.number)
  drawBoard(game)
  if solved then
    x4.textCenter(0, 570, x4.W, 90, "完成", "black", "large")
    drawButton(NEXT, "次の問題へ")
    drawButton(LIST, "一覧")
    return
  end
  x4.text(MARGIN + 2, 545, message or "残り" .. game:countEmpty() .. "マス")
  for d = 1, 9 do
    local r = KEYS[d]
    local used = game:countDigit(d) >= 9  -- 9 個とも置いた数字
    if not used then x4.frame(r.x, r.y, r.w, r.h, 2) end
    x4.textCenter(r.x, r.y, r.w, r.h, d, used and "half" or "black", memoMode and "title" or "large")
  end
  drawButton(KEYS[10], "消す")
  for i, label in ipairs({ "メモ", "戻す", "確認", "一覧" }) do drawButton(TOOLS[i], label, i == 1 and memoMode) end
end

-- ---- 本体から呼ばれる関数 ----

function start(saved)
  loadPuzzles()
  if saved then
    shelves, grade, playing = saved.shelves, saved.grade, saved.playing
  else
    for g = 1, #GRADES do shelves[g] = { record = newRecord(1), solved = {} } end
  end
end

function save()
  return { shelves = shelves, grade = grade, playing = playing }
end

function tap(x, y)
  local wasArmed, wasChecked = armed, checked
  armed, checked = nil, false
  if playing then tapPlay(x, y, wasChecked) else tapMenu(x, y, wasArmed) end
end

-- 左: 戻す　右: メモの切り替え
function button(name)
  if not playing then return end
  local game = current()
  if game:solved() then return end
  checked = false
  useTool(game, name == "left" and 2 or 1)
end

function draw()
  if not playing then
    x4.page("menu")
    return drawMenu()
  end
  local game = current()
  local solved = game:solved()
  x4.page(solved and "solved" or "play")
  drawPlay(game, solved)
end
