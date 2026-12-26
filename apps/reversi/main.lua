-- リバーシ。AI（4 段階）と打つか、2 人で交互に打つ。
-- 盤は 64 ビットの整数 2 つで持つ。マスは 0〜63（左上から右へ）で、マス i がビット i。

-- AI が 1 手で調べてよい局面の数。1 回の呼び出しで考えるのは 1 手だけなので、かかる時間はこの数でほぼ決まる。
-- 本体での 1 手が長すぎるときは減らす。減らしても弱くなるだけで、ほかは変わらない
local NODE_LIMIT = 2000

-- ---- 盤と規則 ----

local ALL <const> = -1
local INNER <const> = 0x7E7E7E7E7E7E7E7E  -- 左右の端の列を除く。横と斜めに進むとき、隣の行へ回り込ませない
local BLACK, WHITE = 1, 2
local START = { 0x0000000810000000, 0x0000001008000000 }

-- p の番に打てるマス。8 方向とも、p から続く o を 1, 2, 4, 6 個と伸ばして、その先の空きを拾う
local function movesOf(p, o)
  local m = o & INNER
  local f = m & (p << 1)
  f = f | m & (f << 1)
  local n = m & (m << 1)
  f = f | n & (f << 2)
  local r = (f | n & (f << 2)) << 1
  f = m & (p >> 1)
  f = f | m & (f >> 1)
  n = m & (m >> 1)
  f = f | n & (f >> 2)
  r = r | (f | n & (f >> 2)) >> 1

  f = o & (p << 8)
  f = f | o & (f << 8)
  n = o & (o << 8)
  f = f | n & (f << 16)
  r = r | (f | n & (f << 16)) << 8
  f = o & (p >> 8)
  f = f | o & (f >> 8)
  n = o & (o >> 8)
  f = f | n & (f >> 16)
  r = r | (f | n & (f >> 16)) >> 8

  f = m & (p << 7)
  f = f | m & (f << 7)
  n = m & (m << 7)
  f = f | n & (f << 14)
  r = r | (f | n & (f << 14)) << 7
  f = m & (p >> 7)
  f = f | m & (f >> 7)
  n = m & (m >> 7)
  f = f | n & (f >> 14)
  r = r | (f | n & (f >> 14)) >> 7

  f = m & (p << 9)
  f = f | m & (f << 9)
  n = m & (m << 9)
  f = f | n & (f << 18)
  r = r | (f | n & (f << 18)) << 9
  f = m & (p >> 9)
  f = f | m & (f >> 9)
  n = m & (m >> 9)
  f = f | n & (f >> 18)
  r = r | (f | n & (f >> 18)) >> 9
  return r & ~(p | o)
end

-- p が b（1 ビット）に打つと返る石
local function flipsOf(p, o, b)
  local m, r = o & INNER, 0
  local f = m & (b << 1)
  if f ~= 0 then
    for _ = 1, 5 do f = f | m & (f << 1) end
    if (f << 1) & p ~= 0 then r = f end
  end
  f = m & (b >> 1)
  if f ~= 0 then
    for _ = 1, 5 do f = f | m & (f >> 1) end
    if (f >> 1) & p ~= 0 then r = r | f end
  end
  f = o & (b << 8)
  if f ~= 0 then
    for _ = 1, 5 do f = f | o & (f << 8) end
    if (f << 8) & p ~= 0 then r = r | f end
  end
  f = o & (b >> 8)
  if f ~= 0 then
    for _ = 1, 5 do f = f | o & (f >> 8) end
    if (f >> 8) & p ~= 0 then r = r | f end
  end
  f = m & (b << 7)
  if f ~= 0 then
    for _ = 1, 5 do f = f | m & (f << 7) end
    if (f << 7) & p ~= 0 then r = r | f end
  end
  f = m & (b >> 7)
  if f ~= 0 then
    for _ = 1, 5 do f = f | m & (f >> 7) end
    if (f >> 7) & p ~= 0 then r = r | f end
  end
  f = m & (b << 9)
  if f ~= 0 then
    for _ = 1, 5 do f = f | m & (f << 9) end
    if (f << 9) & p ~= 0 then r = r | f end
  end
  f = m & (b >> 9)
  if f ~= 0 then
    for _ = 1, 5 do f = f | m & (f >> 9) end
    if (f >> 9) & p ~= 0 then r = r | f end
  end
  return r
