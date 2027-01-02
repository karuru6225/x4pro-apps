-- レンジ計算。水を温めるのに要る熱 ÷（出力 × 熱になる割合）で、温める時間を出す
local DIGIT_W, COLON_W = 104, 48  -- digits.txt は時計と同じもの。tools/gen_clock_digits.ps1 が作る
local TIME_Y = 78
local WATER = 4.2  -- 水 1g を 1℃ 温める熱（J）
local glyphs = {}

for line in x4.read("digits.txt"):gmatch("[^\r\n]+") do
  local rects = {}
  for x, y, w, h in line:gmatch("(%d+),(%-?%d+),(%d+),(%d+)") do
    rects[#rects + 1] = {tonumber(x), tonumber(y), tonumber(w), tonumber(h)}
  end
  glyphs[line:sub(1, 1)] = rects
end

local function range(first, last, step, list)
  list = list or {}
  for v = first, last, step do list[#list + 1] = v end
  return list
end

-- 熱になる割合の初めの値は、水気の多いもので 3〜4 割が逃げるという目安から
local value = {grams = 100, from = 20, to = 70, watts = 600, percent = 60}
local ROWS = {
  {id = "grams", label = "量", unit = "g", list = range(250, 1000, 50, range(10, 200, 10))},
  {id = "from", label = "今の温度", unit = "℃", list = range(0, 90, 5)},
  {id = "to", label = "温めたい温度", unit = "℃", list = range(30, 95, 5)},
  {id = "watts", label = "出力", unit = "W", list = {200, 300, 500, 600, 700, 800, 900, 1000}},
  {id = "percent", label = "熱になる割合", unit = "%", list = range(40, 90, 5)},
}
local ROW_Y, ROW_H, KEY_W, KEY_H = 356, 79, 76, 68
local MINUS_X, PLUS_X = 296, 380

local function rowY(i) return ROW_Y + (i - 1) * ROW_H end

-- ---- 計算 ----

local function heat() return value.grams * WATER * (value.to - value.from) end

local function exactSeconds() return heat() / (value.watts * value.percent / 100) end

-- 割合が目安なので、細かくは出さない。1 分までは 5 秒、その先は 10 秒の単位
local function roundedSeconds()
  local s = exactSeconds()
  local step = s < 60 and 5 or 10
  return math.max(math.floor(s / step + 0.5) * step, 5)
end

-- ---- 本体から呼ばれる ----

local function change(row, up)
  local found
  for _, v in ipairs(row.list) do
    if up and v > value[row.id] then
      found = v
      break
    elseif not up and v < value[row.id] then
      found = v
    end
  end
  value[row.id] = found or value[row.id]
end

function start(saved)
  for id, v in pairs(saved or {}) do value[id] = v end
end

function save() return value end

function tap(x, y)
  for i, row in ipairs(ROWS) do
    if y >= rowY(i) and y < rowY(i) + KEY_H then
      if x >= PLUS_X and x < PLUS_X + KEY_W then change(row, true) end
      if x >= MINUS_X and x < MINUS_X + KEY_W then change(row, false) end
    end
  end
end

-- 一番よく変える量だけ、ボタンでも変えられる
function button(name) change(ROWS[1], name == "right") end

-- ---- 画面 ----

local function drawDigits(s)
  local width = 0
  for ch in s:gmatch(".") do width = width + (ch == ":" and COLON_W or DIGIT_W) end
  local x = (x4.W - width) // 2
  for ch in s:gmatch(".") do
    local w = ch == ":" and COLON_W or DIGIT_W
    local at = x - (DIGIT_W - w) // 2  -- 「:」は枠の中央にあるので、狭めても中央のまま
    for _, r in ipairs(glyphs[ch]) do x4.fill(at + r[1], TIME_Y + r[2], r[3], r[4]) end
    x = x + w
  end
end

local function drawKey(x, y, plus)
  x4.frame(x, y, KEY_W, KEY_H, 2)
  x4.fill(x + KEY_W // 2 - 12, y + KEY_H // 2 - 2, 24, 4)
  if plus then x4.fill(x + KEY_W // 2 - 2, y + KEY_H // 2 - 12, 4, 24) end
end

function draw()
  x4.statusBar("レンジ計算")
  if value.to > value.from then
    local seconds = roundedSeconds()
    drawDigits(string.format("%d:%02d", seconds // 60, seconds % 60))
    x4.textCenter(0, 268, x4.W, 36, string.format("%dg × %.1f × %d℃ ＝ %.0fJ", value.grams, WATER, value.to - value.from, heat()))
    x4.textCenter(0, 304, x4.W, 36, string.format("÷（%dW × %d%%）＝ %.0f秒", value.watts, value.percent, exactSeconds()))
  else
    x4.textCenter(0, 134, x4.W, 80, "温めなくていい", "black", "large")
  end
  for i, row in ipairs(ROWS) do
    local y = rowY(i)
    x4.textCenter(24, y, x4.textWidth(row.label), KEY_H, row.label)
    local text = value[row.id] .. row.unit
    local w = x4.textWidth(text, "title")
    x4.textCenter(MINUS_X - 14 - w, y, w, KEY_H, text, "black", "title")
    drawKey(MINUS_X, y, false)
    drawKey(PLUS_X, y, true)
  end
  x4.textCenter(0, 754, x4.W, 40, value.to >= 80 and "急に沸くことがある。混ぜてから温める" or "ぬるければ割合を下げ、熱ければ上げる")
end
