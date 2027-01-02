-- 関数電卓。数学モードとプログラマーモードがある。
-- 式は押したキーの並び（expr）で持ち、打っている間も計算して見せる。
local MAX_KEYS = 100

-- ---- 状態（すべて保存する） ----

local programmer = false
local expr = {}      -- 押したキーの並び。底を変えた log は「log 底 (底の式) 」 (値の式) )」と並ぶ
local tail           -- 底を打っている間だけある。expr は底の式で終わり、値の式はこちらによけておく
local done = false   -- 「=」を押した直後。次に数字を押したら新しい式になる
local ans = { math = 0.0, prog = 0 }
local history = {}   -- 数学モードの計算済みの式（新しいものが後ろ）。{ keys = 空白区切りのキー, value = 答え, ans, degrees = 計算したときのもの }
local viewing        -- 履歴の一覧を出している間の、ページの番号（1 が新しい）
local degrees = true
local base = 10
local bits = 64
local signed = true
local message        -- 保存しない

-- ---- 計算の共通部分 ----

-- 計算できないときは { text = 理由, partial = 式が途中なら true } を投げる
local function fail(text, partial) error({ text = text, partial = partial }) end
local function incomplete() fail("式が途中", true) end

local DIGITS = {}
for d in ("0123456789ABCDEF"):gmatch(".") do DIGITS[d] = tonumber(d, 16) end

-- 並びを順に読む。peek で次を見て、next で進む
local function reader(tokens)
  local at = 1
  return {
    peek = function() return tokens[at] end,
    next = function()
      at = at + 1
      return tokens[at - 1]
    end,
  }
end

-- ---- 数学モード ----

local function number(v)
  if v ~= v then fail("計算できない範囲") end
  if v == math.huge or v == -math.huge then fail("大きすぎる") end
  return v
end

local function angle(x) return degrees and math.rad(x) or x end
local function fromAngle(x) return degrees and math.deg(x) or x end

-- sin(180°) などが 1.2E−16 のような誤差にならず、0 になるようにする
local function snap(r, x) return math.abs(r) < 1e-15 * math.max(1, math.abs(x)) and math.abs(x) > 0.1 and 0.0 or r end

local function sine(x)
  if degrees then x = math.fmod(x, 360) end
  return snap(math.sin(angle(x)), angle(x))
end

local function cosine(x)
  if degrees then x = math.fmod(x, 360) end
  return snap(math.cos(angle(x)), angle(x))
end

local function inverse(f)
  return function(x)
    if x < -1 or x > 1 then fail("計算できない範囲") end
    return fromAngle(f(x))
  end
end

local function logarithm(x)
  if x <= 0 then fail("計算できない範囲") end
  return math.log(x)
end

-- 底を指定した log。割り算の誤差で log₅(125) が 3 からずれないよう、整数で合うなら整数にする
local function logBase(x, b)
  if b <= 0 or b == 1 then fail("底は1以外の正の数") end
  local v = logarithm(x) / math.log(b)
  local r = math.floor(v + 0.5)
  return math.abs(v - r) < 1e-9 and b ^ r == x and r + 0.0 or v
end

local FUNCTIONS = {
  sin = sine,
  cos = cosine,
  tan = function(x)
    local c = cosine(x)
    if c == 0 then fail("計算できない範囲") end
    return sine(x) / c
  end,
  asin = inverse(math.asin),
  acos = inverse(math.acos),
  atan = function(x) return fromAngle(math.atan(x)) end,
  log = logarithm,  -- 底は、変えなければ e
  ln = logarithm,   -- キーはもうない。前の版で保存した式のために残す
  ["√"] = function(x)
    if x < 0 then fail("計算できない範囲") end
    return math.sqrt(x)
  end,
}

local function factorial(x)
  if x < 0 or x ~= math.floor(x) then fail("計算できない範囲") end
  if x > 170 then fail("大きすぎる") end
  local r = 1.0
  for i = 2, x do r = r * i end
  return r
end