end

local function count(x)
  x = x - (x >> 1 & 0x5555555555555555)
  x = (x & 0x3333333333333333) + (x >> 2 & 0x3333333333333333)
  return (x + (x >> 4) & 0x0F0F0F0F0F0F0F0F) * 0x0101010101010101 >> 56
end

-- ---- AI ----

local CORNERS <const> = 0x8100000000000081
local EDGES <const> = 0xFF818181818181FF
local X_SQUARES <const> = 0x0042000000004200  -- 隅の斜め隣
local C_SQUARES <const> = 0x4281000000008142  -- 隅の縦横の隣
local WIN = 10000  -- 終局の石の差に掛ける。形の評価よりいつも大きい

local nodes, budget, stopped = 0, 0, false
local solving = false        -- 最後まで読んでいる
local remembered = {}        -- 浅い読みで一番よかった手。次に深く読むとき先に調べる
local stack = {}             -- 深さごとの、調べる手の並び。作り直さないよう使い回す
for i = 1, 64 do stack[i] = { bit = {}, p = {}, o = {}, moves = {}, key = {} } end

-- 終わった局面の点。p から見る
local function final(p, o) return (count(p) - count(o)) * WIN end

-- 隅から辺に沿って続く石。もう返されない
local function anchored(p)
  local s = p & CORNERS
  if s == 0 then return 0 end
  local m = p & EDGES
  for _ = 1, 6 do s = s | m & (s << 1 & ~0x0101010101010101 | s >> 1 & 0x7F7F7F7F7F7F7F7F | s << 8 | s >> 8) end
  return count(s)
end

-- p の番の局面の点。打てる場所の多さ、空きに触れている石の少なさ、隅と辺で決める
local function evaluate(p, o, mine, theirs)
  local empty = ~(p | o)
  local h = empty & INNER
  local near = empty << 8 | empty >> 8 | h << 1 | h >> 1 | h << 7 | h >> 7 | h << 9 | h >> 9
  local score = 10 * (count(mine) - count(theirs)) + 5 * (count(near & o) - count(near & p))
  if (p | o) & CORNERS ~= 0 then
    score = score + 40 * (count(p & CORNERS) - count(o & CORNERS)) + 22 * (anchored(p) - anchored(o))
  end
  local open = empty & CORNERS
  if open ~= 0 then
    local v = open << 1 | open >> 1 | open << 8 | open >> 8
    local c = v & C_SQUARES
    local x = (open << 9 | open >> 9 | open << 7 | open >> 7) & X_SQUARES
    score = score + 35 * (count(o & x) - count(p & x)) + 12 * (count(o & c) - count(p & c))
    if mine & open ~= 0 then score = score + 60 end
  end
  return score
end

-- 打つ手を先に調べたい順に取り出すための組
local GROUPS = { CORNERS, ~(CORNERS | X_SQUARES | C_SQUARES), C_SQUARES, X_SQUARES }

