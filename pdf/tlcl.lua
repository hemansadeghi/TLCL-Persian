-- Pandoc filter that adapts TLCL-Persian chapters to main.tex

local input = PANDOC_STATE.input_files[1] or ""
local chapter_dir = pandoc.path.directory(input)
local is_intro = input:find("/00/") ~= nil

local function tex_escape(s)
  local map = {
    ["\\"] = "\\textbackslash{}", ["{"] = "\\{", ["}"] = "\\}",
    ["#"] = "\\#", ["$"] = "\\$", ["%"] = "\\%", ["&"] = "\\&",
    ["_"] = "\\_", ["^"] = "\\textasciicircum{}", ["~"] = "\\textasciitilde{}",
  }
  return (s:gsub("[\\{}#%$%%&_%^~]", map))
end

-- Inside CodeVerbatim only \ { } are special (commandchars)
local function verb_escape(s)
  return (s:gsub("[\\{}]", { ["\\"] = "\\textbackslash{}", ["{"] = "\\{", ["}"] = "\\}" }))
end

-- Left-to-right island inside Persian text; plain text for PDF bookmarks
local function ltr(tex, plain)
  return pandoc.RawInline("latex",
    "\\texorpdfstring{\\lr{" .. tex .. "}}{" .. tex_escape(plain) .. "}")
end

-- Allow line breaks inside long inline code (LaTeX output only)
local function code_breaks(s)
  -- Break after a run of / . = - (so "--" and "..." stay together)
  s = s:gsub("([/%.=%-]+)", "%1\\allowbreak{}")
  -- Break after an escaped underscore
  s = s:gsub("\\_", "\\_\\allowbreak{}")
  -- No break point at the very end
  s = s:gsub("\\allowbreak{}$", "")
  return s
end

function Code(el)
  return ltr("\\texttt{" .. code_breaks(tex_escape(el.text)) .. "}", el.text)
end

function Link(el)
  local target = el.target
  if pandoc.utils.stringify(el.content) == target then
    local url = target:gsub("[%%#]", { ["%"] = "\\%", ["#"] = "\\#" })
    return pandoc.RawInline("latex", "\\lr{\\url{" .. url .. "}}")
  end
  -- Links between chapter files have no meaning in a single PDF
  if not target:find("^%a+:") and not target:find("^#") then
    return el.content
  end
end

function Image(el)
  local src = el.src
  if src:find("^https?://") then
    return ltr("\\url{" .. src:gsub("[%%#]", { ["%"] = "\\%", ["#"] = "\\#" }) .. "}", src)
  end
  if not pandoc.path.is_absolute(src) then
    src = pandoc.path.join({ chapter_dir, src })
  end
  return pandoc.RawInline("latex",
    "\\includegraphics[width=\\linewidth,height=0.5\\textheight,keepaspectratio]{" .. src .. "}")
end

-- Arabic-script letters, ZWNJ and guillemets count as right-to-left
local function is_rtl_cp(c)
  return (c >= 0x0600 and c <= 0x06FF) or (c >= 0xFB50 and c <= 0xFEFF)
      or c == 0xAB or c == 0xBB or c == 0x200C
end

-- "Becker،" -> "Becker", "،"   and   "«Live" -> "«", "Live"
local function split_mixed(s)
  local parts, cur, cls = {}, {}, nil
  for _, c in utf8.codes(s) do
    local k = is_rtl_cp(c)
    if cls ~= nil and k ~= cls then
      table.insert(parts, table.concat(cur))
      cur = {}
    end
    table.insert(cur, utf8.char(c))
    cls = k
  end
  if #cur > 0 then table.insert(parts, table.concat(cur)) end
  return parts
end

local function is_ltr(s)
  for _, c in utf8.codes(s) do
    if is_rtl_cp(c) then return false end
  end
  return true
end

-- Move brackets and punctuation at the edges of an English group back into
-- the Persian sentence, unless they are balanced inside the group
local function trim_brackets(s)
  local open_of = { [")"] = "(", ["]"] = "[", ["}"] = "{" }
  local close_of = { ["("] = ")", ["["] = "]", ["{"] = "}" }
  local function count(str, ch) local _, n = str:gsub("%" .. ch, "") return n end
  local lead, trail = "", ""
  while #s > 0 do
    local c, prev = s:sub(-1), s:sub(-2, -2)
    if c:find("[%(%[{:;,!?]") or (c == "." and open_of[prev])
       or (open_of[c] and count(s, open_of[c]) < count(s, c)) then
      trail = c .. trail
      s = s:sub(1, -2)
    else
      break
    end
  end
  while #s > 0 do
    local c = s:sub(1, 1)
    if open_of[c] or (close_of[c] and count(s, c) > count(s, close_of[c])) then
      lead = lead .. c
      s = s:sub(2)
    else
      break
    end
  end
  return lead, s, trail