-- 続けて押した数字を 1 つの数にまとめる
local function mathTokens(keys)
  local out, i = {}, 1
  while i <= #keys do
    local key = keys[i]
    if DIGITS[key] and key ~= "E" or key == "." then
      local s = ""
      while keys[i] and (DIGITS[keys[i]] and keys[i] ~= "E" or keys[i] == ".") do s, i = s .. keys[i], i + 1 end
      if keys[i] == "E" then
        s, i = s .. "e", i + 1
        if keys[i] == "−" then s, i = s .. "-", i + 1 end
        while keys[i] and DIGITS[keys[i]] and keys[i] ~= "E" do s, i = s .. keys[i], i + 1 end
      end
      local v = tonumber(s)
      if not v then incomplete() end
      out[#out + 1] = number(v + 0.0)
    else
      out[#out + 1], i = key, i + 1
    end
  end
  return out
end

local function evaluateMath(keys)
  local r = reader(mathTokens(keys))
  local sum

  -- 式の最後では、閉じ忘れた括弧を補う
  local function close()
    if r.peek() == ")" then r.next() elseif r.peek() and r.peek() ~= "」" then fail("式が正しくない") end
  end

  local function atom()
    local t = r.next()
    if t == nil then incomplete() end
    if type(t) == "number" then return t end
    if t == "π" then return math.pi end
    if t == "e" then return math.exp(1) end
    if t == "Ans" then return ans.math end
    if t == "(" or FUNCTIONS[t] then
      local b
      if t == "log" and r.peek() == "底" then
        r.next()
        b = sum()
        if r.next() ~= "」" then fail("式が正しくない") end
      end
      local v = sum()
      close()
      if b then return number(logBase(v, b)) end
      return t == "(" and v or number(FUNCTIONS[t](v))
    end
    fail("式が正しくない")
  end

  local function postfix()
    local v = atom()
    while r.peek() == "!" do
      r.next()
      v = factorial(v)
    end
    return v
  end

  -- −2^2 は −4、2^3^2 は 2^9、2^−1 は 0.5
  local function unary()
    if r.peek() == "−" then
      r.next()
      return -unary()
    end
    local v = postfix()
    if r.peek() == "^" then
      r.next()
      local p = unary()
      if v == 0 and p < 0 then fail("0では割れない") end
      v = number(v ^ p)
    end
    return v
  end

  -- 2π や 2(3+4) のように、続けて書けば掛け算。× や ÷ と同じ強さで左から計算する
  local function product()
    local v = unary()
    while true do
      local t = r.peek()
      if t == "×" then
        r.next()
        v = number(v * unary())
      elseif t == "÷" then
        r.next()
        local d = unary()
        if d == 0 then fail("0では割れない") end
        v = number(v / d)
      elseif t and t ~= "+" and t ~= "−" and t ~= ")" and t ~= "^" and t ~= "!" and t ~= "」" then
        v = number(v * unary())
      else
        return v
      end
    end
  end

  function sum()
    local v = product()
    while r.peek() == "+" or r.peek() == "−" do
      if r.next() == "+" then v = number(v + product()) else v = number(v - product()) end
    end
    return v
  end

  local v = sum()
  if r.peek() then fail("式が正しくない") end
  return v
end

local function formatMath(v)
  if v == 0 then return "0" end
  local s
  if v == math.floor(v) and math.abs(v) < 1e15 then
    s = string.format("%.0f", v)
  else
    s = string.format("%.12g", v):gsub("e%+?(%-?)0*", "E%1")
  end
  return (s:gsub("%-", "−"))
end

-- ---- プログラマーモード ----

local function mask() return bits == 64 and -1 or (1 << bits) - 1 end

-- bits の幅に切り詰める。符号ありなら最上位ビットを符号とみなす
local function wrap(v)
  v = v & mask()
  if signed and bits < 64 and v >> (bits - 1) == 1 then v = v - (1 << bits) end
  return v
end

-- 64 ビットの符号なし割り算。商と余り
local function unsignedDivide(n, d)
  if d < 0 then
    if math.ult(n, d) then return 0, n end
    return 1, n - d
  end
  local q = ((n >> 1) // d) << 1
  local rest = n - q * d
  if not math.ult(rest, d) then q, rest = q + 1, rest - d end
  return q, rest
end

-- C と同じく 0 の方向に切り捨てる。余りの符号は割られる数と同じ
local function divide(n, d)
  if d == 0 then fail("0では割れない") end
  if not signed then return unsignedDivide(n, d) end
  local q = n // d
  if q * d ~= n and (n < 0) ~= (d < 0) then q = q + 1 end
  return q, n - q * d
end

local function shift(v, n, left)
  if n < 0 then fail("シフトの数が負") end
  if n >= bits then return (left or v >= 0 or not signed) and 0 or -1 end
  if left then return v << n end
  if signed and v < 0 then return ~(~v >> n) end
  return v >> n
end

-- 数字の並びを値にする。幅に収まらなければ nil
local function literal(digits, radix, width)
  local limit = width == 64 and -1 or (1 << width) - 1
  if radix == 10 and signed then limit = 1 << (width - 1) end  -- −128 を打てるように 128 まで
  local v = 0
  for d in digits:gmatch(".") do
    d = DIGITS[d]
    local q, rest = unsignedDivide(limit, radix)
    if math.ult(q, v) or (v == q and d > rest) then return nil end
    v = v * radix + d
  end
  return v
end

local function progTokens(keys)
  local out, i = {}, 1
  while i <= #keys do
    if DIGITS[keys[i]] then
      local s = ""
      while DIGITS[keys[i]] do s, i = s .. keys[i], i + 1 end
      local v = literal(s, base, bits)
      if not v then fail(bits .. "ビットに収まらない") end
      out[#out + 1] = wrap(v)
    else
      out[#out + 1], i = keys[i], i + 1
    end
  end
  return out
end

-- 弱い順。C と同じ
local LEVELS = {
  { OR = function(a, b) return a | b end },
  { XOR = function(a, b) return a ~ b end },
  { AND = function(a, b) return a & b end },
  { ["<<"] = function(a, b) return shift(a, b, true) end, [">>"] = function(a, b) return shift(a, b, false) end },
  { ["+"] = function(a, b) return a + b end, ["−"] = function(a, b) return a - b end },
  {
    ["×"] = function(a, b) return a * b end,
    ["÷"] = function(a, b) return (divide(a, b)) end,
    MOD = function(a, b) return (select(2, divide(a, b))) end,
  },
}

local function evaluateProg(keys)
  local r = reader(progTokens(keys))
  local level

  local function unary()
    local t = r.next()
    if t == nil then incomplete() end
    if type(t) == "number" then return t end
    if t == "−" then return wrap(-unary()) end
    if t == "NOT" then return wrap(~unary()) end
    if t == "Ans" then return wrap(ans.prog) end
    if t == "(" then
      local v = level(1)
      if r.peek() == ")" then r.next() elseif r.peek() then fail("式が正しくない") end
      return v
    end
    fail("式が正しくない")
  end

  function level(n)
    if n > #LEVELS then return unary() end
    local v = level(n + 1)
    while r.peek() and LEVELS[n][r.peek()] do
      local f = LEVELS[n][r.next()]
      v = wrap(f(v, level(n + 1)))
    end
    return v
  end

  local v = level(1)
  if r.peek() then fail("式が正しくない") end
  return v
end

-- 符号なしの値として radix 進の文字列にする
local function toBase(v, radix)
  local s = ""
  repeat
    local rest
    v, rest = unsignedDivide(v, radix)
    s = ("0123456789ABCDEF"):sub(rest + 1, rest + 1) .. s
  until v == 0
  return s
end

local function formatDecimal(v)
  if signed and v < 0 then return "−" .. toBase(-v, 10) end
  return toBase(v, 10)
end

-- 右から size 文字ごとに区切る
local function group(s, size, separator)
  local sign, digits = s:match("^(−?)(.*)$")
  if s:sub(1, #"−") == "−" then sign, digits = "−", s:sub(#"−" + 1) else sign, digits = "", s end
  local out = digits:sub(-size)
  digits = digits:sub(1, -size - 1)
  while #digits > 0 do
    out = digits:sub(-size) .. separator .. out
    digits = digits:sub(1, -size - 1)
  end
  return sign .. out
end

-- ---- 式の計算 ----

-- 値、または nil と理由
local function evaluate(keys)
  local ok, v = pcall(programmer and evaluateProg or evaluateMath, keys)
  if ok then return v end
  if type(v) ~= "table" then error(v, 0) end
  return nil, v
end

-- プログラマーモードの表示用。式が途中なら、計算できる所まで後ろを削る
local function currentValue()
  if done then return wrap(ans.prog) end
  local keys = { table.unpack(expr) }
  while #keys > 0 do
    local v = evaluate(keys)
    if v then return v end
    table.remove(keys)
  end
  return 0
end

-- ---- キー ----

local BINARY = {
  ["+"] = true, ["−"] = true, ["×"] = true, ["÷"] = true, ["^"] = true,
  AND = true, OR = true, XOR = true, ["<<"] = true, [">>"] = true, MOD = true,
}

local MATH_KEYS = {
  "sin", "cos", "tan", "π", "e",
  "asin", "acos", "atan", "底", "log",
  "√", "^", "!", "(", ")",
  "7", "8", "9", "消す", "AC",
  "4", "5", "6", "×", "÷",
  "1", "2", "3", "+", "−",
  "0", ".", "E", "Ans", "=",
}
local PROG_KEYS = {
  "AND", "OR", "XOR", "NOT", "幅",
  "(", ")", "<<", ">>", "MOD",
  "D", "E", "F", "消す", "AC",
  "A", "B", "C", "×", "÷",
  "7", "8", "9", "+", "−",
  "4", "5", "6", "符号", "Ans",
  "1", "2", "3", "0", "=",
}
local LABELS = { ["^"] = "x^y", ["!"] = "n!", E = "EXP" }

-- 式の最後にある数字の並び
local function lastDigits()
  local s = ""
  for i = #expr, 1, -1 do
    if not DIGITS[expr[i]] then break end
    s = expr[i] .. s
  end
  return s
end

-- 数学モードで打っている数に、小数点か E があるか
local function lastNumberHas(key)
  for i = #expr, 1, -1 do
    local k = expr[i]
    if k == key then return true end
    if not DIGITS[k] and k ~= "." and not (k == "−" and expr[i - 1] == "E") then return false end
  end
  return false
end

-- 後ろに値が要るもの。続けて押せる演算子は、符号の − だけ
local function opens(key) return key == "(" or key == "底" or key == "」" or key == "NOT" or FUNCTIONS[key] end

-- 式の最後で、値が打ち終わっているか
local function complete()
  local last = expr[#expr]
  return last and not opens(last) and not BINARY[last] and last ~= "E"
end

-- 打っている底の式の中で、閉じていない括弧の数
local function baseDepth()
  local depth, i = 0, #expr
  while expr[i] ~= "底" do
    if expr[i] == ")" then depth = depth - 1 elseif expr[i] == "(" or FUNCTIONS[expr[i]] then depth = depth + 1 end
    i = i - 1
  end
  return depth
end

-- 底を打っている途中でも、値まで含めた式
local function full()
  if not tail then return expr end
  local keys = { table.unpack(expr) }
  keys[#keys + 1] = "」"
  return table.move(tail, 1, #tail, #keys + 1, keys)
end

-- 値の式に戻る。底が空なら e に戻す
local function finishBase()
  if not tail then return end
  if expr[#expr] == "底" then
    expr[#expr] = nil
    table.move(tail, 1, #tail, #expr + 1, expr)
  else
    expr = full()
  end
  tail = nil
end

-- 今いる括弧が log( なら、その位置
local function enclosingLog()
  local depth, i = 0, #expr
  while i > 0 do
    local k = expr[i]
    if k == ")" then
      depth = depth + 1
    elseif k == "」" then
      while expr[i] ~= "底" do i = i - 1 end
    elseif k == "(" or FUNCTIONS[k] then
      if depth == 0 then return k == "log" and i end
      depth = depth - 1
    end
    i = i - 1
  end
end

local function editBase()
  if tail then return finishBase() end
  local at = not done and enclosingLog()
  if not at then
    message = "log( の中で押す"
    return
  end
  local stop = at  -- 底の式の最後
  if expr[at + 1] == "底" then
    while expr[stop + 1] ~= "」" do stop = stop + 1 end
    tail = table.move(expr, stop + 2, #expr, 1, {})
  else
    tail = table.move(expr, at + 1, #expr, 1, {})
  end
  expr = table.move(expr, 1, stop, 1, {})
  if stop == at then expr[at + 1] = "底" end
end

local function addOperator(key)
  if #expr == 0 and key ~= "−" then expr[1] = "Ans" end
  local last = expr[#expr]
  if not programmer and last == "E" then
    if key == "−" then
      expr[#expr + 1] = key  -- 指数の符号
      return
    end
    expr[#expr] = nil
  elseif opens(last) then
    if key ~= "−" then return end
  elseif BINARY[last] and not (key == "−" and last ~= "+" and last ~= "−") then
    -- 続けて押したら押し直しとみなす。「×−」のような符号は残す
    while BINARY[expr[#expr]] do expr[#expr] = nil end
    if (#expr == 0 or opens(expr[#expr])) and key ~= "−" then return end
  end
  expr[#expr + 1] = key
end

local function add(key)
  if key == "底" then return editBase() end
  if tail and baseDepth() == 0 and (key == ")" or key == "(" and complete()) then  -- 底の後の「(」は、値の始まり
    if complete() then finishBase() end
    return
  end
  if done then
    done = false
    expr = (BINARY[key] or key == "!") and { "Ans" } or {}
  end
  if #full() >= MAX_KEYS then
    message = "これ以上は入らない"
    return
  end
  if BINARY[key] then return addOperator(key) end
  if programmer and DIGITS[key] then
    if DIGITS[key] >= base then return end
    if not literal(lastDigits() .. key, base, bits) then
      message = bits .. "ビットに収まらない"
      return
    end
    if lastDigits() == "0" then expr[#expr] = nil end
  elseif not programmer then
    if key == "." and (lastNumberHas(".") or lastNumberHas("E")) then return end
    if key == "E" and (lastNumberHas("E") or not (DIGITS[expr[#expr]] or expr[#expr] == ".")) then return end
    if key == "!" and #expr == 0 then expr[1] = "Ans" end
  end
  expr[#expr + 1] = key
end

local show  -- 式の表示

local function equals()
  if done or #expr == 0 then return end
  finishBase()
  local v, reason = evaluate(expr)
  if not v then
    message = reason.text
    return
  end
  if programmer then
    ans.prog = v
  else
    history[#history + 1] = { keys = table.concat(expr, " "), value = v, ans = ans.math, degrees = degrees }
    ans.math = v
    if #history > 50 then table.remove(history, 1) end
  end
  done = true
end

local function erase()
  if done then
    done = false  -- 式に戻って直せるようにする
  elseif tail and expr[#expr] == "底" then
    finishBase()
  elseif expr[#expr] == "」" then
    editBase()  -- 値が空になったら、底に戻る
  else
    expr[#expr] = nil
  end
end

-- 打ちかけの数字も、新しい進数に直す
local function setBase(new)
  local out, i = {}, 1
  while i <= #expr do
    if DIGITS[expr[i]] then
      local s = ""
      while DIGITS[expr[i]] do s, i = s .. expr[i], i + 1 end
      local v = literal(s, base, 64)
      if new == 10 and signed and wrap(v) < 0 then
        out[#out + 1] = "−"
        v = -wrap(v)
      end
      for d in toBase(v, new):gmatch(".") do out[#out + 1] = d end
    else
      out[#out + 1], i = expr[i], i + 1
    end
  end
  expr, base = out, new
end

local function press(key)
  message = nil
  if key == "=" then equals()
  elseif key == "消す" then erase()
  elseif key == "AC" then expr, tail, done = {}, nil, false
  elseif key == "幅" then bits = bits == 8 and 64 or bits // 2
  elseif key == "符号" then signed = not signed
  else add(key) end
end

local function setMode(on)
  viewing = nil
  if programmer == on then return end
  programmer, expr, tail, done, message = on, {}, nil, false, nil
end

-- ---- 配置 ----

local LEFT = 8
local WIDTH = x4.W - LEFT * 2

local function keyRect(i)
  i = i - 1
  return { x = 6 + i % 5 * 94, y = 306 + i // 5 * 70, w = 92, h = 67 }
end

local TABS = {
  { x = 2, y = 5, w = 54, h = 48, label = "数学", icon = "root", on = function() return not programmer end, press = function() setMode(false) end },
  { x = 58, y = 5, w = 54, h = 48, label = "プログラマー", icon = "bits", on = function() return programmer end, press = function() setMode(true) end },
}
local ANGLES = {
  {
    x = 114, y = 5, w = 54, h = 48, label = "履歴", icon = "clock", on = function() return viewing ~= nil end,
    press = function() viewing = not viewing and 1 or nil end,
  },
  { x = 170, y = 5, w = 66, h = 48, label = "DEG", on = function() return degrees end, press = function() degrees = true end },
  { x = 238, y = 5, w = 66, h = 48, label = "RAD", on = function() return not degrees end, press = function() degrees = false end },
}
local BASES = {}
for i, b in ipairs({ 16, 10, 8, 2 }) do
  BASES[i] = {
    x = 118 + (i - 1) * 47, y = 5, w = 45, h = 48, label = b,
    on = function() return base == b end, press = function() setBase(b) end,
  }
end

-- 履歴の一覧。押すと、その式を呼び戻す
local ROWS, ROW_TOP, ROW_H = 8, 62, 84

local function pages() return math.max(1, (#history + ROWS - 1) // ROWS) end
local function turn(step) viewing = math.max(1, math.min(pages(), viewing + step)) end

local HISTORY_KEYS = {
  { x = 6, y = 740, w = 120, h = 52, label = "新しい", press = function() turn(-1) end },
  { x = 128, y = 740, w = 120, h = 52, label = "古い", press = function() turn(1) end },
  { x = 354, y = 740, w = 120, h = 52, label = "戻る", press = function() viewing = nil end },
}

local function rowItem(row) return history[#history - (viewing - 1) * ROWS - row] end

local function split(item)
  local keys = {}
  for k in item.keys:gmatch("%S+") do keys[#keys + 1] = k end
  return keys
end

local function recall(item)
  -- 同じ答えになるよう、Ans と角度の単位も戻す
  expr, tail, done, ans.math, degrees = split(item), nil, false, item.ans, item.degrees
  viewing = nil
end

local function inside(r, x, y)
  return x >= r.x and x < r.x + r.w and y >= r.y and y < r.y + r.h
end

-- ---- 描画 ----

-- 文字列の中で、下付きにする所を \1 と \2 で囲む。f(文字, 下付きか) を順に呼ぶ
local function eachRun(s, f)
  local sub = false
  for run, mark in (s .. "\2"):gmatch("([^\1\2]*)([\1\2])") do
    if run ~= "" then f(run, sub) end
    sub = mark == "\1"
  end
end

local function subFont(font) return font == "title" and "text" or font end

local function richWidth(s, font)
  local w = 0
  eachRun(s, function(run, sub) w = w + x4.textWidth(run, sub and subFont(font) or font) end)
  return w
end

local function richText(x, y, s, font)
  eachRun(s, function(run, sub)
    local f = sub and subFont(font) or font
    x4.text(x, sub and y + (font == "title" and 17 or 7) or y, run, "black", f)
    x = x + x4.textWidth(run, f)
  end)
end

local function drawButton(r, label, on, font)
  if on then x4.fill(r.x, r.y, r.w, r.h) else x4.frame(r.x, r.y, r.w, r.h, 2) end
  x4.textCenter(r.x, r.y, r.w, r.h, label, on and "white" or "black", font)
end

-- 太さ 3 の線
local function line(x1, y1, x2, y2, ink)
  local n = math.max(math.abs(x2 - x1), math.abs(y2 - y1))
  for i = 0, n do x4.fill(x1 + (x2 - x1) * i / n - 1, y1 + (y2 - y1) * i / n - 1, 3, 3, ink) end
end

-- 画面を切り替えるボタンの絵。(x, y) が中心
local ICONS = {}

function ICONS.root(x, y, ink)  -- √x
  line(x - 19, y + 2, x - 14, y - 1, ink)
  line(x - 14, y - 1, x - 8, y + 13, ink)
  line(x - 8, y + 13, x - 1, y - 14, ink)
  x4.fill(x - 2, y - 15, 22, 3, ink)
  line(x + 4, y - 4, x + 15, y + 11, ink)
  line(x + 15, y - 4, x + 4, y + 11, ink)
end

function ICONS.bits(x, y, ink)  -- 01 と 10
  for _, at in ipairs({ { -15, -19 }, { 3, 3 } }) do x4.frame(x + at[1], y + at[2], 12, 17, 3, ink) end
  for _, at in ipairs({ { 3, -19 }, { -15, 3 } }) do
    x4.fill(x + at[1] + 4, y + at[2], 4, 17, ink)
    x4.fill(x + at[1] + 1, y + at[2] + 3, 4, 3, ink)
  end
end

function ICONS.clock(x, y, ink)  -- 左回りの矢印が付いた時計
  for a = -140, 180, 2 do
    local r = math.rad(a)
    x4.fill(x + math.cos(r) * 16 + 0.5, y + math.sin(r) * 16 - 0.5, 3, 3, ink)
  end
  line(x + 1, y - 9, x + 1, y + 1, ink)
  line(x + 1, y + 1, x + 8, y + 5, ink)
  for i = 0, 8 do x4.fill(x - 19, y - 14 + i, i + 1, 1, ink) end
end

local function drawTab(r)
  if not r.icon then return drawButton(r, r.label, r.on()) end
  drawButton(r, "", r.on())
  ICONS[r.icon](r.x + r.w // 2, r.y + r.h // 2, r.on() and "white" or "black")
end

local function textRight(y, s, font)
  richText(LEFT + WIDTH - richWidth(s, font), y, s, font)
end

local function showParts(keys)
  local parts, sub = {}, false
  for i, k in ipairs(keys) do
    if k == "log" then k = keys[i + 1] == "底" and "log" or "log\1e\2("
    elseif k == "底" then k, sub = keys[i + 1] == "」" and "□" or "", true
    elseif k == "」" then k, sub = "(", false
    elseif FUNCTIONS[k] then k = k .. "("
    elseif k == "NOT" then k = "NOT "
    elseif #k > 1 and BINARY[k] and programmer and k ~= "×" and k ~= "÷" and k ~= "−" then k = " " .. k .. " " end
    parts[i] = sub and k ~= "" and "\1" .. k .. "\2" or k
  end
  return parts
end

function show(keys) return table.concat(showParts(keys)) end

-- 幅に入らなければ前を省いて … を付ける。cut なら、入っても付ける
local function fitTail(s, font, cut)
  if not cut and richWidth(s, font) <= WIDTH then return s end
  local head = "…"
  while richWidth(head .. s, font) > WIDTH do
    local first = s:byte()
    if first == 1 then head = "…\1" elseif first == 2 then head = "…" end
    s = s:sub(utf8.offset(s, 2))
  end
  return head .. s
end

-- 「sin(」などを途中で切らないようキー単位で折り返して、最後の count 行を返す
local function wrapParts(parts, font, count)
  local lines, line, width = {}, "", 0
  for _, ch in ipairs(parts) do
    local w = richWidth(ch, font)
    if width + w > WIDTH then
      lines[#lines + 1], line, width = line, "", 0
    end
    line, width = line .. ch, width + w
  end
  lines[#lines + 1] = line
  if #lines > count then
    lines = table.move(lines, #lines - count + 1, #lines, 1, {})
    lines[1] = fitTail(lines[1], font, true)
  end
  return lines
end

local function drawMath()
  local shown = #history - (done and 1 or 0)
  for i = 0, 1 do
    local item = history[shown - i]
    if item then textRight(98 - i * 27, fitTail(show(split(item)) .. " = " .. formatMath(item.value), "text")) end
  end
  for i, line in ipairs(wrapParts(showParts(full()), "title", 2)) do richText(LEFT, 134 + (i - 1) * 42, line, "title") end

  if message then return textRight(250, message, "title") end
  local v = done and ans.math or evaluate(full())
  if not v then return end
  local text = formatMath(v)
  local large = x4.textWidth(text, "large") <= WIDTH
  textRight(large and 240 or 254, text, large and "large" or "title")
end

local function drawHistory()
  if #history == 0 then x4.text(LEFT, ROW_TOP + 20, "まだ計算していない") end
  for row = 0, ROWS - 1 do
    local item = rowItem(row)
    if not item then break end
    local y = ROW_TOP + row * ROW_H
    richText(LEFT, y + 8, fitTail(show(split(item)), "text"), "text")
    textRight(y + 43, "= " .. formatMath(item.value), "title")
    x4.fill(LEFT, y + ROW_H - 2, WIDTH, 1)
  end
  for _, r in ipairs(HISTORY_KEYS) do drawButton(r, r.label) end
  x4.textCenter(250, 740, 102, 52, viewing .. " / " .. pages())
end

local function drawProg()
  x4.text(LEFT, 71, message or fitTail(show(expr), "title"), "black", "title")
  local v = currentValue()
  local raw = v & mask()
  local rows = {
    { 16, "HEX", group(toBase(raw, 16), 4, " ") },
    { 10, "DEC", group(formatDecimal(v), 3, ",") },
    { 8, "OCT", #toBase(raw, 8) <= 20 and group(toBase(raw, 8), 3, " ") or toBase(raw, 8) },
    { 2, "BIN" },
  }
  for i, row in ipairs(rows) do
    local y = 110 + (i - 1) * 29
    if row[1] == base then
      x4.fill(LEFT - 2, y - 4, 60, 28)
      x4.text(LEFT + 2, y, row[2], "white")
    else
      x4.text(LEFT + 2, y, row[2])
    end
    if row[3] then textRight(y, row[3]) end
  end
  -- 2 進は 16 ビットずつ、上の桁から並べる
  for line = 0, (bits - 1) // 16 do
    local low = bits - 16 * (line + 1)
    local count = 16
    if low < 0 then low, count = 0, bits end
    local x = LEFT + WIDTH
    for b = low, low + count - 1 do
      if b > low and (b - low) % 4 == 0 then x = x - 12 end
      x = x - 18
      x4.text(x + 2, 197 + line * 26, raw >> b & 1)
    end
  end
end

local function drawKeys()
  for i, key in ipairs(programmer and PROG_KEYS or MATH_KEYS) do
    local r = keyRect(i)
    local digit = DIGITS[key] and (programmer or key ~= "E")
    local label = key == "幅" and bits .. "bit" or key == "符号" and (signed and "符号あり" or "符号なし")
        or not programmer and LABELS[key] or key
    if programmer and digit and DIGITS[key] >= base then
      x4.textCenter(r.x, r.y, r.w, r.h, label, "half", "title")  -- この進数では使えない数字
    elseif key == "符号" then
      x4.frame(r.x, r.y, r.w, r.h, 2)
      x4.textCenter(r.x, r.y + 5, r.w, 30, "符号")
      x4.textCenter(r.x, r.y + 33, r.w, 30, signed and "あり" or "なし")
    else
      drawButton(r, label, key == "=" or key == "底" and tail ~= nil, (digit or #label <= 3 and not label:match("%w")) and "title" or "text")
    end
  end
end

-- ---- 本体から呼ばれる関数 ----

function start(saved)
  if not saved then return end
  programmer, expr, done, ans, history = saved.programmer, saved.expr, saved.done, saved.ans, saved.history
  tail, viewing = saved.tail, saved.viewing
  -- 公開前の版で保存した、底の書き方が違う式は捨てる
  local text = " " .. table.concat(expr, " ")
  if select(2, text:gsub("底", "")) ~= select(2, text:gsub("」", "")) + (tail and 1 or 0) then expr, tail, done = {}, nil, false end
  -- 前の版の履歴は、表示用の文字列しか残っていない
  for i = #history, 1, -1 do
    if type(history[i]) == "string" then table.remove(history, i) end
  end
  degrees, base, bits, signed = saved.degrees, saved.base, saved.bits, saved.signed
end

function save()
  return {
    programmer = programmer, expr = expr, tail = tail, viewing = viewing, done = done, ans = ans, history = history,
    degrees = degrees, base = base, bits = bits, signed = signed,
  }
end

function tap(x, y)
  for _, group in ipairs({ TABS, programmer and BASES or ANGLES }) do
    for _, r in ipairs(group) do
      if inside(r, x, y) then
        message = nil
        return r.press()
      end
    end
  end
  if viewing then
    for _, r in ipairs(HISTORY_KEYS) do
      if inside(r, x, y) then return r.press() end
    end
    local row = (y - ROW_TOP) // ROW_H
    local item = row >= 0 and row < ROWS and rowItem(row)
    return item and recall(item)
  end
  for i, key in ipairs(programmer and PROG_KEYS or MATH_KEYS) do
    if inside(keyRect(i), x, y) then return press(key) end
  end
end

-- 左: 消す　右: =　履歴では、左: 新しい　右: 古い
function button(name)
  if viewing then return turn(name == "left" and -1 or 1) end
  press(name == "left" and "消す" or "=")
end

function draw()
  x4.page(viewing and "history" or programmer and "programmer" or "math")
  x4.statusBar()
  for _, r in ipairs(TABS) do drawTab(r) end
  for _, r in ipairs(programmer and BASES or ANGLES) do drawTab(r) end
  if viewing then return drawHistory() end
  if programmer then drawProg() else drawMath() end
  drawKeys()
end