-- p の番の局面を depth 手先まで読む。mine は p の打てるマス
local function search(p, o, mine, depth, alpha, beta)
  if mine == 0 then
    local theirs = movesOf(o, p)
    if theirs == 0 then return final(p, o) end
    return -search(o, p, theirs, depth, -beta, -alpha)
  end
  if depth == 0 then return evaluate(p, o, mine, movesOf(o, p)) end

  local best = -math.maxinteger
  if depth <= (solving and 3 or 1) then
    for g = 1, 4 do
      local rest = mine & GROUPS[g]
      while rest ~= 0 do
        local b = rest & -rest
        rest = rest ~ b
        nodes = nodes + 1
        if nodes > budget then
          stopped = true
          return 0
        end
        local f = flipsOf(p, o, b)
        local np, no = o ~ f, p | f | b
        local v = -search(np, no, movesOf(np, no), depth - 1, -beta, -alpha)
        if stopped then return 0 end
        if v > best then
          best = v
          if v > alpha then
            if v >= beta then return v end
            alpha = v
          end
        end
      end
    end
    return best
  end

  -- 相手の打てる場所が減る手から調べる
  local s = stack[depth]
  local bits, ps, os, moves, keys = s.bit, s.p, s.o, s.moves, s.key
  local id = p * 0x9E3779B97F4A7C15 ~ o
  local first = remembered[id]
  local n, rest = 0, mine
  while rest ~= 0 do
    local b = rest & -rest
    rest = rest ~ b
    nodes = nodes + 1
    if nodes > budget then
      stopped = true
      return 0
    end
    local f = flipsOf(p, o, b)
    local np, no = o ~ f, p | f | b
    local replies = movesOf(np, no)
    local key = count(replies) + 2 * count(replies & CORNERS)
    if b == first then key = -99 elseif b & CORNERS ~= 0 then key = key - 6 end
    local i = n
    n = n + 1
    while i > 0 and keys[i] > key do
      bits[i + 1], ps[i + 1], os[i + 1], moves[i + 1], keys[i + 1] = bits[i], ps[i], os[i], moves[i], keys[i]
      i = i - 1
    end
    bits[i + 1], ps[i + 1], os[i + 1], moves[i + 1], keys[i + 1] = b, np, no, replies, key
  end
  local bestBit
  for i = 1, n do
    local v = -search(ps[i], os[i], moves[i], depth - 1, -beta, -alpha)
    if stopped then return 0 end
    if v > best then
      best, bestBit = v, bits[i]
      if v > alpha then
        if v >= beta then break end
        alpha = v
      end
    end
  end
  remembered[id] = bestBit
  return best
end

-- list の手を depth 手先まで読み、よい順の先頭に一番よい手を置く。
-- 途中で数を使い切っても、先頭（浅い読みで一番の手）を調べ終えていれば、そこまでの一番を使える
local function searchRoot(list, depth)
  local alpha, best = -math.maxinteger, nil
  for i, m in ipairs(list) do
    local v = -search(m.p, m.o, m.moves, depth - 1, -math.maxinteger, -alpha)
    if stopped then break end
    if v > alpha then alpha, best = v, i end
  end
  if best then table.insert(list, 1, table.remove(list, best)) end
  return alpha
end

local WEAK, NORMAL, STRONG, STRONGEST, PAIR = 1, 2, 3, 4, 5
local SOLVE_AT = 9        -- 空きがこれ以下なら最後まで読んでみる
local STRONG_DEPTH = 3
local BLUR = 100          -- 「ふつう」の読み違いの大きさ。増やすほど弱くなる