end

-- Group consecutive left-to-right words so their order survives in RTL text
function Inlines(inlines)
  local flat = pandoc.Inlines{}
  for _, el in ipairs(inlines) do
    if el.t == "Str" and utf8.len(el.text) then
      for _, p in ipairs(split_mixed(el.text)) do flat:insert(pandoc.Str(p)) end
    else
      flat:insert(el)
    end
  end

  local out = pandoc.Inlines{}
  local i = 1
  while i <= #flat do
    local el = flat[i]
    if el.t == "Str" and is_ltr(el.text) and el.text:find("%a") then
      local words = { el.text }
      local j = i + 1
      while j + 1 <= #flat and flat[j].t == "Space"
            and flat[j + 1].t == "Str" and is_ltr(flat[j + 1].text)
            and flat[j + 1].text:find("%w") do
        table.insert(words, flat[j + 1].text)
        j = j + 2
      end
      local text = table.concat(words, " ")
      -- Keep edge brackets outside the LTR group so they follow the Persian
      -- sentence: "(مانند شل bash)" must not become "(مانند شل )bash"
      local lead, core, trail = trim_brackets(text)
      if lead ~= "" then out:insert(pandoc.Str(lead)) end
      if core ~= "" then out:insert(ltr(tex_escape(core), core)) end
      if trail ~= "" then out:insert(pandoc.Str(trail)) end
      i = j
    else
      out:insert(el)
      i = i + 1
    end
  end
  return out
end

-- Plain text of a Str, or of an \lr{} island made by ltr()
local function plain_of(c)
  if c.t == "Str" then return c.text end
  if c.t == "RawInline" then
    return c.text:match("\\texorpdfstring{.*}{(.*)}$")
  end
end

