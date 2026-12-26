-- 倉庫番。荷物を選んで行き先をタップすると、回り込みも含めて最少の回数で押す。
-- 面は tools/sokoban/ の gen.py と pick.py が作り、check.py が解けることと最少の押し回数を確かめたもの。
-- マスは左上から右へ 1, 2, 3... と数える。面のまわりは必ず壁なので、となりのマスは範囲を外れない。
local HISTORY = 7500   -- 開いている面で戻せる操作の数。1 つ 5 バイトなので、保存は 38KB まで
local KEEP = 80        -- ほかの面へ移ったときに残す数。40 面で 16KB まで

-- ---- 面 ----

local levels = {}  -- { id, best = 最少の押し回数, w, h, map = 全部の行をつなげた文字列 }

local function loadLevels()
  local level
  for line in x4.read("levels.txt"):gmatch("[^\r\n]+") do
    local id, best = line:match("^= (%w+) (%d+)$")
    if id then
      level = { id = id, best = math.tointeger(tonumber(best)), w = 0, h = 0, map = "" }
      levels[#levels + 1] = level
    else
      level.w, level.h, level.map = #line, level.h + 1, level.map .. line
    end
  end
  for _, l in ipairs(levels) do
    assert(#l.map == l.w * l.h and l.w <= 10 and l.h <= 11, "面のデータが壊れています: " .. l.id)
  end
end

-- ---- 状態 ----

local solved = {}      -- solved[面の id] = 自分の最少の押し回数。保存する
local boards = {}      -- boards[面の id] = 途中の盤面（packBoard の形）。保存する
local current = 1      -- 開いている、または最後に開いた面
local playing = false
local page = 1         -- 一覧のページ。保存する

local player, boxes    -- 人のマス、boxes[マス] = true
local pushes = 0
local history = {}     -- 操作を packStep の形で並べる
local at = 0           -- history のうち、今の盤面までに済んだ数。これより後は「進める」で使う
local prior            -- 「最初から」を押す前の { player, boxes, pushes }。戻せるように残す
local selected         -- 選んでいる荷物のマス
local message

-- 開いている面について、open で計算しておくもの
local floor, goals = {}, {}  -- floor[マス] / goals[マス] = true
local dirs = {}              -- となりのマスへの差
local dead = {}              -- 荷物をここに置くと、どの目標にも届かなくなるマス
local reach                  -- 選んだ荷物の行き先。reach[マス] = { count = 押す回数, player = 押した後の人のマス }

local function level() return levels[current] end

local function startBoard()
  local list, man = {}, nil
  for i = 1, #level().map do
    local c = level().map:sub(i, i)
    if c == "$" or c == "*" then list[i] = true
    elseif c == "@" or c == "+" then man = i end
  end
  return man, list
end

local function finished()
  for i in pairs(boxes) do
    if not goals[i] then return false end
  end
  return true
end

-- 目標から荷物を引いて戻れるマスを調べ、残りを dead にする。人が回り込めるかは考えないので、
-- 本当は届くマスを dead と間違えることはない
local function findDead()
  local alive, todo = {}, {}
  for g in pairs(goals) do alive[g], todo[#todo + 1] = true, g end
  local k = 1
  while todo[k] do
    for _, d in ipairs(dirs) do
      local to = todo[k] + d
      if floor[to] and floor[to + d] and not alive[to] then alive[to], todo[#todo + 1] = true, to end
    end
    k = k + 1
  end
  dead = {}
  for i in pairs(floor) do dead[i] = not alive[i] or nil end
end

-- この荷物は、まわりの荷物をどう動かしても二度と動かないか。fixed は動かないと仮定して調べている荷物
local function frozen(box, fixed)
  fixed[box] = true
  for _, d in ipairs({ 1, level().w }) do
    local a, b = box - d, box + d
    local blocked = not floor[a] or not floor[b] or fixed[a] or fixed[b] or dead[a] and dead[b]
      or boxes[a] and frozen(a, fixed) or boxes[b] and frozen(b, fixed)
    if not blocked then
      fixed[box] = nil
      return false
    end
  end
  return true
end

-- 確かに解けなくなったときだけ true。詰んでいても気づかないことはある
local function stuck()
  for box in pairs(boxes) do
    if dead[box] or not goals[box] and frozen(box, {}) then return true end
  end
  return false
end

-- from から荷物を押さずに歩けるマス。荷物 moving だけは box のマスにあるとみなす
local function walkable(from, moving, box)
  local seen, todo, k = { [from] = true }, { from }, 1
  while todo[k] do
    for _, d in ipairs(dirs) do
      local to = todo[k] + d
      if floor[to] and not seen[to] and to ~= box and (not boxes[to] or to == moving) then
        seen[to], todo[#todo + 1] = true, to
      end
    end
    k = k + 1
  end
  return seen
end

-- 荷物 moving だけを押して運べるマスを、押す回数の少ない順に調べる
local function findReach(moving)
  local found, pushed, areas = {}, {}, {}
  local todo, k = { { box = moving, player = player, count = 0 } }, 1
  while todo[k] do
    local s = todo[k]
    local list = areas[s.box] or {}
    areas[s.box] = list
    local area
    for _, a in ipairs(list) do
      if a[s.player] then area = a end
    end
    if not area then
      area = walkable(s.player, moving, s.box)
      list[#list + 1] = area
    end
    for n, d in ipairs(dirs) do
      local to, key = s.box + d, s.box * 4 + n
      if area[s.box - d] and not pushed[key] and floor[to] and (not boxes[to] or to == moving) then
        pushed[key] = true
        todo[#todo + 1] = { box = to, player = s.box, count = s.count + 1 }
        if to ~= moving and not found[to] then found[to] = todo[#todo] end
      end
    end
    k = k + 1
  end
  return next(found) and found or nil
end

-- ---- 保存の形 ----

-- 人の前後、荷物の前後（歩いただけなら 0）、押した回数を 5 バイトに詰める。マスは 110 まで、回数は 252 まで
local function packStep(from, to, boxFrom, boxTo, count)
  return from | to << 7 | boxFrom << 14 | boxTo << 21 | count << 28
end

local function packBoxes(list)
  local text = {}
  for i = 1, #level().map do
    if list[i] then text[#text + 1] = string.char(i) end
  end
  return table.concat(text)
end

local function unpackBoxes(text)
  local list = {}
  for k = 1, #text do list[text:byte(k)] = true end
  return list
end

local function packBoard(first, last)
  local steps = {}
  for k = first, last do steps[#steps + 1] = string.pack("<I5", history[k]) end
  return {
    player = player, boxes = packBoxes(boxes), pushes = pushes, history = table.concat(steps), at = at - first + 1,
    prior = prior and { player = prior.player, boxes = packBoxes(prior.boxes), pushes = prior.pushes },
  }
end

local function unpackBoard(b)
  player, boxes, pushes, at = b.player, unpackBoxes(b.boxes), b.pushes, b.at
  prior = b.prior and { player = b.prior.player, boxes = unpackBoxes(b.prior.boxes), pushes = b.prior.pushes }
  history = {}
  for k = 1, #b.history // 5 do history[k] = string.unpack("<I5", b.history, k * 5 - 4) end
end

-- ---- 面の出入り ----

local PER_PAGE = 20
local function pages() return (#levels - 1) // PER_PAGE + 1 end

local function select(box)
  selected, reach = box, box and findReach(box)
end

local function clearBoard()
  player, boxes = startBoard()
  pushes, history, at, prior = 0, {}, 0, nil
end

local function open(number)
  current, playing, message = number, true, nil
  select(nil)
  floor, goals = {}, {}
  local l = level()
  for i = 1, #l.map do
    local c = l.map:sub(i, i)
    floor[i] = c ~= "#" and c ~= "-" or nil
    goals[i] = (c == "." or c == "*" or c == "+") or nil
  end
  dirs = { 1, -1, l.w, -l.w }
  findDead()
  if boards[l.id] then unpackBoard(boards[l.id]) else clearBoard() end
end

-- 開いている面を boards に写す。手つかず・最初からにしたまま・完成した面は残さない
local function keepBoard()
  boards[level().id] = not prior and at > 0 and not finished() and packBoard(math.max(1, at - KEEP + 1), at) or nil
end

local function showMenu()
  keepBoard()
  select(nil)
  playing, message = false, nil
  page = (current - 1) // PER_PAGE + 1
end

-- まだ解いていない次の面へ。全部解いていたら順番に進む
local function advance()
  keepBoard()
  for k = 1, #levels do
    local number = (current + k - 1) % #levels + 1
    if not solved[levels[number].id] then return open(number) end
  end
  open(current % #levels + 1)
end

-- ---- 配置 ----

local AREA = { x = 5, y = 100, w = 470, h = 520 }
local TOOLS = {}
for i = 0, 3 do TOOLS[i + 1] = { x = 6 + i * 118, y = 700, w = 114, h = 80 } end
local AGAIN = { x = 6, y = 626, w = 468, h = 66 }
local NEXT = { x = 6, y = 700, w = 232, h = 80 }
local LIST = { x = 242, y = 700, w = 232, h = 80 }
local PREVIOUS_PAGE = { x = 6, y = 716, w = 160, h = 64 }
local NEXT_PAGE = { x = 314, y = 716, w = 160, h = 64 }

-- 盤面の置き場所。1 マスは 47〜58px
local function place()
  local l = level()
  local size = math.min(58, AREA.w // l.w, AREA.h // l.h)
  return AREA.x + (AREA.w - size * l.w) // 2, AREA.y + (AREA.h - size * l.h) // 2, size
end

local function tileRect(k)  -- k は 0 から
  return { x = 6 + k % 4 * 118, y = 98 + k // 4 * 121, w = 114, h = 117 }
end

local function inside(r, x, y)
  return x >= r.x and x < r.x + r.w and y >= r.y and y < r.y + r.h
end

local function hit(rects, x, y)
  for i, r in ipairs(rects) do
    if inside(r, x, y) then return i end
  end
end

-- ---- 操作 ----

local function record(step)
  if prior then history, at, prior = {}, 0, nil end
  for k = #history, at + 1, -1 do history[k] = nil end
  if at >= HISTORY then
    -- 1 つずつ詰めると毎回全部動かすことになるので、まとめて捨てる
    table.move(history, 501, at, 1)
    for k = at, at - 499, -1 do history[k] = nil end
    at = at - 500
  end
  at = at + 1
  history[at] = step
end

local function apply(from, to, count)
  if from > 0 then boxes[from], boxes[to] = nil, true end
  pushes = pushes + count
end

local function undo()
  select(nil)
  message = nil
  if prior then
    player, boxes, pushes, prior = prior.player, prior.boxes, prior.pushes, nil
  elseif at > 0 then
    local s = history[at]
    player, at = s & 127, at - 1
    apply(s >> 21 & 127, s >> 14 & 127, -(s >> 28))
  else
    message = "戻せる操作はない"
  end
end

local function redo()
  select(nil)
  message = nil
  if not prior and at < #history then
    at = at + 1
    local s = history[at]
    player = s >> 7 & 127
    apply(s >> 14 & 127, s >> 21 & 127, s >> 28)
  else
    message = "進める操作はない"
  end
end

local function restart()
  select(nil)
  if prior or at == 0 then
    message = "最初の形になっている"
    return
  end
  prior = { player = player, boxes = boxes, pushes = pushes }
  player, boxes = startBoard()
  pushes, message = 0, "「戻す」で元の形に戻せる"
end

local function push(box)
  local r = reach[box]
  record(packStep(player, r.player, selected, box, r.count))
  apply(selected, box, r.count)
  player = r.player
  select(nil)
  if finished() then
    local id = level().id
    solved[id] = math.min(solved[id] or pushes, pushes)
    history, at = {}, 0
  end
end

local function tapCell(i)
  message = nil
  if boxes[i] then
    if i == selected then return select(nil) end
    select(i)
    if not reach then
      select(nil)
      message = "この荷物は今は動かせない"
    end
  elseif selected then
    -- 行き先を外したときに歩くと、押し間違いに気づきにくい。選ぶのをやめるだけにする
    if reach[i] then return push(i) end
    select(nil)
    message = floor[i] and "そこへは運べない" or nil
  elseif floor[i] and i ~= player then
    if walkable(player)[i] then
      record(packStep(player, i, 0, 0, 0))
      player = i
    else
      message = "そこへは歩いて行けない"
    end
  end
end

local function tapPlay(x, y)
  if finished() then
    if inside(NEXT, x, y) then advance()
    elseif inside(LIST, x, y) then showMenu()
    elseif inside(AGAIN, x, y) then clearBoard() end
    return
  end
  local left, top, size = place()
  local column, row = (x - left) // size, (y - top) // size
  if column >= 0 and column < level().w and row >= 0 and row < level().h then
    return tapCell(row * level().w + column + 1)
  end
  local tool = hit(TOOLS, x, y)
  if tool == 1 then undo()
  elseif tool == 2 then redo()
  elseif tool == 3 then restart()
  elseif tool == 4 then showMenu()
  else
    select(nil)
    message = nil
  end
end

local function tapMenu(x, y)
  if inside(PREVIOUS_PAGE, x, y) then
    page = math.max(1, page - 1)
  elseif inside(NEXT_PAGE, x, y) then
    page = math.min(pages(), page + 1)
  end
  for k = 0, PER_PAGE - 1 do
    local number = (page - 1) * PER_PAGE + k + 1
    if number <= #levels and inside(tileRect(k), x, y) then return open(number) end
  end
end

-- ---- 描画 ----

local function drawButton(r, label, enabled)
  if enabled ~= false then x4.frame(r.x, r.y, r.w, r.h, 2) end
  x4.textCenter(r.x, r.y, r.w, r.h, label, enabled == false and "half" or "black")
end

local function textRight(right, y, s, ink)
  x4.text(right - x4.textWidth(s), y, s, ink)
end

local function header(title)
  x4.text(8, 12, title, "black", "title")
  local battery = x4.battery()
  if battery then textRight(x4.W - 8, 16, "電池 " .. battery .. "%") end
end

local function disc(cx, cy, r, ink)
  local from, half = -r, nil
  for dy = -r, r + 1 do
    local w = dy <= r and math.floor(math.sqrt(r * r + r - dy * dy)) or -1
    if w ~= half then  -- 幅が同じ行はまとめて塗る
      if half then x4.fill(cx - half, cy + from, half * 2, dy - from, ink) end
      from, half = dy, w
    end
  end
end

local function drawGoal(x, y, size)
  local cx, cy = x + size // 2, y + size // 2
  disc(cx, cy, 12)
  disc(cx, cy, 8, "white")
end

local function drawBox(x, y, size, onGoal, isSelected)
  local m = isSelected and 1 or 5
  local w = size - m * 2
  if isSelected then
    x4.fill(x + m, y + m, w, w)
    x4.fill(x + 7, y + 7, size - 14, size - 14, "white")
    x4.fill(x + 11, y + 11, size - 22, size - 22)
    if onGoal then disc(x + size // 2, y + size // 2, 7, "white") end
    return
  end
  x4.fill(x + m, y + m, w, w)
  if onGoal then
    -- 目標に乗った荷物は黒く塗り、下の目標の輪を白く抜く
    disc(x + size // 2, y + size // 2, 12, "white")
    disc(x + size // 2, y + size // 2, 8)
  else
    x4.fill(x + m + 4, y + m + 4, w - 8, w - 8, "white")
    for k = m + 4, size - m - 5 do
      x4.fill(x + k - 1, y + k, 4, 1)
      x4.fill(x + size - k - 3, y + k, 4, 1)
    end
  end
end

local function drawPlayer(x, y, size)
  local cx, u = x + size // 2, size // 2 - 4
  disc(cx, y + 5 + u // 2, u // 2)
  local top, bottom = y + 7 + u, y + size - 5
  x4.fill(cx - u + 6, top, (u - 6) * 2, bottom - top)
  x4.fill(cx - u + 3, top + 3, (u - 3) * 2, bottom - top - 3)
end

local function drawWall(x, y, i)
  local l, _, _, size = level(), place()
  x4.fill(x, y, size, size, "half")
  -- 床との境だけ線を引く
  local t = 3
  if floor[i - 1] and (i - 1) % l.w > 0 then x4.fill(x, y, t, size) end
  if floor[i + 1] and i % l.w > 0 then x4.fill(x + size - t, y, t, size) end
  if floor[i - l.w] then x4.fill(x, y, size, t) end
  if floor[i + l.w] then x4.fill(x, y + size - t, size, t) end
end

local function drawBoard()
  local left, top, size = place()
  local l = level()
  for i = 1, #l.map do
    local x, y = left + (i - 1) % l.w * size, top + (i - 1) // l.w * size
    if floor[i] then
      -- 4 マスとも床なら、その角に点を打つ。マスの数を目で数えられるようにする
      if floor[i - 1] and floor[i - l.w] and floor[i - l.w - 1] then x4.fill(x - 1, y - 1, 3, 3) end
      if reach and reach[i] then
        x4.frame(x + 4, y + 4, size - 8, size - 8, 2)
        if i ~= player and not goals[i] then disc(x + size // 2, y + size // 2, 5) end
      end
      if goals[i] and i ~= player then drawGoal(x, y, size) end
      if boxes[i] then drawBox(x, y, size, goals[i], i == selected) end
      if i == player then
        drawPlayer(x, y, size)
        if goals[i] then disc(x + size // 2, y + size - 14, 5, "white") end
      end
    elseif l.map:sub(i, i) == "#" then
      drawWall(x, y, i)
    end
  end
end

local function counts()
  local mine = solved[level().id]
  return "最少 " .. level().best .. (mine and "　自分 " .. mine or "")
end

local function drawPlay()
  header("No." .. current)
  x4.text(8, 62, "押した回数 " .. pushes)
  textRight(x4.W - 8, 62, counts())
  drawBoard()
  local text = message
  if not text then
    if selected then text = "印のマスから行き先を選ぶ"
    elseif stuck() then text = "もう解けない形。「戻す」で直せる"
    elseif pushes == 0 then text = "荷物をタップ、次に行き先をタップ" end
  end
  if text then x4.textCenter(0, 634, x4.W, 50, text) end
  drawButton(TOOLS[1], "戻す", prior ~= nil or at > 0)
  drawButton(TOOLS[2], "進める", not prior and at < #history)
  drawButton(TOOLS[3], "最初から", not prior and at > 0)
  drawButton(TOOLS[4], "一覧")
end

local function drawFinished()
  header("No." .. current .. "　完成")
  x4.text(8, 62, "押した回数 " .. pushes)
  textRight(x4.W - 8, 62, pushes <= level().best and "★ 最少で完成" or counts())
  drawBoard()
end

local function drawFinishedButtons()
  drawButton(AGAIN, "もう一度解く")
  drawButton(NEXT, "次の面へ")
  drawButton(LIST, "一覧")
end

-- 面の縮図。続いた壁はまとめて塗る
local function drawMap(l, x, y, dot)
  for row = 0, l.h - 1 do
    local line = l.map:sub(row * l.w + 1, (row + 1) * l.w)
    for from, wall in line:gmatch("()(#+)") do
      x4.fill(x + (from - 1) * dot, y + row * dot, #wall * dot, dot, "half")
    end
    for column in line:gmatch("()[$*]") do
      x4.fill(x + (column - 1) * dot + 1, y + row * dot + 1, dot - 2, dot - 2)
    end
  end
end

local function drawMenu()
  header("倉庫番")
  local count, perfect = 0, 0
  for _, l in ipairs(levels) do
    local mine = solved[l.id]
    if mine then count = count + 1 end
    if mine and mine <= l.best then perfect = perfect + 1 end
  end
  x4.text(8, 62, count .. " / " .. #levels .. " 完成")
  textRight(x4.W - 8, 62, "★ 最少で完成 " .. perfect)
  for k = 0, PER_PAGE - 1 do
    local number = (page - 1) * PER_PAGE + k + 1
    local l = levels[number]
    if not l then break end
    local r, mine = tileRect(k), solved[l.id]
    x4.frame(r.x, r.y, r.w, r.h, 2)
    if mine then x4.fill(r.x, r.y, r.w, 32) end
    x4.text(r.x + 7, r.y + 4, number, mine and "white" or "black")
    if boards[l.id] then
      textRight(r.x + r.w - 6, r.y + 4, "途中", mine and "white" or "black")
    elseif mine then
      textRight(r.x + r.w - 6, r.y + 4, (mine <= l.best and "★" or "") .. mine, "white")
    end
    local dot = math.min(9, 104 // l.w, 78 // l.h)
    drawMap(l, r.x + (r.w - dot * l.w) // 2, r.y + 34 + (81 - dot * l.h) // 2, dot)
  end
  if pages() > 1 then
    drawButton(PREVIOUS_PAGE, "前へ", page > 1)
    drawButton(NEXT_PAGE, "次へ", page < pages())
    x4.textCenter(166, PREVIOUS_PAGE.y, 148, PREVIOUS_PAGE.h, page .. "/" .. pages())
  end
end

-- ---- 本体から呼ばれる関数 ----

function start(saved)
  loadLevels()
  saved = saved or {}
  -- 面が入れ替わってもよいように、番号ではなく id で覚える。なくなった面の記録は捨てる
  for i, l in ipairs(levels) do
    solved[l.id] = saved.solved and saved.solved[l.id]
    boards[l.id] = saved.boards and saved.boards[l.id]
    if l.id == saved.current then current = i end
  end
  local same = levels[current].id == saved.current
  open(current)
  if same and saved.board then
    unpackBoard(saved.board)
    select(saved.selected)
    message = saved.message
  end
  playing = same and saved.playing or false
  page = math.max(1, math.min(saved.page or 1, pages()))
end

function save()
  return {
    solved = solved, boards = boards, current = level().id, page = page, playing = playing,
    board = playing and packBoard(1, #history) or nil, selected = selected, message = message,
  }
end

function tap(x, y)
  if playing then tapPlay(x, y) else tapMenu(x, y) end
end

-- 解いている間は、左: 戻す　右: 進める。完成したら、右: 次の面。一覧ではページをめくる
function button(name)
  if not playing then
    page = math.max(1, math.min(pages(), page + (name == "left" and -1 or 1)))
  elseif finished() then
    if name == "right" then advance() end
  elseif name == "left" then
    undo()
  else
    redo()
  end
end

function draw()
  if not playing then
    x4.page("menu")
    drawMenu()
  elseif finished() then
    x4.page("finished")
    drawFinished()
    drawFinishedButtons()
  else
    x4.page("play" .. current)
    drawPlay()
  end
end
