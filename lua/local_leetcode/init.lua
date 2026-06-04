local M = {}

local state = {
  dirs_by_buf = {},
  dirs_by_slug = {},
  venv_ready_by_root = {},
  last_export_dir = nil,
  preferred_cwd = nil,
}

local statement_ns = vim.api.nvim_create_namespace("LeetLocalStatement")

local STATEMENT_MD = "statement.md"
local LEGACY_STATEMENT_MD = "enunciado.md"

local function notify(message, level)
  vim.notify(message, level or vim.log.levels.INFO, { title = "LeetLocal" })
end

local function joinpath(...)
  if vim.fs and vim.fs.joinpath then
    return vim.fs.joinpath(...)
  end

  return table.concat({ ... }, "/")
end

local function is_dir(path)
  return type(path) == "string" and path ~= "" and vim.fn.isdirectory(path) == 1
end

local function canonical_dir(path)
  if not is_dir(path) then
    return nil
  end

  return vim.fn.fnamemodify(path, ":p")
end

local function is_leetcode_runtime_dir(path)
  local candidate = canonical_dir(path)
  if not candidate then
    return false
  end

  local runtime_root = canonical_dir(joinpath(vim.fn.stdpath("data"), "leetcode"))
  if not runtime_root then
    return false
  end

  if candidate == runtime_root then
    return true
  end

  return candidate:sub(1, #runtime_root) == runtime_root
end

local function effective_cwd()
  local cwd = vim.fn.getcwd()
  if not is_leetcode_runtime_dir(cwd) then
    state.preferred_cwd = cwd
    return cwd
  end

  if is_dir(state.preferred_cwd) then
    return state.preferred_cwd
  end

  local env_pwd = vim.env.PWD
  if is_dir(env_pwd) and not is_leetcode_runtime_dir(env_pwd) then
    state.preferred_cwd = env_pwd
    return env_pwd
  end

  return cwd
end

local function resolve_base_dir()
  return effective_cwd()
end

local function system_python()
  local py3 = vim.fn.exepath("python3")
  if py3 ~= "" then
    return py3
  end

  local py = vim.fn.exepath("python")
  if py ~= "" then
    return py
  end

  return nil
end

local function venv_python(root)
  return joinpath(root, ".venv", "bin", "python")
end

local function run_command(cmd, cwd)
  if vim.system then
    local result = vim.system(cmd, { cwd = cwd, text = true }):wait()
    if result.code ~= 0 then
      local output = (result.stderr and result.stderr ~= "") and result.stderr or result.stdout or ""
      return nil, vim.trim(output)
    end

    return true, result.stdout
  end

  local out = vim.fn.system(cmd)
  if vim.v.shell_error ~= 0 then
    return nil, vim.trim(out)
  end

  return true, out
end

local function slugify(text)
  local value = tostring(text or "leetcode")
  value = value:lower():gsub("[^%w%-_]+", "-"):gsub("%-+", "-"):gsub("^%-", ""):gsub("%-$", "")
  if value == "" then
    return "leetcode"
  end
  return value
end

local function decode_entities(text)
  local entities = {
    ["&nbsp;"] = " ",
    ["&quot;"] = '"',
    ["&#39;"] = "'",
    ["&amp;"] = "&",
    ["&lt;"] = "<",
    ["&gt;"] = ">",
    ["&le;"] = "<=",
    ["&ge;"] = ">=",
    ["&mdash;"] = "-",
    ["&ndash;"] = "-",
    ["&hellip;"] = "...",
  }

  for from, to in pairs(entities) do
    text = text:gsub(from, to)
  end

  return text
end

local function html_to_text(content)
  if type(content) ~= "string" then
    return ""
  end

  local text = content
  text = text:gsub("\r\n", "\n")
  text = text:gsub("<br%s*/?>", "\n")
  text = text:gsub("</p>", "\n\n")
  text = text:gsub("<p[^>]*>", "")
  text = text:gsub("<li[^>]*>", "- ")
  text = text:gsub("</li>", "\n")
  text = text:gsub("<pre[^>]*>", "\n")
  text = text:gsub("</pre>", "\n")
  text = text:gsub("<code[^>]*>", "`")
  text = text:gsub("</code>", "`")
  text = text:gsub("<[^>]+>", "")
  text = decode_entities(text)
  text = text:gsub("\n%s+\n", "\n\n")
  text = text:gsub("\n\n\n+", "\n\n")

  return vim.trim(text)
end

local function pick_hl(name, fallback)
  return vim.fn.hlexists(name) == 1 and name or fallback
end

local function add_matches(bufnr, row, line, pattern, hl_group, plain)
  local start = 1
  while start <= #line do
    local s, e = line:find(pattern, start, plain == true)
    if not s then
      break
    end
    vim.api.nvim_buf_add_highlight(bufnr, statement_ns, hl_group, row, s - 1, e)
    start = e + 1
  end
end

local function style_statement_buffer(bufnr)
  if not bufnr or not vim.api.nvim_buf_is_valid(bufnr) then
    return
  end

  local name = vim.api.nvim_buf_get_name(bufnr)
  if not name:match("statement%.md$") and not name:match("enunciado%.md$") then
    return
  end

  vim.api.nvim_buf_clear_namespace(bufnr, statement_ns, 0, -1)

  vim.api.nvim_set_option_value("filetype", "text", { buf = bufnr })

  for _, win in ipairs(vim.api.nvim_list_wins()) do
    if vim.api.nvim_win_is_valid(win) and vim.api.nvim_win_get_buf(win) == bufnr then
      vim.api.nvim_set_option_value("wrap", true, { win = win })
      vim.api.nvim_set_option_value("linebreak", true, { win = win })
      vim.api.nvim_set_option_value("number", false, { win = win })
      vim.api.nvim_set_option_value("relativenumber", false, { win = win })
    end
  end

  local hls = {
    title = pick_hl("leetcode_followup", "Title"),
    muted = pick_hl("leetcode_alt", "Comment"),
    example = pick_hl("leetcode_example", "DiagnosticHint"),
    constraints = pick_hl("leetcode_constraints", "DiagnosticInfo"),
    header = pick_hl("leetcode_header", "SpecialChar"),
    code = pick_hl("leetcode_code", "Type"),
    list = pick_hl("leetcode_list", "SpecialChar"),
    link = pick_hl("leetcode_link", "Underlined"),
    easy = pick_hl("leetcode_easy", "DiagnosticOk"),
    medium = pick_hl("leetcode_medium", "DiagnosticWarn"),
    hard = pick_hl("leetcode_hard", "DiagnosticError"),
  }

  local lines = vim.api.nvim_buf_get_lines(bufnr, 0, -1, false)
  for i, line in ipairs(lines) do
    local row = i - 1

    if i == 1 and line ~= "" then
      vim.api.nvim_buf_add_highlight(bufnr, statement_ns, hls.title, row, 0, -1)
    end

    if line:match("^Difficulty:%s*") then
      add_matches(bufnr, row, line, "Difficulty:", hls.header, true)
      local diff = line:match("^Difficulty:%s*(%a+)")
      if diff then
        local group = hls.muted
        local key = diff:lower()
        if key == "easy" then
          group = hls.easy
        elseif key == "medium" then
          group = hls.medium
        elseif key == "hard" then
          group = hls.hard
        end
        add_matches(bufnr, row, line, diff, group, true)
      end
    end

    if line:match("^URL:%s*") then
      add_matches(bufnr, row, line, "URL:", hls.header, true)
      add_matches(bufnr, row, line, "https?://%S+", hls.link, false)
    end

    if line:match("Example%s*%d*:%s*$") then
      vim.api.nvim_buf_add_highlight(bufnr, statement_ns, hls.example, row, 0, -1)
    end

    if line:match("^Constraints:%s*$") then
      vim.api.nvim_buf_add_highlight(bufnr, statement_ns, hls.constraints, row, 0, -1)
    end

    add_matches(bufnr, row, line, "Input:", hls.header, true)
    add_matches(bufnr, row, line, "Output:", hls.header, true)
    add_matches(bufnr, row, line, "Explanation:", hls.header, true)
    add_matches(bufnr, row, line, "Follow%-?up:", hls.header, false)

    local s_num, e_num = line:find("^%s*%d+%.")
    if s_num then
      vim.api.nvim_buf_add_highlight(bufnr, statement_ns, hls.list, row, s_num - 1, e_num)
    end

    local tick_start = 1
    while tick_start <= #line do
      local s = line:find("`", tick_start, true)
      if not s then
        break
      end
      local e = line:find("`", s + 1, true)
      if not e then
        break
      end
      vim.api.nvim_buf_add_highlight(bufnr, statement_ns, hls.code, row, s - 1, e)
      tick_start = e + 1
    end
  end
end

local function write_file(path, content)
  local lines = {}
  if content ~= "" then
    lines = vim.split(content, "\n", { plain = true })
  end

  local ok, err = pcall(vim.fn.writefile, lines, path)
  if not ok then
    return nil, err
  end

  return true
end

local function current_question()
  local ok_utils, utils = pcall(require, "leetcode.utils")
  if not ok_utils then
    return nil, "leetcode.nvim is not available"
  end

  local ok_q, q = pcall(utils.curr_question)
  if not ok_q or not q or not q.q then
    return nil, "Open a LeetCode problem first"
  end

  return q
end

local function open_questions()
  local lc_state = rawget(_G, "_Lc_state")
  local questions = lc_state and lc_state.questions or nil
  if type(questions) ~= "table" then
    return {}
  end

  local valid = {}
  for _, q in ipairs(questions) do
    if q and q.q and q.bufnr and vim.api.nvim_buf_is_valid(q.bufnr) then
      table.insert(valid, q)
    end
  end

  return valid
end

local function current_question_silent()
  local tabp = vim.api.nvim_get_current_tabpage()
  for _, q in ipairs(open_questions()) do
    local ok_tab, q_tab = pcall(vim.api.nvim_win_get_tabpage, q.winid)
    if ok_tab and q_tab == tabp then
      return q
    end
  end
end

local function slug_from_dir(path)
  if type(path) ~= "string" or path == "" then
    return nil
  end

  local tail = vim.fn.fnamemodify(path, ":t")
  return tail:match("^%d+%-(.+)$")
end

local function resolve_question_for_sync()
  local q = current_question_silent()
  if q then
    return q
  end

  local questions = open_questions()
  if #questions == 0 then
    return nil, "No LeetCode question tab is open. Open one first with :Leet"
  end

  local candidates = {
    slug_from_dir(vim.fn.fnamemodify(vim.api.nvim_buf_get_name(0), ":p:h")),
    slug_from_dir(vim.fn.getcwd()),
    slug_from_dir(state.last_export_dir),
  }

  for _, slug in ipairs(candidates) do
    if type(slug) == "string" and slug ~= "" then
      for _, question in ipairs(questions) do
        if question.q and question.q.title_slug == slug then
          return question
        end
      end
    end
  end

  if #questions == 1 then
    return questions[1]
  end

  return nil, "Could not infer question. Go to that LeetCode tab and run :LeetSync again"
end

local function question_code(question)
  local range = question:editor_section_range("code")
  if not range or not range.complete then
    return nil, "Code section not found"
  end

  local lines = vim.api.nvim_buf_get_lines(question.bufnr, range.start_i - 1, range.end_i, false)
  return table.concat(lines, "\n")
end

local function statement_markdown(question)
  local q = question.q
  local lines = {
    string.format("%s. %s", tostring(q.frontend_id or "?"), q.title or "Untitled"),
    string.format("Difficulty: %s", q.difficulty or "Unknown"),
  }

  if question.cache and question.cache.link then
    table.insert(lines, string.format("URL: %s", question.cache.link))
  end

  table.insert(lines, "")
  table.insert(lines, html_to_text(q.content or ""))

  return table.concat(lines, "\n")
end

local function examples_text(question)
  local examples = {}
  local statement = html_to_text((question.q and question.q.content) or "")
  local current = nil
  local mode = nil

  local function push_current()
    if not current then
      return
    end

    local input = vim.trim(table.concat(current.input_lines, "\n"))
    local output = vim.trim(table.concat(current.output_lines, "\n"))
    if input ~= "" and output ~= "" then
      table.insert(examples, { input = input, output = output })
    end

    current = nil
    mode = nil
  end

  for _, raw_line in ipairs(vim.split(statement, "\n", { plain = true })) do
    local line = vim.trim(raw_line)

    if line:match("^Example%s*%d*:%s*Input:%s*") then
      line = line:gsub("^Example%s*%d*:%s*", "")
    end

    local inline_input, inline_output = line:match("^Input:%s*(.-)%s*Output:%s*(.+)$")
    if inline_input and inline_output then
      push_current()
      current = { input_lines = { vim.trim(inline_input) }, output_lines = { vim.trim(inline_output) } }
      push_current()
      goto continue
    end

    if line:match("^Example%s*%d*:?$") then
      push_current()
    elseif line:match("^Input:%s*") then
      push_current()
      current = { input_lines = {}, output_lines = {} }
      mode = "input"

      local value = vim.trim(line:gsub("^Input:%s*", ""))
      if value ~= "" then
        table.insert(current.input_lines, value)
      end
    elseif line:match("^Output:%s*") then
      if not current then
        current = { input_lines = {}, output_lines = {} }
      end
      mode = "output"

      local value = vim.trim(line:gsub("^Output:%s*", ""))
      value = vim.trim(value:gsub("%s*Explanation:%s*.*$", ""))
      value = vim.trim(value:gsub("%s*Constraints:%s*.*$", ""))
      if value ~= "" then
        table.insert(current.output_lines, value)
      end
    elseif line:match("^Explanation:%s*") or line:match("^Constraints:%s*") or line:match("^Follow%-?up:%s*") then
      push_current()
    elseif line ~= "" and current and mode == "input" then
      table.insert(current.input_lines, line)
    elseif line ~= "" and current and mode == "output" then
      table.insert(current.output_lines, line)
    end

    ::continue::
  end

  push_current()

  local q = question.q or {}
  local metadata = q.meta_data or {}
  local params = metadata.params or {}
  local param_names = {}
  if type(params) == "table" then
    for _, param in ipairs(params) do
      if type(param) == "table" and type(param.name) == "string" then
        table.insert(param_names, param.name)
      end
    end
  end

  return {
    method_name = type(metadata.name) == "string" and metadata.name or "",
    param_names = param_names,
    items = examples,
  }
end

local function normalize_python_literal(value)
  local text = vim.trim(value or "")
  text = text:gsub("%f[%w]null%f[%W]", "None")
  text = text:gsub("%f[%w]true%f[%W]", "True")
  text = text:gsub("%f[%w]false%f[%W]", "False")
  return text
end

local function split_top_level_csv(text)
  local parts = {}
  local buf = {}
  local depth = 0
  local quote = nil
  local escaped = false

  for i = 1, #text do
    local ch = text:sub(i, i)

    if quote then
      table.insert(buf, ch)
      if escaped then
        escaped = false
      elseif ch == "\\" then
        escaped = true
      elseif ch == quote then
        quote = nil
      end
    else
      if ch == "'" or ch == '"' then
        quote = ch
        table.insert(buf, ch)
      elseif ch == "[" or ch == "{" or ch == "(" then
        depth = depth + 1
        table.insert(buf, ch)
      elseif ch == "]" or ch == "}" or ch == ")" then
        depth = math.max(0, depth - 1)
        table.insert(buf, ch)
      elseif ch == "," and depth == 0 then
        local part = vim.trim(table.concat(buf))
        if part ~= "" then
          table.insert(parts, part)
        end
        buf = {}
      else
        table.insert(buf, ch)
      end
    end
  end

  local tail = vim.trim(table.concat(buf))
  if tail ~= "" then
    table.insert(parts, tail)
  end

  return parts
end

local function parse_example_args(example_input, param_names)
  local named = {}
  local named_order = {}
  local positional = {}

  for _, raw_line in ipairs(vim.split(example_input or "", "\n", { plain = true })) do
    local line = vim.trim(raw_line)
    if line ~= "" then
      for _, chunk in ipairs(split_top_level_csv(line)) do
        local name, value = chunk:match("^([%a_][%w_]*)%s*=%s*(.+)$")
        if name and value then
          if named[name] == nil then
            table.insert(named_order, name)
          end
          named[name] = normalize_python_literal(value)
        else
          table.insert(positional, normalize_python_literal(chunk))
        end
      end
    end
  end

  local args = {}
  if #param_names > 0 then
    for _, name in ipairs(param_names) do
      if named[name] ~= nil then
        table.insert(args, named[name])
      elseif #positional > 0 then
        table.insert(args, table.remove(positional, 1))
      end
    end
  else
    for _, name in ipairs(named_order) do
      table.insert(args, named[name])
    end
  end

  for _, value in ipairs(positional) do
    table.insert(args, value)
  end

  return args
end

local function examples_file_text(payload)
  local lines = {}
  for i, item in ipairs(payload.items) do
    table.insert(lines, string.format("Case %d", i))
    table.insert(lines, "Input:")
    table.insert(lines, item.input)
    table.insert(lines, "Output:")
    table.insert(lines, item.output)
    if i < #payload.items then
      table.insert(lines, "")
    end
  end

  return table.concat(lines, "\n")
end

local function prepare_local_code(code)
  local has_typing_import = code:match("^%s*from%s+typing%s+import[^\r\n]*")
    or code:match("^%s*import%s+typing[^\r\n]*")
  local typing_names = {
    "List",
    "Optional",
    "Dict",
    "Set",
    "Tuple",
    "Any",
    "Union",
    "Callable",
    "Iterable",
    "Iterator",
    "Generator",
    "Sequence",
    "Mapping",
    "Literal",
    "Type",
  }

  local needs_typing = false
  for _, name in ipairs(typing_names) do
    if code:match("%f[%a]" .. name .. "%f[%A]") then
      needs_typing = true
      break
    end
  end

  if needs_typing and not has_typing_import then
    return "from typing import *\n\n" .. code
  end

  return code
end

local function solution_source(code, payload)
  local normalized_code = prepare_local_code(code)
  local lines = { normalized_code, "", "if __name__ == \"__main__\":", "    solver = Solution()" }

  if payload.method_name == "" then
    table.insert(lines, "    raise RuntimeError(\"Could not detect method name from LeetCode metadata\")")
  end

  local asserts_added = 0
  for i, item in ipairs(payload.items) do
    local args = parse_example_args(item.input, payload.param_names)
    local expected = normalize_python_literal(item.output)
    if payload.method_name ~= "" and expected ~= "" then
      table.insert(
        lines,
        string.format("    assert solver.%s(%s) == %s", payload.method_name, table.concat(args, ", "), expected)
      )
      asserts_added = asserts_added + 1
    else
      table.insert(lines, string.format("    # Example %d needs manual assertion", i))
    end
  end

  if asserts_added > 0 then
    table.insert(lines, "    print(\"All example asserts passed\")")
  else
    table.insert(lines, "    print(\"No auto-asserts generated. Check examples.txt\")")
  end

  table.insert(lines, "")
  return table.concat(lines, "\n")
end

local function runner_source(_)
  local lines = {
    "import runpy",
    "",
    "if __name__ == \"__main__\":",
    "    runpy.run_path(\"solution.py\", run_name=\"__main__\")",
    "",
  }

  return table.concat(lines, "\n")
end

local function pick_python(root)
  local vpy = venv_python(root)
  if vim.fn.filereadable(vpy) ~= 1 then
    return nil, "LeetLocal .venv is missing in cwd. Run :LeetLocalVenv"
  end

  return vpy
end

local function ensure_dir(path)
  if vim.fn.isdirectory(path) == 1 then
    return true
  end

  local ok = vim.fn.mkdir(path, "p")
  if ok == 0 then
    return nil, "Could not create directory: " .. path
  end

  return true
end

local function ensure_runtime(root)
  if state.venv_ready_by_root[root] then
    return true
  end

  local ok_dir, err_dir = ensure_dir(root)
  if not ok_dir then
    return nil, err_dir
  end

  local vpy = venv_python(root)
  if vim.fn.filereadable(vpy) ~= 1 then
    local py = system_python()
    if not py then
      return nil, "python3/python is not available in PATH"
    end

    notify("Creating virtualenv in " .. joinpath(root, ".venv") .. " ...")
    local ok_venv, err_venv = run_command({ py, "-m", "venv", joinpath(root, ".venv") }, root)
    if not ok_venv then
      return nil, "Failed creating .venv: " .. err_venv
    end
  end

  local ok_debugpy = run_command({ vpy, "-c", "import debugpy" }, root)
  if not ok_debugpy then
    local ok_pip = run_command({ vpy, "-m", "pip", "--version" }, root)
    if not ok_pip then
      notify("Bootstrapping pip in .venv ...")
      local ok_ensurepip, err_ensurepip = run_command({ vpy, "-m", "ensurepip", "--upgrade" }, root)
      if not ok_ensurepip then
        return nil, "Failed bootstrapping pip in .venv: " .. err_ensurepip
      end
    end

    notify("Installing debugpy in .venv ...")
    local ok_install, err_install = run_command({ vpy, "-m", "pip", "install", "debugpy" }, root)
    if not ok_install then
      return nil, "Failed installing debugpy: " .. err_install
    end
  end

  state.venv_ready_by_root[root] = true
  return true
end

local function workspace_folder_name(question)
  local q = question.q or {}
  return string.format("%s-%s", tostring(q.frontend_id or "problem"), slugify(q.title_slug or q.title))
end

function M.export_question(question, target_dir)
  local folder_name = workspace_folder_name(question)
  local dir = target_dir or joinpath(resolve_base_dir(), folder_name)

  local ok_dir, err_dir = ensure_dir(dir)
  if not ok_dir then
    return nil, err_dir
  end

  local code, err_code = question_code(question)
  if not code then
    return nil, err_code
  end

  local files = {
    statement = joinpath(dir, STATEMENT_MD),
    examples = joinpath(dir, "examples.txt"),
    solution = joinpath(dir, "solution.py"),
    runner = joinpath(dir, "run_examples.py"),
  }

  local payload = examples_text(question)

  local writes = {
    { path = files.statement, content = statement_markdown(question) },
    { path = files.examples, content = examples_file_text(payload) },
    { path = files.solution, content = solution_source(code, payload) },
    { path = files.runner, content = runner_source(question) },
  }

  for _, item in ipairs(writes) do
    local ok_write, err_write = write_file(item.path, item.content)
    if not ok_write then
      return nil, string.format("Failed writing %s: %s", item.path, err_write)
    end
  end

  return {
    dir = dir,
    files = files,
  }
end

local function workspace_dir_for(question)
  local dir = state.dirs_by_buf[question.bufnr]
  if not dir then
    local slug = question.cache and question.cache.title_slug
    dir = slug and state.dirs_by_slug[slug] or nil
  end

  if not dir then
    local q = question.q or {}
    local folder_name = string.format("%s-%s", tostring(q.frontend_id or "problem"), slugify(q.title_slug or q.title))
    local candidate = joinpath(resolve_base_dir(), folder_name)
    if vim.fn.isdirectory(candidate) == 1 then
      dir = candidate
    end
  end

  return dir
end

local function leading_ws_len(line)
  local ws = line:match("^(%s*)") or ""
  local tabstop = (vim.o.tabstop and vim.o.tabstop > 0) and vim.o.tabstop or 8
  local width = 0

  for i = 1, #ws do
    local ch = ws:sub(i, i)
    if ch == "\t" then
      width = width + (tabstop - (width % tabstop))
    else
      width = width + 1
    end
  end

  return width
end

local function leading_ws_prefix(line)
  return line:match("^(%s*)") or ""
end

local function is_blank(line)
  return vim.trim(line or "") == ""
end

local function escape_pattern(text)
  return tostring(text or ""):gsub("([^%w])", "%%%1")
end

local function slice_lines(lines, start_i, end_i)
  local out = {}
  for i = start_i, end_i do
    table.insert(out, lines[i])
  end
  return out
end

local function find_class_bounds(lines, class_name)
  local class_pat = "^%s*class%s+" .. escape_pattern(class_name) .. "%s*[%(:]"
  local start_i = nil
  local class_indent = nil

  for i, line in ipairs(lines) do
    if line:match(class_pat) then
      start_i = i
      class_indent = leading_ws_len(line)
      break
    end
  end

  if not start_i then
    return nil
  end

  local end_i = #lines
  for i = start_i + 1, #lines do
    local line = lines[i]
    if not is_blank(line) and leading_ws_len(line) <= class_indent and not line:match("^%s*#") then
      end_i = i - 1
      break
    end
  end

  return {
    start_i = start_i,
    end_i = end_i,
    indent = class_indent,
    indent_str = lines[start_i]:match("^(%s*)") or "",
  }
end

local function find_method_bounds(lines, method_name, class_bounds)
  local def_pat = "^%s*def%s+" .. escape_pattern(method_name) .. "%s*%("
  local def_i = nil
  local method_indent = nil

  for i = class_bounds.start_i + 1, class_bounds.end_i do
    local line = lines[i]
    if line:match(def_pat) and leading_ws_len(line) > class_bounds.indent then
      def_i = i
      method_indent = leading_ws_len(line)
      break
    end
  end

  if not def_i then
    return nil
  end

  local start_i = def_i
  for i = def_i - 1, class_bounds.start_i + 1, -1 do
    local line = lines[i]
    if line:match("^%s*@") and leading_ws_len(line) == method_indent then
      start_i = i
    else
      break
    end
  end

  local end_i = class_bounds.end_i
  for i = def_i + 1, class_bounds.end_i do
    local line = lines[i]
    if not is_blank(line) and leading_ws_len(line) <= method_indent then
      end_i = i - 1
      break
    end
  end

  return {
    start_i = start_i,
    end_i = end_i,
    indent = method_indent,
  }
end

local function normalize_method_lines(lines, target_indent)
  local source_prefix = ""
  for _, line in ipairs(lines) do
    if not is_blank(line) then
      source_prefix = leading_ws_prefix(line)
      break
    end
  end

  local out = {}
  for _, line in ipairs(lines) do
    if is_blank(line) then
      table.insert(out, "")
    else
      local trimmed = line
      if source_prefix ~= "" and trimmed:sub(1, #source_prefix) == source_prefix then
        trimmed = trimmed:sub(#source_prefix + 1)
      end

      table.insert(out, target_indent .. trimmed)
    end
  end

  return out
end

local function load_solution_method_lines(solution_path, method_name)
  local ok_read, source_lines = pcall(vim.fn.readfile, solution_path)
  if not ok_read then
    return nil, "Could not read " .. solution_path
  end

  local class_bounds = find_class_bounds(source_lines, "Solution")
  if not class_bounds then
    return nil, "Class Solution not found in local solution.py"
  end

  local method_bounds = find_method_bounds(source_lines, method_name, class_bounds)
  if not method_bounds then
    return nil, string.format("Method %s not found in local solution.py", method_name)
  end

  return slice_lines(source_lines, method_bounds.start_i, method_bounds.end_i)
end

local function replace_question_method(question, method_name, method_lines)
  local range = question:editor_section_range("code")
  if not range or not range.complete then
    return nil, "Could not locate @leet code section"
  end

  local code_lines = vim.api.nvim_buf_get_lines(question.bufnr, range.start_i - 1, range.end_i, false)
  local class_bounds = find_class_bounds(code_lines, "Solution")
  if not class_bounds then
    return nil, "Class Solution not found in LeetCode buffer"
  end

  local target_indent = class_bounds.indent_str .. "    "
  local new_method_lines = normalize_method_lines(method_lines, target_indent)

  local method_bounds = find_method_bounds(code_lines, method_name, class_bounds)
  if method_bounds then
    for i = method_bounds.start_i, method_bounds.end_i do
      code_lines[i] = nil
    end

    local compact = {}
    for _, line in ipairs(code_lines) do
      if line ~= nil then
        table.insert(compact, line)
      end
    end
    code_lines = compact

    local insert_at = method_bounds.start_i
    for i = #new_method_lines, 1, -1 do
      table.insert(code_lines, insert_at, new_method_lines[i])
    end
  else
    local insert_at = class_bounds.end_i + 1
    if insert_at > 1 and not is_blank(code_lines[insert_at - 1] or "") then
      table.insert(code_lines, insert_at, "")
      insert_at = insert_at + 1
    end

    for i = #new_method_lines, 1, -1 do
      table.insert(code_lines, insert_at, new_method_lines[i])
    end
  end

  question:editor_section_replace(code_lines, "code")
  return true
end

function M.sync_method()
  local question, err_question = resolve_question_for_sync()
  if not question then
    notify(err_question, vim.log.levels.WARN)
    return
  end

  local method_name = (((question.q or {}).meta_data) or {}).name
  if type(method_name) ~= "string" or method_name == "" then
    notify("Could not detect LeetCode method name", vim.log.levels.ERROR)
    return
  end

  local dir = workspace_dir_for(question)
  if not dir then
    notify("Local workspace not found. Run :LeetLocal first", vim.log.levels.WARN)
    return
  end

  local solution_path = joinpath(dir, "solution.py")
  if vim.fn.filereadable(solution_path) ~= 1 then
    notify("solution.py not found in " .. dir, vim.log.levels.WARN)
    return
  end

  local method_lines, err_method = load_solution_method_lines(solution_path, method_name)
  if not method_lines then
    notify(err_method, vim.log.levels.ERROR)
    return
  end

  local ok_replace, err_replace = replace_question_method(question, method_name, method_lines)
  if not ok_replace then
    notify(err_replace, vim.log.levels.ERROR)
    return
  end

  notify(string.format("Synced method %s from local solution.py", method_name))
end

local function workspace_dir_for_open()
  local question = current_question_silent()
  if question then
    local q_dir = workspace_dir_for(question)
    if q_dir then
      return q_dir, question
    end
  end

  local current_path = vim.api.nvim_buf_get_name(0)
  if current_path ~= "" then
    local dir = vim.fn.fnamemodify(current_path, ":p:h")
    if vim.fn.filereadable(joinpath(dir, STATEMENT_MD)) == 1 or vim.fn.filereadable(joinpath(dir, LEGACY_STATEMENT_MD)) == 1 then
      return dir, nil
    end
  end

  local cwd = vim.fn.getcwd()
  if vim.fn.filereadable(joinpath(cwd, STATEMENT_MD)) == 1 or vim.fn.filereadable(joinpath(cwd, LEGACY_STATEMENT_MD)) == 1 then
    return cwd, nil
  end

  if state.last_export_dir and vim.fn.isdirectory(state.last_export_dir) == 1 then
    return state.last_export_dir, nil
  end

  return nil, nil
end

local function ensure_workspace_files(dir, question)
  local statement_path = joinpath(dir, STATEMENT_MD)
  if vim.fn.filereadable(statement_path) ~= 1 then
    local legacy_statement_path = joinpath(dir, LEGACY_STATEMENT_MD)
    if vim.fn.filereadable(legacy_statement_path) == 1 then
      statement_path = legacy_statement_path
    end
  end
  local solution_path = joinpath(dir, "solution.py")

  if question and (vim.fn.filereadable(statement_path) ~= 1 or vim.fn.filereadable(solution_path) ~= 1) then
    local exported, err_export = M.export_question(question, dir)
    if not exported then
      return nil, err_export or "Failed exporting local files"
    end

    statement_path = exported.files.statement
    solution_path = exported.files.solution
  end

  return {
    statement = statement_path,
    solution = solution_path,
  }
end

local function open_solution_in_question_layout(question, solution_path)
  if not question or not question.winid or not vim.api.nvim_win_is_valid(question.winid) then
    return nil, "Question window is not available"
  end

  local ok_tab, tabp = pcall(vim.api.nvim_win_get_tabpage, question.winid)
  if ok_tab and tabp then
    pcall(vim.api.nvim_set_current_tabpage, tabp)
  end

  if question.description then
    pcall(function()
      question.description:show()
    end)
  end

  local bufnr = vim.fn.bufadd(solution_path)
  if bufnr == 0 then
    return nil, "Failed to open local solution buffer"
  end

  vim.fn.bufload(bufnr)
  vim.api.nvim_set_option_value("buflisted", true, { buf = bufnr })

  local restore_winfixbuf = false
  local ok_get_fix, has_winfixbuf = pcall(vim.api.nvim_get_option_value, "winfixbuf", { win = question.winid })
  if ok_get_fix and has_winfixbuf then
    restore_winfixbuf = true
    pcall(vim.api.nvim_set_option_value, "winfixbuf", false, { win = question.winid })
  end

  local ok_set_buf, err_set_buf = pcall(vim.api.nvim_win_set_buf, question.winid, bufnr)

  if restore_winfixbuf then
    pcall(vim.api.nvim_set_option_value, "winfixbuf", true, { win = question.winid })
  end

  if not ok_set_buf then
    return nil, "Failed to place local code in question window: " .. tostring(err_set_buf)
  end

  vim.api.nvim_set_current_win(question.winid)

  return true
end

function M.attach(question, force)
  if not question or not question.bufnr then
    return
  end

  local slug = question.cache and question.cache.title_slug
  local has_workspace = false
  if slug and state.dirs_by_slug[slug] then
    state.dirs_by_buf[question.bufnr] = state.dirs_by_slug[slug]
    has_workspace = true
  end

  if not has_workspace and slug then
    local dir = workspace_dir_for(question)
    if dir then
      state.dirs_by_slug[slug] = dir
      state.dirs_by_buf[question.bufnr] = dir
      has_workspace = true
    end
  end

  if not has_workspace and not force then
    return
  end

  vim.keymap.set("n", "<F5>", function()
    require("local_leetcode").run_current()
  end, {
    buffer = question.bufnr,
    silent = true,
    desc = "LeetLocal: run examples",
  })
end

local function attach_all_open_questions(force)
  for _, question in ipairs(open_questions()) do
    M.attach(question, force)
  end
end

function M.activate_current()
  local cwd = resolve_base_dir()

  local question, err_question = current_question()
  if not question then
    notify(err_question, vim.log.levels.WARN)
    return
  end

  if question.lang ~= "python3" then
    notify("LeetLocal currently supports python3 only", vim.log.levels.WARN)
    return
  end

  local ok_runtime, err_runtime = ensure_runtime(cwd)
  if not ok_runtime then
    notify(err_runtime, vim.log.levels.ERROR)
    return
  end

  local exported, err_export = M.export_question(question, joinpath(cwd, workspace_folder_name(question)))
  if not exported then
    notify(err_export, vim.log.levels.ERROR)
    return
  end

  local slug = question.cache and question.cache.title_slug
  if slug then
    state.dirs_by_slug[slug] = exported.dir
  end
  state.dirs_by_buf[question.bufnr] = exported.dir
  state.last_export_dir = exported.dir

  M.attach(question, true)

  local ok_layout, err_layout = open_solution_in_question_layout(question, exported.files.solution)
  if ok_layout then
    notify("Local workspace + debug layout ready in cwd: " .. cwd .. " -> " .. exported.dir)
    return
  end

  vim.cmd("vsplit " .. vim.fn.fnameescape(exported.files.solution))
  notify("Local workspace ready in cwd: " .. cwd .. " -> " .. exported.dir .. (err_layout and (" (" .. err_layout .. ")") or ""))
end

function M.run_current()
  local cwd = resolve_base_dir()

  local question, err_question = current_question()
  if not question then
    notify(err_question, vim.log.levels.WARN)
    return
  end

  local dir = workspace_dir_for(question)

  if not dir then
    notify("Run :LeetLocal first for this problem", vim.log.levels.WARN)
    return
  end

  local ok_runtime, err_runtime = ensure_runtime(cwd)
  if not ok_runtime then
    notify(err_runtime, vim.log.levels.ERROR)
    return
  end

  local exported, err_export = M.export_question(question, dir)
  if not exported then
    notify(err_export, vim.log.levels.ERROR)
    return
  end

  local python, err_python = pick_python(cwd)
  if not python then
    notify(err_python, vim.log.levels.ERROR)
    return
  end

  state.last_export_dir = exported.dir
  vim.cmd("botright 12split")
  local ok_term = pcall(vim.fn.termopen, { python, exported.files.solution }, { cwd = exported.dir })
  if not ok_term then
    local command = string.format("%s %s", vim.fn.shellescape(python), vim.fn.shellescape(exported.files.solution))
    vim.fn.termopen(command, { cwd = exported.dir })
  end
  vim.cmd("startinsert")
end

function M.setup(_)
  if M._setup_done then
    return
  end

  attach_all_open_questions(false)

  vim.api.nvim_create_user_command("LeetLocal", function()
    require("local_leetcode").activate_current()
  end, {
    desc = "Create local LeetCode workspace and enable F5",
  })

  vim.api.nvim_create_user_command("LeetLocalVenv", function()
    local cwd = resolve_base_dir()
    local ok_runtime, err_runtime = ensure_runtime(cwd)
    if not ok_runtime then
      notify(err_runtime, vim.log.levels.ERROR)
      return
    end

    notify("LeetLocal .venv ready in cwd: " .. cwd .. " -> " .. joinpath(cwd, ".venv"))
  end, {
    desc = "Create/update LeetLocal .venv with debugpy",
  })

  vim.api.nvim_create_user_command("LeetLocalOpen", function()
    local dir, question = workspace_dir_for_open()
    if not dir then
      notify("Run :LeetLocal first or open a LeetLocal workspace folder", vim.log.levels.WARN)
      return
    end

    local files, err_files = ensure_workspace_files(dir, question)
    if not files then
      notify(err_files, vim.log.levels.ERROR)
      return
    end

    if vim.fn.filereadable(files.statement) == 1 then
      vim.cmd("vsplit " .. vim.fn.fnameescape(files.statement))
      style_statement_buffer(vim.api.nvim_get_current_buf())
      notify("Opened statement: " .. files.statement)
      return
    end

    notify("Could not find statement.md in " .. dir, vim.log.levels.WARN)
  end, {
    desc = "Open local statement in Neovim split",
  })

  vim.api.nvim_create_user_command("LeetLocalCode", function()
    require("local_leetcode").activate_current()
  end, {
    desc = "Alias for LeetLocal",
  })

  vim.api.nvim_create_user_command("LeetLocalSync", function()
    require("local_leetcode").sync_method()
  end, {
    desc = "Sync local method into LeetCode buffer",
  })

  vim.api.nvim_create_user_command("LeetSync", function()
    require("local_leetcode").sync_method()
  end, {
    desc = "Sync local method into LeetCode buffer",
  })

  local statement_group = vim.api.nvim_create_augroup("LeetLocalStatement", { clear = true })
  vim.api.nvim_create_autocmd({ "BufReadPost", "BufWinEnter", "TextChanged", "TextChangedI", "ColorScheme" }, {
    group = statement_group,
    pattern = { "*/statement.md", "*/enunciado.md" },
    callback = function(args)
      vim.schedule(function()
        style_statement_buffer(args.buf)
      end)
    end,
  })

  local attach_group = vim.api.nvim_create_augroup("LeetLocalAttach", { clear = true })
  vim.api.nvim_create_autocmd({ "BufEnter", "TabEnter" }, {
    group = attach_group,
    callback = function()
      attach_all_open_questions(false)
    end,
  })

  vim.cmd([[cnoreabbrev <expr> leet_local getcmdtype() == ':' && getcmdline() == 'leet_local' ? 'LeetLocal' : 'leet_local']])
  vim.cmd([[cnoreabbrev <expr> leet_local_venv getcmdtype() == ':' && getcmdline() == 'leet_local_venv' ? 'LeetLocalVenv' : 'leet_local_venv']])
  vim.cmd([[cnoreabbrev <expr> leet_local_open getcmdtype() == ':' && getcmdline() == 'leet_local_open' ? 'LeetLocalOpen' : 'leet_local_open']])
  vim.cmd([[cnoreabbrev <expr> leet_local_code getcmdtype() == ':' && getcmdline() == 'leet_local_code' ? 'LeetLocal' : 'leet_local_code']])
  vim.cmd([[cnoreabbrev <expr> leet_local_sync getcmdtype() == ':' && getcmdline() == 'leet_local_sync' ? 'LeetLocalSync' : 'leet_local_sync']])
  vim.cmd([[cnoreabbrev <expr> leet_sync getcmdtype() == ':' && getcmdline() == 'leet_sync' ? 'LeetSync' : 'leet_sync']])

  M._setup_done = true
end

return M
