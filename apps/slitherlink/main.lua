-- スリザーリンク。点と点の間に線を引き、全体で 1 つの輪にする。数字は、その周りに引く線の数。
-- どの問題も解は 1 つで（lean/Slitherlink/ で検査済み）、仮定を置かずに解ける（tools/slitherlink/ で作るときに確認済み）。
-- 辺は 1 から数える。横の辺を上から順に全部、続けて縦の辺を上から順に全部。
local EMPTY, LINE, CROSS = 0, 1, 2
local HISTORY = 300
local LEVELS = { "easy", "medium", "hard" }
local LEVEL_NAMES = { "易", "中", "難" }

-- ---- 問題集 ----

local puzzles = {}                   -- { n, level, index = その難しさの中の番号, clues = 文字列, answer = 文字列 }
local groups = { {}, {}, {} }        -- groups[難しさ][番号] = puzzles の番号

local function loadPuzzles()
  for line in x4.read("puzzles.txt"):gmatch("[^\r\n]+") do
    local n, level, clues, answer = line:match("^(%d) (%a+) ([%d.]+) ([01]+)$")
    n = tonumber(n)
    assert(n and #clues == n * n and #answer == 2 * n * (n + 1), "問題集が壊れています")
    for i, name in ipairs(LEVELS) do
      if name == level then
        local group = groups[i]
        puzzles[#puzzles + 1] = { n = n, level = i, index = #group + 1, clues = clues, answer = answer }
        group[#group + 1] = #puzzles
      end
    end
  end
end

-- ---- 状態 ----

local marks = {}       -- marks[数字の並び] = 途中の盤面。保存する
local solved = {}      -- solved[数字の並び] = true。保存する
local current = 1      -- 開いている、または最後に開いた問題
local playing = false
local board = {}       -- 開いている問題の辺
local history = {}     -- 変える前の値を「辺 | 値 << 7」と詰める
local tab = 1          -- 一覧で見ている難しさ。保存する
local mode = LINE      -- 保存する
local sure = false     -- 「やり直し」を 1 回押した
local note             -- 次の操作まで出しておく文

-- 開いている問題の、辺・数字・点のつながり
local cells = {}       -- cells[i] = { clue, 辺 4 つ }
local dots = {}        -- dots[p] = 集まる辺の表
local ends = {}        -- ends[辺] = { 点, 点 }

local SYMBOLS = { [EMPTY] = ".", [LINE] = "#", [CROSS] = "x" }
local VALUES = { ["."] = EMPTY, ["#"] = LINE, ["x"] = CROSS }

local function puzzle() return puzzles[current] end

local function link()
  local n = puzzle().n
  local function h(r, c) return r * n + c + 1 end
  local function v(r, c) return (n + 1) * n + r * (n + 1) + c + 1 end
  cells, dots, ends = {}, {}, {}
  for p = 1, (n + 1) * (n + 1) do dots[p] = {} end
  local function join(e, p, q)
    ends[e] = { p, q }
    table.insert(dots[p], e)
    table.insert(dots[q], e)
  end
  for r = 0, n do
    for c = 0, n do
      local p = r * (n + 1) + c + 1
      if c < n then join(h(r, c), p, p + 1) end
      if r < n then join(v(r, c), p, p + n + 1) end
      if r < n and c < n then
        local i = r * n + c + 1
        cells[i] = { clue = tonumber(puzzle().clues:sub(i, i)), h(r, c), h(r + 1, c), v(r, c), v(r, c + 1) }
      end
    end
  end
end

local function count(edges, value)
  local k = 0
  for _, e in ipairs(edges) do
    if board[e] == value then k = k + 1 end
  end
  return k
end

-- 盤面を規則だけで調べる。答えとは比べない
local function inspect()
  local s = { badCells = {}, badDots = {}, met = 0, clues = 0, finished = false }
  for i, cell in ipairs(cells) do
    if cell.clue then
      local lines = count(cell, LINE)
      s.clues = s.clues + 1
      if lines == cell.clue then s.met = s.met + 1 end
      if lines > cell.clue then
        s.badCells[i], s.over = true, true
      elseif 4 - count(cell, CROSS) < cell.clue then
        s.badCells[i], s.short = true, true
      end
    end
  end
  local loose = false
  for p, edges in ipairs(dots) do
    local lines = count(edges, LINE)
    if lines > 2 then
      s.badDots[p], s.branch = true, true
    elseif lines == 1 then
      loose = true
      if count(edges, CROSS) == #edges - 1 then s.badDots[p], s.dead = true, true end
    end
  end
  -- 線をつながりごとにたどる。どの点にも 2 本ずつなら輪
  local seen, loops, parts = {}, 0, 0
  for first = 1, #board do
    if board[first] == LINE and not seen[first] then
      local queue, closed = { first }, true
      seen[first], parts = true, parts + 1
      local at = 1
      while queue[at] do
        for _, p in ipairs(ends[queue[at]]) do
          if count(dots[p], LINE) ~= 2 then closed = false end
          for _, e in ipairs(dots[p]) do
            if board[e] == LINE and not seen[e] then
              seen[e] = true
              queue[#queue + 1] = e
            end
          end
        end
        at = at + 1
      end
      if closed then loops = loops + 1 end
    end
  end
  s.finished = parts == 1 and loops == 1 and not loose and s.met == s.clues
  s.closed = loops > 0 and not s.finished
  return s
end

local function clearBoard()
  for e = #board, 1, -1 do board[e] = nil end
  for e = 1, #puzzle().answer do board[e] = EMPTY end
  history = {}
end

-- 盤面を marks に写す。完成していれば残さない。手つかずの盤面は keepEmpty のときだけ残す
local function keepBoard(keepEmpty)
  local text, touched = {}, keepEmpty
  for e, value in ipairs(board) do
    text[e] = SYMBOLS[value]
    touched = touched or value ~= EMPTY
  end
  marks[puzzle().clues] = touched and not inspect().finished and table.concat(text) or nil
end

local function open(number)
  current, playing = number, true
  mode, sure, note = LINE, false, nil
  link()
  clearBoard()
  local p = puzzle()
  local kept = marks[p.clues]
  for e = 1, #board do
    if kept then
      board[e] = VALUES[kept:sub(e, e)] or EMPTY
    elseif solved[p.clues] and p.answer:sub(e, e) == "1" then
      board[e] = LINE  -- 解いた問題は、できあがった輪を見せる
    end
  end
end

local function showMenu()
  keepBoard()
  playing, sure, note = false, false, nil
  tab = puzzle().level
end

-- まだ解いていない次の問題へ。全部解いていたら順番に進む
local function advance()
  for k = 1, #puzzles do
    local number = (current + k - 1) % #puzzles + 1
    if not solved[puzzles[number].clues] then return open(number) end
  end
  open(current % #puzzles + 1)
end

-- ---- 配置 ----

local BOARD = { x = 30, y = 104, size = 420 }
local MODES = { [LINE] = { x = 6, y = 604, w = 232, h = 84 }, [CROSS] = { x = 242, y = 604, w = 232, h = 84 } }
local TOOLS = {}
for i = 0, 2 do TOOLS[i + 1] = { x = 6 + i * 157, y = 706, w = 154, h = 74 } end
local AGAIN = { x = 6, y = 610, w = 468, h = 76 }
local NEXT = { x = 6, y = 700, w = 232, h = 80 }
local LIST = { x = 242, y = 700, w = 232, h = 80 }
local TABS = {}
for i = 0, 2 do TABS[i + 1] = { x = 6 + i * 157, y = 62, w = 154, h = 60 } end

local function tileRect(k)  -- k は 0 から
  return { x = 6 + k % 4 * 118, y = 134 + k // 4 * 109, w = 114, h = 105 }
end

local function cellSize() return BOARD.size // puzzle().n end

local function inside(r, x, y)
  return x >= r.x and x < r.x + r.w and y >= r.y and y < r.y + r.h
end

local function hit(rects, x, y)
  for i, r in pairs(rects) do
    if inside(r, x, y) then return i end
  end
end

local function dotAt(p, x, y, cell)
  local side = puzzle().n + 1
  return x + (p - 1) % side * cell, y + (p - 1) // side * cell
end

-- いちばん近い辺。区画の真ん中はどの辺とも言えないので、押しても何もしない
local function nearestEdge(x, y)
  local cell = cellSize()
  local best, bestDistance
  for e, pair in ipairs(ends) do
    local x1, y1 = dotAt(pair[1], BOARD.x, BOARD.y, cell)
    local x2, y2 = dotAt(pair[2], BOARD.x, BOARD.y, cell)
    local dx = math.max(x1 - x, 0, x - x2)
    local dy = math.max(y1 - y, 0, y - y2)
    local d = dx * dx + dy * dy
    if not best or d < bestDistance then best, bestDistance = e, d end
  end
  local reach = cell * 42 // 100
  if bestDistance <= reach * reach then return best end
end

-- ---- 操作 ----

local function tapMenu(x, y)
  tab = hit(TABS, x, y) or tab
  for k, number in ipairs(groups[tab]) do
    if inside(tileRect(k - 1), x, y) then return open(number) end
  end
end

-- 同じ印をもう一度付けたら消す
local function mark(e)
  if #history >= HISTORY then table.remove(history, 1) end
  history[#history + 1] = e | board[e] << 7
  board[e] = board[e] == mode and EMPTY or mode
  if inspect().finished then
    solved[puzzle().clues] = true
    history = {}
  end
end

local function undo()
  local c = table.remove(history)
  if c then board[c & 127] = c >> 7 else note = "戻せる操作はない" end
end

local function restart(wasSure)
  if wasSure then
    clearBoard()
  else
    sure = true
  end
end

local function tapPlay(x, y, wasSure)
  if inspect().finished then
    if inside(NEXT, x, y) then
      keepBoard()
      advance()
    elseif inside(LIST, x, y) then
      showMenu()
    elseif inside(AGAIN, x, y) then
      clearBoard()
      mode = LINE
    end
    return
  end
  mode = hit(MODES, x, y) or mode
  local tool = hit(TOOLS, x, y)
  if tool == 1 then undo()
  elseif tool == 2 then restart(wasSure)
  elseif tool == 3 then showMenu()
  else
    local e = nearestEdge(x, y)
    if e then mark(e) end
  end
end

-- ---- 描画 ----

local function drawButton(r, label, on)
  if on then x4.fill(r.x, r.y, r.w, r.h) else x4.frame(r.x, r.y, r.w, r.h, 2) end
  x4.textCenter(r.x, r.y, r.w, r.h, label, on and "white" or "black")
end

local function header(title)
  x4.text(8, 12, title, "black", "title")
  local battery = x4.battery()
  if battery then
    local s = "電池 " .. battery .. "%"
    x4.text(x4.W - 8 - x4.textWidth(s), 16, s)
  end
end

-- (x, y) を左上にして、大きさ n・1 区画 cell の輪を太さ t で描く。isLine(辺) が真の辺だけ
local function drawLines(n, x, y, cell, t, isLine)
  local e = 0
  for r = 0, n do
    for c = 0, n - 1 do
      e = e + 1
      if isLine(e) then x4.fill(x + c * cell - t // 2, y + r * cell - t // 2, cell + t, t) end
    end
  end
  for r = 0, n - 1 do
    for c = 0, n do
      e = e + 1
      if isLine(e) then x4.fill(x + c * cell - t // 2, y + r * cell - t // 2, t, cell + t) end
    end
  end
end

local function drawMenu()
  header("スリザーリンク")
  for i, r in ipairs(TABS) do
    local done = 0
    for _, number in ipairs(groups[i]) do
      if solved[puzzles[number].clues] then done = done + 1 end
    end
    drawButton(r, LEVEL_NAMES[i] .. " " .. done .. "/" .. #groups[i], i == tab)
  end
  for k, number in ipairs(groups[tab]) do
    local p, r = puzzles[number], tileRect(k - 1)
    x4.frame(r.x, r.y, r.w, r.h, 2)
    if solved[p.clues] then
      local cell = 84 // p.n
      drawLines(p.n, r.x + (r.w - cell * p.n) // 2, r.y + (r.h - cell * p.n) // 2, cell, 4,
        function(e) return p.answer:byte(e) == 49 end)
    else
      local below = marks[p.clues] and "途中" or p.n ~= 7 and p.n .. "×" .. p.n
      x4.textCenter(r.x, r.y + (below and 8 or 0), r.w, below and 56 or r.h, k, "black", "title")
      if below then x4.textCenter(r.x, r.y + 62, r.w, 32, below) end
    end
  end
end

local function isLine(e) return board[e] == LINE end

-- 輪の内側に網をかける。左の辺から右へ、縦の線を越えるたびに内と外が入れ替わる
local function drawInside()
  local n, cell = puzzle().n, cellSize()
  for r = 0, n - 1 do
    local within = false
    for c = 0, n - 1 do
      if isLine(cells[r * n + c + 1][3]) then within = not within end
      if within then x4.fill(BOARD.x + c * cell, BOARD.y + r * cell, cell, cell, "light") end
    end
  end
end

local function drawBoard(s)
  local n, cell = puzzle().n, cellSize()
  for i, c in ipairs(cells) do
    if c.clue then
      local x, y = BOARD.x + (i - 1) % n * cell, BOARD.y + (i - 1) // n * cell
      local bad = s.badCells[i]
      if bad then x4.fill(x + cell // 2 - 19, y + cell // 2 - 22, 38, 44) end
      -- 合った数字は細くする
      local font = count(c, LINE) == c.clue and "digitThin" or "digit"
      x4.textCenter(x, y, cell, cell, c.clue, bad and "white" or "black", font)
    end
  end
  for p = 1, #dots do
    local x, y = dotAt(p, BOARD.x, BOARD.y, cell)
    x4.fill(x - 4, y - 4, 8, 8)
  end
  drawLines(n, BOARD.x, BOARD.y, cell, 7, isLine)
  for e, value in ipairs(board) do
    if value == CROSS then
      local x1, y1 = dotAt(ends[e][1], BOARD.x, BOARD.y, cell)
      local x2, y2 = dotAt(ends[e][2], BOARD.x, BOARD.y, cell)
      local x, y = (x1 + x2) // 2, (y1 + y2) // 2
      for k = -6, 6 do
        x4.fill(x + k - 1, y + k, 3, 1)
        x4.fill(x + k - 1, y - k, 3, 1)
      end
    end
  end
  for p in pairs(s.badDots) do
    local x, y = dotAt(p, BOARD.x, BOARD.y, cell)
    x4.fill(x - 14, y - 14, 28, 28)
    x4.fill(x - 9, y - 9, 18, 18, "white")
    x4.fill(x - 4, y - 4, 8, 8)
  end
end

local function status(s)
  if sure then return "もう一度押すと、線と×を全部消す" end
  if note then return note end
  if s.over then return "数字より線が多い" end
  if s.branch then return "線が枝分かれしている" end
  if s.short then return "×が多くて、数字に足りない" end
  if s.dead then return "線が行き止まりになっている" end
  if s.closed then return "輪が途中で閉じている" end
  return "合った数字（細い字） " .. s.met .. " / " .. s.clues
end

local function title() return LEVEL_NAMES[puzzle().level] .. " " .. puzzle().index end

local function drawPlay(s)
  header(title())
  drawBoard(s)
  x4.text(8, 566, status(s))
  drawButton(MODES[LINE], "━ 線", mode == LINE)
  drawButton(MODES[CROSS], "× 印", mode == CROSS)
  for i, label in ipairs({ "戻す", "やり直し", "一覧" }) do drawButton(TOOLS[i], label, i == 2 and sure) end
end

local function drawFinished(s)
  header(title())
  drawInside()
  drawBoard(s)
  x4.textCenter(0, 546, x4.W, 50, "完成", "black", "title")
  drawButton(AGAIN, "もう一度解く")
  drawButton(NEXT, "次の問題へ")
  drawButton(LIST, "一覧")
end

-- ---- 本体から呼ばれる関数 ----

function start(saved)
  loadPuzzles()
  saved = saved or {}
  marks, solved = saved.marks or {}, saved.solved or {}
  -- 問題が増えたり並びが変わったりしてもよいように、番号ではなく数字の並びで覚える
  local found = false
  for i, p in ipairs(puzzles) do
    if p.clues == saved.current then current, found = i, true end
  end
  open(current)
  tab = saved.tab or 1
  if found then
    history = saved.history or {}
    playing = saved.playing or false
    mode = saved.mode or LINE
    sure, note = saved.sure or false, saved.note
  else
    playing = false
  end
end

function save()
  -- 解き直し始めた直後に眠っても、完成の画面に戻らないようにする
  if playing then keepBoard(solved[puzzle().clues]) end
  return {
    marks = marks, solved = solved, current = puzzle().clues, playing = playing,
    history = history, mode = mode, tab = tab, sure = sure, note = note,
  }
end

function tap(x, y)
  local wasSure = sure
  sure, note = false, nil
  if playing then tapPlay(x, y, wasSure) else tapMenu(x, y) end
end

-- 解いている間は、左: 戻す　右: 線と×の切り替え。一覧では難しさを切り替える
function button(name)
  sure, note = false, nil
  if not playing then
    tab = math.max(1, math.min(#TABS, tab + (name == "left" and -1 or 1)))
  elseif not inspect().finished then
    if name == "left" then undo() else mode = mode == LINE and CROSS or LINE end
  end
end

function draw()
  if not playing then
    x4.page("menu")
    return drawMenu()
  end
  local s = inspect()
  x4.page(s.finished and "finished" or "play")
  if s.finished then drawFinished(s) else drawPlay(s) end
end
