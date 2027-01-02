-- 時計。draw で x4.now を使うと、分が変わるたびに本体が描き直す
local WEEK = {"日", "月", "火", "水", "木", "金", "土"}
local DIGIT_W, COLON_W = 104, 48  -- digits.txt は tools/gen_clock_digits.ps1 が作る
local TIME_Y = 370
local glyphs = {}

for line in x4.read("digits.txt"):gmatch("[^\r\n]+") do
  local rects = {}
  for x, y, w, h in line:gmatch("(%d+),(%-?%d+),(%d+),(%d+)") do
    rects[#rects + 1] = {tonumber(x), tonumber(y), tonumber(w), tonumber(h)}
  end
  glyphs[line:sub(1, 1)] = rects
end

local function drawTime(s)
  local x = (x4.W - DIGIT_W * 4 - COLON_W) // 2
  for ch in s:gmatch(".") do
    local w = ch == ":" and COLON_W or DIGIT_W
    local left = x - (DIGIT_W - w) // 2  -- 「:」は枠の中央にあるので、狭めても中央のまま
    for _, r in ipairs(glyphs[ch]) do x4.fill(left + r[1], TIME_Y + r[2], r[3], r[4]) end
    x = x + w
  end
end

function draw()
  x4.statusBar("時計")
  local t = x4.now()
  if not t then
    drawTime("--:--")
    x4.textCenter(0, 580, x4.W, 40, "時刻をまだ合わせていない。")
    x4.textCenter(0, 620, x4.W, 40, "「設定」の「時刻を合わせる」を押す。")
    return
  end
  x4.textCenter(0, 180, x4.W, 50, t.year .. "年", "black", "title")
  x4.textCenter(0, 240, x4.W, 80, string.format("%d月%d日（%s）", t.month, t.day, WEEK[t.wday]), "black", "large")
  drawTime(string.format("%02d:%02d", t.hour, t.min))
end

-- スリープ中は進まないので、止まった時刻を見せない
function sleep()
  drawTime("--:--")
end