-- "فصل ۹ – مجوزها" -> "مجوزها", since the template prints the chapter number
local function strip_chapter_prefix(content)
  if #content < 3 or plain_of(content[1]) ~= "فصل" then
    return content
  end
  for k = 2, math.min(#content, 8) do
    local t = plain_of(content[k])
    if t and (t == "–" or t == "-" or t == "—" or t:sub(-1) == ":") then
      local rest = pandoc.Inlines{}
      for m = k + 1, #content do rest:insert(content[m]) end
      while #rest > 0 and rest[1].t == "Space" do rest:remove(1) end
      return rest
    end
  end
  return content
end

local seen_h1 = false

function Header(el)
  if el.level == 1 then
    el.content = strip_chapter_prefix(el.content)
    if seen_h1 then el.level = 2 else seen_h1 = true end
  end
  if is_intro then
    el.classes:insert("unnumbered")
    if el.level == 1 then
      local title = tex_escape(pandoc.utils.stringify(el.content))
      return { el, pandoc.RawBlock("latex", "\\markboth{" .. title .. "}{" .. title .. "}") }
    end
  end
  return el
end

function HorizontalRule()
  return {}
end

function CodeBlock(el)
  local lines = {}
  for line in (el.text .. "\n"):gmatch("(.-)\n") do
    -- Persian text starts at the first Arabic-script byte or ZWNJ (E2 80 8C);
    -- the rest of the line goes to \codefa
    local a = line:find("[\216-\219]")
    local z = line:find("\226\128\140", 1, true)
    local i = (a and z) and math.min(a, z) or a or z
    if i then
      line = verb_escape(line:sub(1, i - 1)) .. "\\codefa{" .. verb_escape(line:sub(i)) .. "}"
    else
      line = verb_escape(line)
    end
    table.insert(lines, line)
  end
  return pandoc.RawBlock("latex",
    "\\begin{latin}\\begin{codebox}\n\\begin{CodeVerbatim}\n"
    .. table.concat(lines, "\n")
    .. "\n\\end{CodeVerbatim}\n\\end{codebox}\\end{latin}")
end

-- "> **نکته:** ..." -> notebox, "> **هشدار:** ..." -> warnbox
local box_for = {
  ["نکته"] = "notebox", ["ترفند"] = "notebox",
  ["هشدار"] = "warnbox", ["توجه"] = "warnbox", ["احتیاط"] = "warnbox",
}

function BlockQuote(el)
  local first = el.content[1]
  if not (first and first.t == "Para" and first.content[1]
          and first.content[1].t == "Strong") then
    return nil
  end
  local label = pandoc.utils.stringify(first.content[1]):gsub("[:%s]+$", "")
  local env = box_for[label]
  if not env then return nil end
  first.content:remove(1)
  while #first.content > 0
        and (first.content[1].t == "Space" or first.content[1].t == "SoftBreak") do
    first.content:remove(1)
  end
  local blocks = pandoc.Blocks{ pandoc. RawBlock("latex", "\\begin{" .. env .. "}[" .. label .. "]") }
  blocks:extend(el.content)
  blocks:insert(pandoc.RawBlock("latex", "\\end{" .. env .. "}"))
  return blocks
end

-- Commands written after a shell prompt without a code fence,
-- e.g. "[me@linuxbox ~]$ pwd", become code blocks
local function is_prompt(line)
  return line:find("^%[[^%]]+%][%$#]") ~= nil
end

local function split_prompt_lines(el)
  local lines, cur = {}, pandoc.Inlines{}
  for _, x in ipairs(el.content) do
    if x.t == "SoftBreak" or x.t == "LineBreak" then
      table.insert(lines, cur)
      cur = pandoc.Inlines{}
    else
      cur:insert(x)
    end
  end
  table.insert(lines, cur)

  local first
  for i, line in ipairs(lines) do
    if is_prompt(pandoc.utils.stringify(line)) then
      first = i
      break
    end
  end
  if not first then return nil end

  local out = pandoc.Blocks{}
  if first > 1 then
    local prose = pandoc.Inlines{}
    for i = 1, first - 1 do
      if i > 1 then prose:insert(pandoc.LineBreak()) end
      prose:extend(lines[i])
    end
    out:insert(el.t == "Para" and pandoc.Para(prose) or pandoc.Plain(prose))
  end
  local code = {}
  for i = first, #lines do
    table.insert(code, pandoc.utils.stringify(lines[i]))
  end
  out:insert(pandoc.CodeBlock(table.concat(code, "\n")))
  return out
end

-- Pandoc gives non-wrapping columns to tables whose source lines are short,
-- but Persian text is wider on the page, so set widths from cell lengths
local function widen_table(tbl)
  local n = #tbl.colspecs
  for _, cs in ipairs(tbl.colspecs) do
    if cs[2] and cs[2] > 0 then return nil end
  end

  local lens = {}
  for i = 1, n do lens[i] = 3 end
  local function measure(rows)
    for _, row in ipairs(rows) do
      for i, cell in ipairs(row.cells) do
        if i <= n then
          local s = pandoc.utils.stringify(cell.contents)
          local l = utf8.len(s) or #s
          if l > lens[i] then lens[i] = l end
        end
      end
    end
  end
  measure(tbl.head.rows)
  for _, body in ipairs(tbl.bodies) do measure(body.body) end

  local total = 0
  for i = 1, n do total = total + lens[i] end
  if total < 70 then return nil end

  local widths, sum = {}, 0
  for i = 1, n do
    widths[i] = math.max(lens[i] / total, 0.2)
    sum = sum + widths[i]
  end
  for i = 1, n do
    tbl.colspecs[i] = { tbl.colspecs[i][1], widths[i] / sum }
  end
  return tbl
end

-- Estedad lacks emoji and many symbols: drop emoji, swap a few for plain
-- equivalents, and print arrows and other symbols with DejaVu Sans
local sym_map = { ["✅"] = "✓", ["❌"] = "✗", ["❓"] = "?" }

local function strip_emoji(el)
  local t = el.text:gsub("\240\159[\128-\191][\128-\191]", ""):gsub("\239\184\143", "")
  for k, v in pairs(sym_map) do t = t:gsub(k, v) end
  if t == "" then return {} end
  if not t:find("\226") then
    el.text = t
    return el
  end
  local out, buf = pandoc.Inlines{}, {}
  for _, c in utf8.codes(t) do
    local ch = utf8.char(c)
    if c >= 0x2190 and c <= 0x2BFF then
      if #buf > 0 then out:insert(pandoc.Str(table.concat(buf))); buf = {} end
      out:insert(pandoc.RawInline("latex", "{\\symfont " .. ch .. "}"))
    else
      table.insert(buf, ch)
    end
  end
  if #buf > 0 then out:insert(pandoc.Str(table.concat(buf))) end
  return out
end

-- Some chapters skip a heading level (# then ###). Renumber the levels
-- each chapter actually uses so they run 1, 2, 3 without gaps.
local function normalize_levels(doc)
  local used = {}
  for _, b in ipairs(doc.blocks) do
    if b.t == "Header" then used[b.level] = true end
  end
  local map, rank = {}, 0
  for l = 1, 6 do
    if used[l] then rank = rank + 1; map[l] = rank end
  end
  for _, b in ipairs(doc.blocks) do
    if b.t == "Header" then b.level = map[b.level] end
  end
  return doc
end

-- Prompts must be found before English words are wrapped in \lr{},
-- so this runs as a separate first pass
return {
  { Para = split_prompt_lines, Plain = split_prompt_lines, Table = widen_table,
    Str = strip_emoji, Pandoc = normalize_levels },
  {
    Code = Code, Link = Link, Image = Image, Inlines = Inlines,
    Header = Header, HorizontalRule = HorizontalRule,
    CodeBlock = CodeBlock, BlockQuote = BlockQuote,
  },
}