-- p の番の手を選び、マスの番号を返す
local function think(p, o, level)
  local list = {}
  for i = 0, 63 do
    local b = 1 << i
    if movesOf(p, o) & b ~= 0 then
      local f = flipsOf(p, o, b)
      local m = { cell = i, bit = b, gain = count(f), p = o ~ f, o = p | f | b }
      m.moves = movesOf(m.p, m.o)
      table.insert(list, math.random(#list + 1), m)  -- 同じ点の手は、毎回違うものを選ぶ
    end
  end
  nodes, stopped, solving, remembered = #list, false, false, {}

  if level == WEAK then
    -- 先を読まず、たくさん返る手を選ぶ。隅だけは知っている
    local best, chosen = -math.huge, nil
    for _, m in ipairs(list) do
      local v = m.gain + math.random(0, 3)
      if m.bit & CORNERS ~= 0 then v = v + 6 end
      if v > best then best, chosen = v, m end
    end
    return chosen.cell
  end
  if #list == 1 then return list[1].cell end

  if level == NORMAL then
    -- 打った直後の形だけを見る。点をぼかすので、差の小さい手はよく取り違え、隅を渡すような損もたまにする
    local best, chosen = -math.huge, nil
    for _, m in ipairs(list) do
      local v = math.random(0, BLUR) - search(m.p, m.o, m.moves, 0, -math.maxinteger, math.maxinteger)
      if v > best then best, chosen = v, m end
    end
    return chosen.cell
  end

  local left = 64 - count(p | o)
  if level == STRONG then
    budget = NODE_LIMIT
    for depth = 1, math.min(STRONG_DEPTH, left) do
      if not stopped then searchRoot(list, depth) end
    end
    return list[1].cell
  end

  for depth = 1, left do
    if depth == 3 and left <= SOLVE_AT then
      budget, solving = NODE_LIMIT * 3 // 4, true
      searchRoot(list, left)
      if not stopped then break end
      stopped, solving, remembered = false, false, {}
    end
    budget = NODE_LIMIT
    searchRoot(list, depth)
    if stopped then break end
  end
  return list[1].cell
end

-- ---- 状態 ----

local LEVELS = { "よわい", "ふつう", "つよい", "最強", "2人で" }
local SIDES = { "黒", "白" }

local settings = { level = NORMAL, human = BLACK }  -- 次に始める対局。保存する
local records = {}     -- records[強さ] = { 勝ち, 負け, 引き分け }。保存する
local game             -- { level, human, moves = 打ったマスの並び }。保存する
local playing = false  -- 保存する
local hints = true     -- 打てる場所の印。保存する
local message          -- 打てない所を押したときなどの知らせ。保存する

-- game.moves から作り直せるので、保存しない
local discs = { 0, 0 }
local turn, finished = BLACK, false
local last = {}        -- last[黒か白] = その色が最後に打った { bit, flips }
local passed = false   -- 直前に打った側が、続けて打つ番になっている

local function legal() return movesOf(discs[turn], discs[3 - turn]) end
local function versus() return game.level ~= PAIR end
local function humanTurn() return not versus() or turn == game.human end

local function resetBoard()
  discs = { START[1], START[2] }
  turn, finished, last, passed = BLACK, false, {}, false
end

-- 打って手番を進める。打てない側の番は飛ばす。
-- ただし AI の相手をしている人が打てないときは、気づけるように「パスする」を押すまで待つ
local function place(cell)
  local p, o, b = turn, 3 - turn, 1 << cell
  local flips = flipsOf(discs[p], discs[o], b)
  discs[p], discs[o] = discs[p] | flips | b, discs[o] ~ flips
  last[p] = { bit = b, flips = flips }
  local black = movesOf(discs[BLACK], discs[WHITE]) ~= 0
  local white = movesOf(discs[WHITE], discs[BLACK]) ~= 0
  finished = not (black or white)
  passed = false
  turn = o
  if not finished and legal() == 0 and not (versus() and o == game.human) then
    turn, passed = p, true
  end
end

-- 人がパスしたことは記録しなくても、次に打ったのが誰かで分かる
local function replayMove(cell)
  if not finished and legal() == 0 then turn = 3 - turn end
  if finished or cell < 0 or cell > 63 or legal() & 1 << cell == 0 then return false end
  place(cell)
  return true
end

local function rebuild(length)
  local moves = game.moves
  resetBoard()
  game.moves = {}
  for i = 1, length do
    if not replayMove(moves[i]) then break end
    game.moves[i] = moves[i]
  end
end

local function play(cell)
  place(cell)
  game.moves[#game.moves + 1] = cell
  if finished and versus() then
    local diff = count(discs[game.human]) - count(discs[3 - game.human])
    local r = records[game.level]
    local i = diff > 0 and 1 or diff < 0 and 2 or 3
    r[i] = r[i] + 1
  end
end

-- AI の番なら 1 手打つ。相手が打てなくなって続けて打つときは、次の「パスする」で打つ
local function reply()
  if finished or humanTurn() then return end
  play(think(discs[turn], discs[3 - turn], game.level))
  print("reversi: " .. nodes .. " nodes")  -- 本体で時間と比べて NODE_LIMIT を決めるため
end

local function newGame(level, human)
  game = { level = level, human = human, moves = {} }
  playing, message = true, nil
  resetBoard()
  reply()
end

local function mustPass() return not finished and humanTurn() and legal() == 0 end

local function pass()
  turn = 3 - turn
  message = nil
  reply()
end

-- 自分が選べる局面まで戻す。AI の手だけを戻すことはしない
local function undo()
  local moves = game.moves
  for length = #moves - 1, 0, -1 do
    rebuild(length)
    if humanTurn() and legal() ~= 0 then
      message = nil
      return
    end
    game.moves = moves
  end
  rebuild(#moves)
  message = "これより前には戻せない"
end

-- ---- 配置 ----

local CELL = 56
local BOARD = { x = 16, y = 150, w = CELL * 8, h = CELL * 8 }
local PANELS = { { x = 6, y = 58, w = 232, h = 76 }, { x = 242, y = 58, w = 232, h = 76 } }
local PASS = { x = 6, y = 646, w = 468, h = 54 }
local TOOLS = {}
for i = 0, 2 do TOOLS[i + 1] = { x = 6 + i * 157, y = 712, w = 154, h = 72 } end
local AGAIN = { x = 6, y = 712, w = 232, h = 72 }
local MENU = { x = 242, y = 712, w = 232, h = 72 }

local LEVEL_BUTTONS = {}
for i = 0, 4 do LEVEL_BUTTONS[i + 1] = { x = 6 + i * 95, y = 98, w = 88, h = 72 } end
local SIDE_BUTTONS = { { x = 6, y = 226, w = 232, h = 72 }, { x = 242, y = 226, w = 232, h = 72 } }
local NEW = { x = 6, y = 330, w = 468, h = 80 }
local CONTINUE = { x = 6, y = 422, w = 468, h = 80 }

local function inside(r, x, y)
  return x >= r.x and x < r.x + r.w and y >= r.y and y < r.y + r.h
end

local function hit(rects, x, y)
  for i, r in ipairs(rects) do
    if inside(r, x, y) then return i end
  end
end

-- ---- 操作 ----

local function resumable() return game and not finished and #game.moves > 0 end

local function tapMenu(x, y)
  settings.level = hit(LEVEL_BUTTONS, x, y) or settings.level
  if settings.level ~= PAIR then settings.human = hit(SIDE_BUTTONS, x, y) or settings.human end
  if inside(NEW, x, y) then
    newGame(settings.level, settings.human)
  elseif resumable() and inside(CONTINUE, x, y) then
    playing = true
  end
end

local function showMenu() playing, message = false, nil end

local function toggleHints() hints, message = not hints, nil end

local function tapPlay(x, y)
  if finished then
    if inside(AGAIN, x, y) then newGame(game.level, game.human)
    elseif inside(MENU, x, y) then showMenu() end
    return
  end
  local tool = hit(TOOLS, x, y)
  if tool == 1 then undo()
  elseif tool == 2 then toggleHints()
  elseif tool == 3 then showMenu()
  elseif mustPass() then
    if inside(PASS, x, y) then pass() end
  elseif inside(BOARD, x, y) then
    local cell = (y - BOARD.y) // CELL * 8 + (x - BOARD.x) // CELL
    if legal() & 1 << cell == 0 then
      message = "そこには打てない"
    else
      message = nil
      play(cell)
      reply()
    end
  end
end

-- ---- 描画 ----

local function drawButton(r, label, on, enabled)
  if on then x4.fill(r.x, r.y, r.w, r.h)
  elseif enabled ~= false then x4.frame(r.x, r.y, r.w, r.h, 2) end
  x4.textCenter(r.x, r.y, r.w, r.h, label, on and "white" or enabled == false and "half" or "black")
end

local function textRight(right, y, s, ink, font)
  x4.text(right - x4.textWidth(s, font), y, s, ink, font)
end

local function header(title)
  x4.text(8, 12, title, "black", "title")
  local battery = x4.battery()
  if battery then textRight(x4.W - 8, 16, "電池 " .. battery .. "%") end
end

-- 半径ごとの、円の各段の幅の半分
local circles = {}
local function drawCircle(cx, cy, r, ink)
  local rows = circles[r]
  if not rows then
    rows = {}
    for dy = 0, r - 1 do rows[dy] = math.floor(math.sqrt(r * r - (dy + 0.5) ^ 2) + 0.5) end
    circles[r] = rows
  end
  for dy = 0, r - 1 do
    local half = rows[dy]
    x4.fill(cx - half, cy + dy, half * 2, 1, ink)
    x4.fill(cx - half, cy - dy - 1, half * 2, 1, ink)
  end
end

local function drawDisc(cx, cy, r, side)
  drawCircle(cx, cy, r)
  if side == WHITE then drawCircle(cx, cy, r - 3, "white") end
end

-- 石の上の印。色は石と反対にする
local function drawMark(cx, cy, side, kind)
  local ink, back = side == BLACK and "white" or "black", side == BLACK and "black" or "white"
  if kind == "placed" then
    x4.fill(cx - 10, cy - 10, 20, 20, ink)
  elseif kind == "returned" then  -- 打った石が、相手の次の手で返された
    x4.fill(cx - 10, cy - 10, 20, 20, ink)
    x4.fill(cx - 7, cy - 7, 14, 14, back)
  else
    drawCircle(cx, cy, 7, ink)
  end
end

-- 黒と白の最後の 1 手ずつについて、打った石と返った石に印を付ける
local function markOf(b, side)
  local mine, other = last[side], last[3 - side]
  if mine and mine.bit == b then return "placed" end
  if other and other.bit == b then return "returned" end
  if mine and mine.flips & b ~= 0 then return "flipped" end
end

local function drawBoard()
  for k = 0, 8 do
    local t = (k == 0 or k == 8) and 4 or 2
    x4.fill(BOARD.x + k * CELL - t // 2, BOARD.y - 2, t, BOARD.h + 4)
    x4.fill(BOARD.x - 2, BOARD.y + k * CELL - t // 2, BOARD.w + 4, t)
  end
  local open = hints and not finished and humanTurn() and legal() or 0
  for i = 0, 63 do
    local b = 1 << i
    local x, y = BOARD.x + i % 8 * CELL + CELL // 2, BOARD.y + i // 8 * CELL + CELL // 2
    local side = discs[BLACK] & b ~= 0 and BLACK or discs[WHITE] & b ~= 0 and WHITE
    if side then
      drawDisc(x, y, 24, side)
      local kind = markOf(b, side)
      if kind then drawMark(x, y, side, kind) end
    elseif open & b ~= 0 then
      drawCircle(x, y, 7)
      drawCircle(x, y, 5, "white")
    end
  end
end

local function nameOf(side)
  if not versus() then return side == BLACK and "先手" or "後手" end
  return side == game.human and "あなた" or LEVELS[game.level]
end

local function drawPanels()
  for side, r in ipairs(PANELS) do
    x4.frame(r.x, r.y, r.w, r.h, not finished and side == turn and 6 or 1)
    drawDisc(r.x + 38, r.y + r.h // 2, 22, side)
    x4.text(r.x + 70, r.y + 27, nameOf(side))
    local n = count(discs[side])
    x4.text(r.x + r.w - 16 - x4.textWidth(n, "digit"), r.y + 19, n, "black", "digit")
  end
end

local function status()
  local who = versus() and "あなたの番" or SIDES[turn] .. "の番"
  if mustPass() then return "あなたは打てる場所がない" end
  if message then return message end
  if passed then
    return (versus() and "相手は" or SIDES[3 - turn] .. "は") .. "打てずパス。続けて" .. who
  end
  return who
end

local function drawLegend()
  local x = 24
  for _, item in ipairs({ { "placed", "打った" }, { "flipped", "返った" }, { "returned", "打って返された" } }) do
    drawDisc(x, 676, 18, BLACK)
    drawMark(x, 676, BLACK, item[1])
    x4.text(x + 24, 667, item[2])
    x = x + 24 + x4.textWidth(item[2]) + 32
  end
end

local function drawPlay()
  header(versus() and "AI " .. LEVELS[game.level] or "2人で対局")
  drawPanels()
  drawBoard()
  x4.text(8, 616, status())
  if mustPass() then
    drawButton(PASS, "パスして相手の番へ", true)
  elseif #game.moves > 0 then
    drawLegend()
  end
  drawButton(TOOLS[1], "戻す")
  drawButton(TOOLS[2], hints and "印 あり" or "印 なし", hints)
  drawButton(TOOLS[3], "メニュー")
end

local function recordText(level)
  local r = records[level]
  return r[1] .. "勝 " .. r[2] .. "敗 " .. r[3] .. "分"
end

local function drawFinished()
  header(versus() and "AI " .. LEVELS[game.level] or "2人で対局")
  drawPanels()
  drawBoard()
  local black, white = count(discs[BLACK]), count(discs[WHITE])
  local winner = black > white and BLACK or white > black and WHITE
  local text = "引き分け"
  if winner then
    text = not versus() and SIDES[winner] .. "の勝ち" or winner == game.human and "あなたの勝ち" or "あなたの負け"
  end
  x4.textCenter(0, 612, x4.W, 50, text, "black", "title")
  if versus() then x4.textCenter(0, 666, x4.W, 30, "「" .. LEVELS[game.level] .. "」に " .. recordText(game.level)) end
  drawButton(AGAIN, "もう一度")
  drawButton(MENU, "メニュー")
end

local function drawMenu()
  header("リバーシ")
  x4.text(8, 68, "相手")
  for i, r in ipairs(LEVEL_BUTTONS) do drawButton(r, LEVELS[i], settings.level == i) end
  local alone = settings.level ~= PAIR
  if alone then
    x4.text(8, 196, "あなた")
    for i, r in ipairs(SIDE_BUTTONS) do
      drawButton(r, ({ "先手（黒）", "後手（白）" })[i], settings.human == i)
    end
  else
    x4.textCenter(0, 226, x4.W, 72, "黒が先手。交互に打つ")
  end
  drawButton(NEW, "新しく始める")
  if resumable() then
    drawButton(CONTINUE, "続きから（" .. (versus() and "AI " or "") .. LEVELS[game.level] .. "、" .. #game.moves .. "手まで）")
  end

  x4.text(8, 524, "AI との成績")
  x4.fill(8, 556, x4.W - 16, 2)
  for i, label in ipairs({ "勝ち", "負け", "引き分け" }) do textRight(100 + i * 122, 566, label) end
  for level = WEAK, STRONGEST do
    local y = 566 + level * 46
    x4.text(8, y, LEVELS[level])
    for i = 1, 3 do textRight(100 + i * 122, y, records[level][i]) end
  end
end

-- ---- 本体から呼ばれる関数 ----

-- 3 段階だったころの保存を直す。間に「ふつう」を足したので、昔の「ふつう」以上は 1 つずつ上がる
local function upgrade(saved)
  if not saved.records or #saved.records ~= 3 then return end
  table.insert(saved.records, NORMAL, { 0, 0, 0 })
  for _, t in ipairs({ saved.settings, saved.game }) do
    if t.level >= NORMAL then t.level = t.level + 1 end
  end
end

function start(saved)
  saved = saved or {}
  upgrade(saved)
  settings = saved.settings or settings
  records = saved.records or { { 0, 0, 0 }, { 0, 0, 0 }, { 0, 0, 0 }, { 0, 0, 0 } }
  if saved.hints ~= nil then hints = saved.hints end
  game = saved.game
  if game then
    rebuild(#game.moves)
    playing, message = saved.playing, saved.message
    reply()  -- 普段は人の番で保存しているので、何もしない
  end
end

function save()
  return { settings = settings, records = records, hints = hints, game = game, playing = playing, message = message }
end

function tap(x, y)
  if playing then tapPlay(x, y) else tapMenu(x, y) end
end

-- 対局中は、左: 戻す　右: 打てる場所の印のあり・なし（打てる場所がなければパス）
function button(name)
  if not playing or finished then return end
  if name == "left" then undo()
  elseif mustPass() then pass()
  else toggleHints() end
end

function draw()
  if not playing then
    x4.page("menu")
    drawMenu()
  elseif finished then
    x4.page("finished")
    drawFinished()
  else
    x4.page("play")
    drawPlay()
  end
end
