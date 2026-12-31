-- タイマー。本体は音を出せないので、時間が来たら x4.alarm で画面とライトを点滅させる
local DIGIT_W, COLON_W = 104, 48  -- digits.txt は時計と同じもの。tools/gen_clock_digits.ps1 が作る
local MAX = 99 * 60 + 50
local TIME_Y = 150
local glyphs = {}

for line in x4.read("digits.txt"):gmatch("[^\r\n]+") do
  local rects = {}
  for x, y, w, h in line:gmatch("(%d+),(%-?%d+),(%d+),(%d+)") do
    rects[#rects + 1] = {tonumber(x), tonumber(y), tonumber(w), tonumber(h)}
  end
  glyphs[line:sub(1, 1)] = rects
end

-- ---- 状態 ----

local phase = "set"  -- set（時間を決める）、run、pause、done（時間が来た）
local length = 180   -- 決めた秒数
local total = 180    -- 途中で延ばした分も入れた秒数
local stop = 0       -- run と done のとき、終わる時刻（x4.time の秒）
local rest = 0       -- pause のとき、残りの秒数

-- 時計を合わせ直しても、残りが増えることはない
local function left()
  return phase == "run" and math.min(stop - x4.time(), total) or rest
end

local function begin(seconds)
  phase, stop = "run", x4.time() + seconds
  x4.alarm(stop)
end

local function cancel()
  phase = "set"
  x4.alarm(nil)
end

local function pause()
  rest = left()
  phase = "pause"
  x4.alarm(nil)
end

local function extend()
  local seconds = math.min(left() + 60, MAX)
  total = math.max(total, seconds)
  if phase == "run" then begin(seconds) else rest = seconds end
end

-- 時間が過ぎていたら done にする。時計が使えなくなったら、数えるのをやめる
local function check()
  if not x4.time() then
    if phase ~= "set" then cancel() end
    return false
  end
  if phase == "run" and x4.time() >= stop then phase = "done" end
  return true
end

-- ---- ボタン ----

local function restart()
  total = length
  begin(length)
end

local function add(seconds)
  return function() length = math.min(length + seconds, MAX) end
end

local function choose(minutes)
  return function() length = minutes * 60 end
end

local function key(x, y, w, h, label, run, main) return {x = x, y = y, w = w, h = h, label = label, run = run, main = main} end

local setKeys = {
  key(24, 480, 136, 72, "+10分", add(600)), key(172, 480, 136, 72, "+1分", add(60)), key(320, 480, 136, 72, "+10秒", add(10)),
  key(24, 564, 432, 100, "スタート", function() if length > 0 then restart() end end, true),
  key(24, 676, 432, 56, "0 に戻す", function() length = 0 end),
}
for i, minutes in ipairs({1, 3, 5, 10, 30}) do
  setKeys[#setKeys + 1] = key(24 + (i - 1) * 88, 396, 80, 72, minutes .. "分", choose(minutes))
end

local KEYS = {
  set = setKeys,
  run = {key(24, 500, 432, 100, "一時停止", pause, true), key(24, 620, 210, 84, "やめる", cancel), key(246, 620, 210, 84, "+1分", extend)},
  pause = {key(24, 500, 432, 100, "再開", function() begin(rest) end, true), key(24, 620, 210, 84, "やめる", cancel), key(246, 620, 210, 84, "+1分", extend)},
  done = {key(24, 500, 432, 100, "終わる", cancel, true), key(24, 620, 432, 84, "もう一度", restart)},
}

-- ---- 本体から呼ばれる ----

function start(saved)
  if not saved then return end
  phase, length, total, stop, rest = saved.phase, saved.length, saved.total, saved.stop, saved.rest
end

function save() return {phase = phase, length = length, total = total, stop = stop, rest = rest} end

function tap(x, y)
  if not check() then return end
  for _, k in ipairs(KEYS[phase]) do
    if x >= k.x and x < k.x + k.w and y >= k.y and y < k.y + k.h then return k.run() end
  end
end

-- 右は一番大きいボタンと同じ。左は 1 分延ばす
function button(name)
  if not check() then return end
  if name == "right" then
    for _, k in ipairs(KEYS[phase]) do
      if k.main then return k.run() end
    end
  elseif phase == "set" then
    add(60)()
  elseif phase ~= "done" then
    extend()
  end
end

-- ---- 画面 ----

local function drawDigits(s, unit)
  local width, unitW = 0, unit and x4.textWidth(unit, "large") + 12 or 0
  for ch in s:gmatch(".") do width = width + (ch == ":" and COLON_W or DIGIT_W) end
  local x = (x4.W - width - unitW) // 2
  for ch in s:gmatch(".") do
    local w = ch == ":" and COLON_W or DIGIT_W
    local at = x - (DIGIT_W - w) // 2  -- 「:」は枠の中央にあるので、狭めても中央のまま
    for _, r in ipairs(glyphs[ch]) do x4.fill(at + r[1], TIME_Y + r[2], r[3], r[4]) end
    x = x + w
  end
  if unit then x4.textCenter(x + 12, TIME_Y + 112, unitW - 12, 66, unit, "black", "large") end
end

local function clockText(seconds) return string.format("%d:%02d", seconds // 60, seconds % 60) end

-- 書き換えに 0.6 秒かかるので、10 分を超える間は 1 分ごと、その後は 10 秒ごとに進める
local function stepOf(seconds) return seconds > 600 and 60 or 10 end

local function stopText()
  local t = x4.now()
  local minutes = (t.hour * 3600 + t.min * 60 + t.sec + stop - x4.time()) // 60 % 1440
  return string.format("%d:%02d", minutes // 60, minutes % 60)
end

local function drawKeys()
  for _, k in ipairs(KEYS[phase]) do
    if k.main then x4.fill(k.x, k.y, k.w, k.h) else x4.frame(k.x, k.y, k.w, k.h, 2) end
    x4.textCenter(k.x, k.y, k.w, k.h, k.label, k.main and "white" or "black", (k.main or k.h > 80) and "title" or "text")
  end
end

function draw()
  if not check() then
    x4.page("unset")
    x4.textCenter(0, 340, x4.W, 40, "時刻をまだ合わせていない。")
    x4.textCenter(0, 380, x4.W, 40, "「設定」の「時刻を合わせる」を押す。")
    return
  end
  x4.page(phase)
  drawKeys()
  if phase == "set" then
    x4.textCenter(0, 50, x4.W, 50, "タイマー", "black", "title")
    drawDigits(clockText(length))
    x4.textCenter(0, 746, x4.W, 40, "音は出ない。画面とライトの点滅で知らせる")
  elseif phase == "done" then
    x4.fill(0, 0, x4.W, 440)
    x4.textCenter(0, 130, x4.W, 80, "時間です", "white", "large")
    x4.textCenter(0, 250, x4.W, 50, clockText(total) .. " たった", "white", "title")
    x4.textCenter(0, 310, x4.W, 50, stopText() .. " に終了", "white", "title")
  else
    local seconds = left()
    local step = stepOf(seconds)
    local shown = (seconds + step - 1) // step * step
    if shown > 600 then drawDigits(tostring(shown // 60), "分") else drawDigits(clockText(shown)) end
    x4.textCenter(0, 50, x4.W, 50, phase == "run" and "残り" or "一時停止中", "black", "title")
    if phase == "run" then
      x4.textCenter(0, 380, x4.W, 50, stopText() .. " に終わる", "black", "title")
      x4.redraw((seconds - 1) % step + 1)
    end
  end
end

-- スリープ中は残りが進まないので、終わる時刻を出す。時間が来たら本体が起きて知らせる
function sleep()
  if not check() or phase ~= "run" then return false end
  x4.textCenter(0, 50, x4.W, 50, "タイマーが終わる時刻", "black", "title")
  drawDigits(stopText())
end
