-- ピクロス。数字をヒントにマスを塗ると絵が出る。
-- どの絵も解は 1 つで、行か列を 1 本ずつ見るだけで解けることを PC 上の Lean で検査済み（lean/README.md）。
-- マスは 1〜100（左上から右へ）で数える。
local N = 10
local EMPTY, FILL, CROSS = 0, 1, 2
local HISTORY = 1000
local JOINED = 1 << 9  -- 1 つ前の記録と一緒に戻す印

-- ---- 問題集 ----

local puzzles = {}  -- { name, answer[マス] = 塗るなら true, rows[行] = ヒント, cols[列] = ヒント, total }

local function rowCell(r, k) return (r - 1) * N + k end
local function colCell(c, k) return (k - 1) * N + c end

-- 続けて塗るマスの数を順に並べる。1 つもなければ { 0 }
local function runs(filled, cellOf, line)
  local list, length = {}, 0
  for k = 1, N do
    if filled(cellOf(line, k)) then
      length = length + 1
    elseif length > 0 then
      list[#list + 1], length = length, 0
    end
  end
  if length > 0 or #list == 0 then list[#list + 1] = length end
  return list
end

local function loadPuzzles()
  local p
  for line in x4.read("pictures.txt"):gmatch("[^\r\n]+") do
    local name = line:match("^= (.+)$")
    if name then
      p = { name = name, answer = {}, rows = {}, cols = {}, total = 0 }
      puzzles[#puzzles + 1] = p
    else
      for ch in line:gmatch(".") do
        p.answer[#p.answer + 1] = ch == "#"
        if ch == "#" then p.total = p.total + 1 end
      end
    end
  end
  for _, q in ipairs(puzzles) do
    assert(#q.answer == N * N, "問題集が壊れています: " .. q.name)
    local filled = function(i) return q.answer[i] end
    for k = 1, N do
      q.rows[k], q.cols[k] = runs(filled, rowCell, k), runs(filled, colCell, k)
      assert(#q.rows[k] <= 4, "行のヒントが多すぎます: " .. q.name)  -- 画面の左に並ぶのは 4 つまで
    end
  end
end

-- ---- 状態 ----

local marks = {}       -- marks[絵の名前] = 途中の盤面（100 文字）。保存する
local solved = {}      -- solved[絵の名前] = true。保存する
local current = 1      -- 開いている、または最後に開いた問題
local playing = false
local board = {}       -- 開いている問題の盤面
local history = {}     -- 変える前の値を「マス | 値 << 7」と詰める。スワイプの 2 マス目からは JOINED を足す
local page = 1         -- 一覧のページ。保存する
local mode = FILL      -- 保存する
local reveal = false   -- 違うマスに印を付ける
local checked = false  -- 直前の「確認」で違うマスが見つかった
local message

local SYMBOLS = { [EMPTY] = ".", [FILL] = "#", [CROSS] = "x" }
local VALUES = { ["."] = EMPTY, ["#"] = FILL, ["x"] = CROSS }

local function puzzle() return puzzles[current] end

local function countFilled()
  local n = 0
  for i = 1, N * N do
    if board[i] == FILL then n = n + 1 end
  end
  return n
end

local function isWrong(i)
  if board[i] == EMPTY then return false end
  return (board[i] == FILL) ~= puzzle().answer[i]
end

local function finished()
  for i = 1, N * N do
    if (board[i] == FILL) ~= puzzle().answer[i] then return false end
  end
  return true
end

local function clearBoard()
  for i = 1, N * N do board[i] = EMPTY end
  history = {}
end

-- 盤面を marks に写す。完成していれば残さない。手つかずの盤面は keepEmpty のときだけ残す
local function keepBoard(keepEmpty)
  local text, touched = {}, keepEmpty
  for i = 1, N * N do
    text[i] = SYMBOLS[board[i]]
    touched = touched or board[i] ~= EMPTY
  end
  marks[puzzle().name] = touched and not finished() and table.concat(text) or nil
end

local PER_PAGE = 20
local function pages() return (#puzzles - 1) // PER_PAGE + 1 end

local function open(number)
  current, playing = number, true
  mode, reveal, message = FILL, false, nil
  clearBoard()
  local p = puzzle()
  local saved = marks[p.name]
  for i = 1, N * N do
    if saved then
      board[i] = VALUES[saved:sub(i, i)] or EMPTY
    elseif solved[p.name] and p.answer[i] then
      board[i] = FILL  -- 解いた問題は、できあがった絵を見せる
    end
  end
end

local function showMenu()
  keepBoard()
  playing, message = false, nil
  page = (current - 1) // PER_PAGE + 1
end

-- まだ解いていない次の問題へ。全部解いていたら順番に進む
local function advance()
  for k = 1, #puzzles do
    local number = (current + k - 1) % #puzzles + 1
    if not solved[puzzles[number].name] then return open(number) end
  end
  open(current % #puzzles + 1)
end

-- ---- 配置 ----

local CELL = 38
local BOARD = { x = 94, y = 172, w = CELL * N, h = CELL * N }
local MODES = { [FILL] = { x = 6, y = 604, w = 232, h = 84 }, [CROSS] = { x = 242, y = 604, w = 232, h = 84 } }
local TOOLS = {}
for i = 0, 2 do TOOLS[i + 1] = { x = 6 + i * 157, y = 706, w = 154, h = 74 } end
local AGAIN = { x = 6, y = 610, w = 468, h = 76 }
local NEXT = { x = 6, y = 700, w = 232, h = 80 }
local LIST = { x = 242, y = 700, w = 232, h = 80 }
local PREVIOUS_PAGE = { x = 6, y = 716, w = 160, h = 64 }
local NEXT_PAGE = { x = 314, y = 716, w = 160, h = 64 }

local function tileRect(k)  -- k は 0 から
  return { x = 6 + k % 4 * 118, y = 98 + k // 4 * 121, w = 114, h = 117 }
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

local function tapMenu(x, y)
  if inside(PREVIOUS_PAGE, x, y) then
    page = math.max(1, page - 1)
  elseif inside(NEXT_PAGE, x, y) then
    page = math.min(pages(), page + 1)
  end
  for k = 0, PER_PAGE - 1 do
    local number = (page - 1) * PER_PAGE + k + 1
    if number <= #puzzles and inside(tileRect(k), x, y) then return open(number) end
  end
end

-- from から step ずつ count マスに印を付ける。同じ印をもう一度付けたら消す。
-- 変えるのは最初のマスと同じ状態のマスだけなので、なぞった途中にある別の印は壊れない
local function mark(from, step, count)
  local before = board[from]
  local after = before == mode and EMPTY or mode
  for k = 0, count - 1 do
    local i = from + k * step
    if board[i] == before then
      if #history >= HISTORY then table.remove(history, 1) end
      history[#history + 1] = i | before << 7 | (k > 0 and JOINED or 0)
      board[i] = after
    end
  end
  message, reveal = nil, false
  if finished() then
    solved[puzzle().name] = true
    history = {}
  end
end

local function undo()
  message = #history == 0 and "戻せる操作はない" or nil
  repeat
    local c = table.remove(history)
    if c then board[c & 127] = c >> 7 & 3 end
  until not c or c & JOINED == 0
  reveal = false
end

local function check(wasChecked)
  local wrong = 0
  for i = 1, N * N do
    if isWrong(i) then wrong = wrong + 1 end
  end
  if wrong == 0 then
    message = "ここまで合っている"
  elseif wasChecked then
    reveal, message = true, "印のマスが違う"
  else
    checked = true
    message = "違うマスが" .. wrong .. "個。もう一度押すと場所を示す"
  end
end

local function tapPlay(x, y, wasChecked)
  if finished() then
    if inside(NEXT, x, y) then
      keepBoard()
      advance()
    elseif inside(LIST, x, y) then
      showMenu()
    elseif inside(AGAIN, x, y) then
      clearBoard()
    end
    return
  end
  if inside(BOARD, x, y) then
    return mark((y - BOARD.y) // CELL * N + (x - BOARD.x) // CELL + 1, 1, 1)
  end
  local newMode = hit(MODES, x, y)
  if newMode then mode = newMode end
  local tool = hit(TOOLS, x, y)
  if tool == 1 then undo()
  elseif tool == 2 then check(wasChecked)
  elseif tool == 3 then showMenu() end
end

-- ---- 描画 ----

local function drawButton(r, label, on, enabled)
  if on then x4.fill(r.x, r.y, r.w, r.h)
  elseif enabled ~= false then x4.frame(r.x, r.y, r.w, r.h, 2) end
  x4.textCenter(r.x, r.y, r.w, r.h, label, on and "white" or enabled == false and "half" or "black")
end

local function textRight(right, y, s, ink)
  x4.text(right - x4.textWidth(s), y, s, ink)
end

local function header(title)
  x4.text(8, 12, title, "black", "title")
  local battery = x4.battery()
  if battery then textRight(x4.W - 8, 16, "電池 " .. battery .. "%") end
end

local function drawPicture(p, x, y, dot)
  for i, on in ipairs(p.answer) do
    if on then x4.fill(x + (i - 1) % N * dot, y + (i - 1) // N * dot, dot, dot) end
  end
end

local function drawMenu()
  header("ピクロス")
  local count = 0
  for _, p in ipairs(puzzles) do
    if solved[p.name] then count = count + 1 end
  end
  x4.text(8, 62, count .. " / " .. #puzzles .. " 完成")
  for k = 0, PER_PAGE - 1 do
    local number = (page - 1) * PER_PAGE + k + 1
    local p = puzzles[number]
    if not p then break end
    local r = tileRect(k)
    x4.frame(r.x, r.y, r.w, r.h, 2)
    if solved[p.name] then
      drawPicture(p, r.x + 12, r.y + 13, 9)
    elseif marks[p.name] then
      x4.textCenter(r.x, r.y + 10, r.w, 60, number, "black", "title")
      x4.textCenter(r.x, r.y + 70, r.w, 36, "途中")
    else
      x4.textCenter(r.x, r.y, r.w, r.h, number, "black", "title")
    end
  end
  if pages() > 1 then
    drawButton(PREVIOUS_PAGE, "前へ", false, page > 1)
    drawButton(NEXT_PAGE, "次へ", false, page < pages())
    x4.textCenter(166, PREVIOUS_PAGE.y, 148, PREVIOUS_PAGE.h, page .. "/" .. pages())
  end
end

local function sameList(a, b)
  if #a ~= #b then return false end
  for i, v in ipairs(a) do
    if v ~= b[i] then return false end
  end
  return true
end

-- 今の塗り方がヒントと合っている行と列は、薄い字にする
local function drawClues()
  local filled = function(i) return board[i] == FILL end
  for k = 1, N do
    local clue = puzzle().rows[k]
    local ink = sameList(clue, runs(filled, rowCell, k)) and "half" or "black"
    local y = BOARD.y + (k - 1) * CELL + 9
    local step = #clue == 4 and 22 or 30  -- 狭いと「1 1」が「11」に見えるので、できるだけ離す
    for j, v in ipairs(clue) do textRight(BOARD.x - 6 - (#clue - j) * step, y, v, ink) end

    clue = puzzle().cols[k]
    ink = sameList(clue, runs(filled, colCell, k)) and "half" or "black"
    local x = BOARD.x + (k - 1) * CELL
    for j, v in ipairs(clue) do
      x4.text(x + (CELL - x4.textWidth(v)) // 2, BOARD.y - 26 - (#clue - j) * 22, v, ink)
    end
  end
end

local function drawBoard()
  for i = 1, N * N do
    local x, y = BOARD.x + (i - 1) % N * CELL, BOARD.y + (i - 1) // N * CELL
    if board[i] == FILL then
      x4.fill(x + 3, y + 3, CELL - 5, CELL - 5)
    elseif board[i] == CROSS then
      for k = 11, CELL - 11 do
        x4.fill(x + k - 1, y + k, 3, 1)
        x4.fill(x + k - 1, y + CELL - k, 3, 1)
      end
    end
    if reveal and isWrong(i) then
      x4.frame(x + 7, y + 7, CELL - 13, CELL - 13, 3, board[i] == FILL and "white" or "black")
    end
  end
  for k = 0, N do
    local t = k % 5 == 0 and 3 or 1
    x4.fill(BOARD.x + k * CELL - t // 2, BOARD.y - 1, t, BOARD.h + 3)
    x4.fill(BOARD.x - 1, BOARD.y + k * CELL - t // 2, BOARD.w + 3, t)
  end
end

local function drawPlay()
  header("No." .. current)
  drawClues()
  drawBoard()
  x4.text(8, 568, message or "塗った数 " .. countFilled() .. " / " .. puzzle().total)
  drawButton(MODES[FILL], "■ 塗る", mode == FILL)
  drawButton(MODES[CROSS], "× 印", mode == CROSS)
  for i, label in ipairs({ "戻す", "確認", "一覧" }) do drawButton(TOOLS[i], label) end
end

local function drawFinished()
  header("No." .. current)
  drawPicture(puzzle(), 40, 90, 40)
  x4.textCenter(0, 506, x4.W, 90, puzzle().name, "black", "large")
  drawButton(AGAIN, "もう一度解く")
  drawButton(NEXT, "次の問題へ")
  drawButton(LIST, "一覧")
end

-- 眠っている間に飾る額。下の 40px は本体の案内が重なるので空けておく
local FRAME = { x = 8, y = 8, w = 464, h = 740 }
local EDGE = 26   -- 額縁の太さ
local ART = 340   -- 絵の大きさ
local ART_X, ART_Y = (x4.W - ART) // 2, 128

-- 額縁。左上から光が当たっているように、上と左は薄く、下と右は濃くする。角は斜めに継ぐ
local function drawFrame()
  local f = FRAME
  for k = 0, EDGE - 1 do
    local solid = k < 4 or k >= EDGE - 3
    local x, y, w, h = f.x + k, f.y + k, f.w - 2 * k, f.h - 2 * k
    x4.fill(x, y, w, 1, solid and "black" or "light")
    x4.fill(x, y, 1, h, solid and "black" or "light")
    x4.fill(x, y + h - 1, w, 1, solid and "black" or "half")
    x4.fill(x + w - 1, y, 1, h, solid and "black" or "half")
  end
  for k = 0, EDGE - 1 do
    local right, bottom = f.x + f.w - 1 - k, f.y + f.h - 1 - k
    for _, x in ipairs({ f.x + k, right - 1 }) do
      x4.fill(x, f.y + k, 2, 1)
      x4.fill(x, bottom, 2, 1)
    end
  end
end

local function drawExhibit(p)
  drawFrame()
  drawPicture(p, ART_X, ART_Y, ART // N)
  x4.textCenter(0, 560, x4.W, 90, p.name, "black", "large")
end

-- ---- 本体から呼ばれる関数 ----

function start(saved)
  loadPuzzles()
  saved = saved or {}
  marks, solved = saved.marks or {}, saved.solved or {}
  -- 問題が増えたり並びが変わったりしてもよいように、番号ではなく名前で覚える
  for i, p in ipairs(puzzles) do
    if p.name == saved.current then current = i end
  end
  open(current)
  history = saved.history or {}
  playing = saved.playing or false
  mode = saved.mode or FILL
  page = math.min(saved.page or 1, pages())
end

function save()
  -- 解き直し始めた直後に眠っても、完成の画面に戻らないようにする
  if playing then keepBoard(solved[puzzle().name]) end
  return {
    marks = marks, solved = solved, current = puzzle().name,
    playing = playing, history = history, mode = mode, page = page,
  }
end

function tap(x, y)
  local wasChecked = checked
  checked = false
  if playing then tapPlay(x, y, wasChecked) else tapMenu(x, y) end
end

-- 盤面をなぞると、始点から縦か横にまっすぐ、まとめて印を付ける
function swipe(x1, y1, x2, y2)
  if not playing or finished() or not inside(BOARD, x1, y1) then return false end
  local column, row = (x1 - BOARD.x) // CELL, (y1 - BOARD.y) // CELL
  local across = math.abs(x2 - x1) >= math.abs(y2 - y1)
  local from = across and column or row
  local to = across and (x2 - BOARD.x) // CELL or (y2 - BOARD.y) // CELL
  to = math.max(0, math.min(N - 1, to))  -- 盤面の外まで行ったら、端まで
  if to == from then return false end
  checked = false
  local step = (across and 1 or N) * (to > from and 1 or -1)
  mark(row * N + column + 1, step, math.abs(to - from) + 1)
end

-- 解いている間は、左: 戻す　右: 塗ると×の切り替え。一覧ではページをめくる
function button(name)
  checked = false
  if not playing then
    page = math.max(1, math.min(pages(), page + (name == "left" and -1 or 1)))
  elseif not finished() then
    if name == "left" then undo() else mode = mode == FILL and CROSS or FILL end
  end
end

function draw()
  if not playing then
    x4.page("menu")
    drawMenu()
  elseif finished() then
    x4.page("finished")
    drawFinished()
  else
    x4.page("play")
    drawPlay()
  end
end

-- 解いた絵から 1 つを選んで飾る。まだ解いていない絵は、答えが分かってしまうので出さない
function sleep()
  local done = {}
  for _, p in ipairs(puzzles) do
    if solved[p.name] then done[#done + 1] = p end
  end
  if #done == 0 then return false end
  drawExhibit(done[math.random(#done)])
end
