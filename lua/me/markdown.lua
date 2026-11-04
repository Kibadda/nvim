local M = {}

--- @class me.markdown.session
--- @field buf integer
--- @field version integer
--- @field html string
--- @field clients table<uv.uv_tcp_t, boolean>
--- @field server uv.uv_tcp_t
--- @field port integer
--- @field timer uv.uv_timer_t
--- @field group integer
--- @field page string

--- @type me.markdown.session[]
local sessions = {}

--- @param text string
local function html_escape(text)
  return (
    text:gsub("[&<>\"']", {
      ["&"] = "&amp;",
      ["<"] = "&lt;",
      [">"] = "&gt;",
      ['"'] = "&quot;",
      ["'"] = "&#39;",
    })
  )
end

--- @param text string
local function render_inline_text(text)
  local s = html_escape(text)
  s = s:gsub("!%[(.-)%]%((.-)%)", '<img src="%2" alt="%1">')
  s = s:gsub("%[(.-)%]%((.-)%)", '<a href="%2">%1</a>')
  s = s:gsub("%*%*%*(.-)%*%*%*", "<strong><em>%1</em></strong>")
  s = s:gsub("%*%*(.-)%*%*", "<strong>%1</strong>")
  s = s:gsub("__(.-)__", "<strong>%1</strong>")
  s = s:gsub("%*(.-)%*", "<em>%1</em>")
  s = s:gsub("~~(.-)~~", "<del>%1</del>")
  return s
end

--- @param text string
local function render_inline(text)
  local out = {}
  local pos = 1

  while true do
    local s, e = text:find("`[^`]+`", pos)
    if not s then
      table.insert(out, render_inline_text(text:sub(pos)))
      break
    end

    if s > pos then
      table.insert(out, render_inline_text(text:sub(pos, s - 1)))
    end

    table.insert(out, "<code>" .. html_escape(text:sub(s + 1, e - 1)) .. "</code>")
    pos = e + 1
  end

  return table.concat(out)
end

--- @param line string
--- @return boolean
local function is_hr(line)
  return line:match "^%s*%-%-%-+%s*$" or line:match "^%s*%*%*%*+%s*$" or line:match "^%s*___+%s*$"
end

--- @param line string
local function is_block_start(line)
  return line:match "^%s*$" ~= nil
    or line:match "^%s*```" ~= nil
    or line:match "^#+%s+" ~= nil
    or line:match "^%s*>%s?" ~= nil
    or line:match "^%s*[-*+]%s+" ~= nil
    or line:match "^%s*%d+%.%s+" ~= nil
    or is_hr(line) ~= nil
    or line:find("|", 1, true) ~= nil
end

--- Splits a table row into trimmed cells. `\|` is kept as a literal pipe.
--- @param row string
local function split_table_row(row)
  local s = row:gsub("\\%|", "\1")
  s = s:gsub("^%s*|", "")
  s = s:gsub("|%s*$", "")

  local cells = {}
  local pos = 1
  while true do
    local pipe = s:find("|", pos, true)
    if not pipe then
      table.insert(cells, s:sub(pos))
      break
    end
    table.insert(cells, s:sub(pos, pipe - 1))
    pos = pipe + 1
  end

  for idx, cell in ipairs(cells) do
    cells[idx] = (cell:match "^%s*(.-)%s*$" or cell):gsub("\1", "|")
  end

  return cells
end

--- @param line string
local function is_delimiter_row(line)
  if not line:find("|", 1, true) then
    return false
  end

  local cells = split_table_row(line)
  if #cells == 0 then
    return false
  end

  for _, cell in ipairs(cells) do
    if not cell:match "^:?%-+:?$" then
      return false
    end
  end

  return true
end

--- @param cell string
local function cell_alignment(cell)
  local left = cell:sub(1, 1) == ":"
  local right = cell:sub(-1) == ":"

  if left and right then
    return "center"
  elseif right then
    return "right"
  elseif left then
    return "left"
  end

  return nil
end

--- @param lines string[]
local function render_markdown(lines)
  local out = {}
  local i = 1
  local n = #lines

  while i <= n do
    local line = lines[i]

    if line:match "^%s*$" then
      i = i + 1
    elseif line:match "^%s*```" then
      local lang = html_escape(line:match "^%s*```(%S*)" or "")
      local code = {}
      i = i + 1
      while i <= n and not lines[i]:match "^%s*```" do
        table.insert(code, lines[i])
        i = i + 1
      end
      i = i + 1

      local class = lang ~= "" and (' class="language-' .. lang .. '"') or ""
      table.insert(out, "<pre><code" .. class .. ">" .. html_escape(table.concat(code, "\n")) .. "</code></pre>")
    elseif is_hr(line) then
      table.insert(out, "<hr>")
      i = i + 1
    elseif line:match "^#+%s+" then
      local hashes, text = line:match "^(#+)%s+(.*)"
      local level = math.min(#hashes, 6)
      table.insert(out, "<h" .. level .. ">" .. render_inline(text) .. "</h" .. level .. ">")
      i = i + 1
    elseif line:find("|", 1, true) and is_delimiter_row(lines[i + 1] or "") then
      local rows = {}
      while i <= n and lines[i]:match "%S" do
        table.insert(rows, split_table_row(lines[i]))
        i = i + 1
      end

      local header, aligns = rows[1], {}
      for _, cell in ipairs(rows[2]) do
        table.insert(aligns, cell_alignment(cell))
      end

      --- @param index integer
      local function style(index)
        local align = aligns[index]
        return align and (' style="text-align: ' .. align .. '"') or ""
      end

      local html = { "<table><thead><tr>" }
      for index, cell in ipairs(header) do
        table.insert(html, "<th" .. style(index) .. ">" .. render_inline(cell) .. "</th>")
      end
      table.insert(html, "</tr></thead><tbody>")

      for index = 3, #rows do
        local row = rows[index]
        table.insert(html, "<tr>")
        for header_index = 1, #header do
          table.insert(html, "<td" .. style(header_index) .. ">" .. render_inline(row[header_index] or "") .. "</td>")
        end
        table.insert(html, "</tr>")
      end

      table.insert(html, "</tbody></table>")
      table.insert(out, table.concat(html))
    elseif line:match "^%s*>%s?" then
      local quoted = {}
      while i <= n do
        local stripped = lines[i]:match "^%s*>%s?(.*)"
        if not stripped then
          break
        end
        table.insert(quoted, stripped)
        i = i + 1
      end
      table.insert(out, "<blockquote>" .. render_markdown(quoted) .. "</blockquote>")
    elseif line:match "^%s*[-*+]%s+" or line:match "^%s*%d+%.%s+" then
      local ordered = line:match "^%s*%d+%.%s+" ~= nil
      local items = {}

      while i <= n do
        local item
        if ordered then
          item = lines[i]:match "^%s*%d+%.%s+(.*)"
        else
          item = lines[i]:match "^%s*[-*+]%s+(.*)"
        end
        if not item then
          break
        end

        local rendered = render_inline(item)
        rendered = rendered:gsub("^%[([ xX])%]%s+", function(state)
          local checked = state == " " and "" or " checked"
          return '<input type="checkbox" disabled' .. checked .. "> "
        end)

        table.insert(items, "<li>" .. rendered .. "</li>")
        i = i + 1
      end

      local tag = ordered and "ol" or "ul"
      table.insert(out, "<" .. tag .. ">" .. table.concat(items) .. "</" .. tag .. ">")
    else
      local paragraph = {}
      while i <= n and lines[i]:match "%S" and not is_block_start(lines[i]) do
        table.insert(paragraph, lines[i])
        i = i + 1
      end
      table.insert(out, "<p>" .. render_inline(table.concat(paragraph, " ")) .. "</p>")
    end
  end

  return table.concat(out, "\n")
end

local STYLE = [[
:root { color-scheme: light dark; }
* { box-sizing: border-box; }
body {
  margin: 0;
  background: Canvas;
  color: CanvasText;
  font: 16px/1.65 system-ui, -apple-system, "Segoe UI", sans-serif;
}
main { max-width: 46rem; margin: 0 auto; padding: 2.5rem 1.25rem 8rem; }
h1, h2, h3, h4, h5, h6 { line-height: 1.25; margin: 1.75em 0 0.6em; }
h1, h2 { border-bottom: 1px solid color-mix(in srgb, CanvasText 18%, transparent); padding-bottom: 0.3em; }
h1 { margin-top: 0; }
p, ul, ol, blockquote, pre, table { margin: 0 0 1em; }
a { color: LinkText; }
img { max-width: 100%; }
table { border-collapse: collapse; width: 100%; display: block; overflow-x: auto; }
th, td {
  border: 1px solid color-mix(in srgb, CanvasText 20%, transparent);
  padding: 0.45em 0.75em;
  vertical-align: top;
}
th {
  background: color-mix(in srgb, CanvasText 7%, transparent);
  font-weight: 600;
  text-align: left;
}
tbody tr:nth-child(even) { background: color-mix(in srgb, CanvasText 3%, transparent); }
td > :first-child, th > :first-child { margin-top: 0; }
td > :last-child, th > :last-child { margin-bottom: 0; }
ul, ol { padding-left: 1.6em; }
li { margin: 0.25em 0; }
li > input { margin-right: 0.35em; }
hr { border: none; border-top: 1px solid color-mix(in srgb, CanvasText 25%, transparent); margin: 2em 0; }
blockquote {
  margin-left: 0;
  padding: 0.1em 0 0.1em 1em;
  border-left: 3px solid color-mix(in srgb, CanvasText 35%, transparent);
  color: color-mix(in srgb, CanvasText 70%, Canvas);
}
code, pre { font-family: ui-monospace, "SF Mono", Menlo, Consolas, monospace; font-size: 0.9em; }
:not(pre) > code {
  background: color-mix(in srgb, CanvasText 10%, transparent);
  padding: 0.1em 0.35em;
  border-radius: 4px;
}
pre {
  background: color-mix(in srgb, CanvasText 8%, transparent);
  padding: 0.85em 1em;
  border-radius: 8px;
  overflow-x: auto;
}
pre code { background: none; padding: 0; }
]]

local SCRIPT = [[
let seen = null;
const y = sessionStorage.getItem("md-preview-scroll");
if (y) window.scrollTo(0, Number(y));
addEventListener("beforeunload", () => {
  sessionStorage.setItem("md-preview-scroll", String(window.scrollY));
});
setInterval(async () => {
  try {
    const version = await (await fetch("/v")).text();
    if (seen !== null && version !== seen) location.reload();
    seen = version;
  } catch {}
}, 300);
]]

--- @param session me.markdown.session
local function build_page(session)
  local title = html_escape(vim.fn.fnamemodify(vim.api.nvim_buf_get_name(session.buf), ":t"))
  return table.concat {
    '<!DOCTYPE html><html><head><meta charset="utf-8">',
    '<meta name="viewport" content="width=device-width, initial-scale=1">',
    "<title>" .. title .. "</title>",
    "<style>" .. STYLE .. "</style></head><body><main>",
    session.html,
    "</main><script>" .. SCRIPT .. "</script></body></html>",
  }
end

--- @param session me.markdown.session
--- @param client uv.uv_tcp_t
local function close_client(session, client)
  session.clients[client] = nil
  if not client:is_closing() then
    client:close()
  end
end

--- @param session me.markdown.session
--- @param client uv.uv_tcp_t
--- @param path string
local function respond(session, client, path)
  if client:is_closing() then
    return
  end

  path = path:match "^([^?%s]+)" or "/"

  local status, content_type, body
  if path == "/" then
    status, content_type, body = "200 OK", "text/html; charset=utf-8", session.page
  elseif path == "/v" then
    status, content_type, body = "200 OK", "text/plain; charset=utf-8", tostring(session.version)
  else
    status, content_type, body = "404 Not Found", "text/plain; charset=utf-8", "not found"
  end

  local response = table.concat({
    "HTTP/1.1 " .. status,
    "Content-Type: " .. content_type,
    "Content-Length: " .. #body,
    "Cache-Control: no-store",
    "Connection: close",
    "",
    body,
  }, "\r\n")

  client:write(response, function()
    close_client(session, client)
  end)
end

--- @param session me.markdown.session
local function render(session)
  if not vim.api.nvim_buf_is_valid(session.buf) then
    return
  end

  local html = render_markdown(vim.api.nvim_buf_get_lines(session.buf, 0, -1, false))
  if html == session.html then
    return
  end

  session.html = html
  session.version = session.version + 1
  session.page = build_page(session)
end

--- @param buf integer
--- @param opts? table
local function stop(buf, opts)
  opts = opts or {}

  local session = sessions[buf]
  if not session then
    return
  end

  sessions[buf] = nil

  if session.timer and not session.timer:is_closing() then
    session.timer:stop()
    session.timer:close()
  end

  if session.server and not session.server:is_closing() then
    session.server:close()
  end

  for client in pairs(session.clients) do
    close_client(session, client)
  end

  if session.group then
    pcall(vim.api.nvim_del_augroup_by_id, session.group)
  end

  if not opts.silent then
    vim.notify "Markdown preview stopped"
  end
end

function M.start(buf)
  buf = buf or vim.api.nvim_get_current_buf()

  if sessions[buf] then
    return sessions[buf]
  end

  if vim.bo[buf].buftype ~= "" then
    vim.notify("Cannot preview a special buffer", vim.log.levels.WARN)
    return nil
  end

  local session = {
    buf = buf,
    version = 0,
    html = "",
    clients = {},
  }

  --- @cast session me.markdown.session

  local server = assert(vim.uv.new_tcp())
  local bound, bind_err = server:bind("127.0.0.1", 0)
  if bound ~= 0 then
    vim.notify("Markdown preview failed to bind: " .. tostring(bind_err), vim.log.levels.ERROR)
    return nil
  end

  session.server = server
  session.port = server:getsockname().port

  local listening = server:listen(128, function(listen_err)
    if listen_err then
      return
    end

    local client = assert(vim.uv.new_tcp())
    if server:accept(client) ~= 0 then
      client:close()
      return
    end
    session.clients[client] = true

    local received = ""
    client:read_start(function(read_err, chunk)
      if read_err or not chunk then
        close_client(session, client)
        return
      end

      received = received .. chunk
      if not received:find("\r\n\r\n", 1, true) then
        return
      end

      client:read_stop()
      local path = received:match "^%u+ ([^%s]+) " or "/"
      vim.schedule(function()
        respond(session, client, path)
      end)
    end)
  end)

  if listening ~= 0 then
    server:close()
    vim.notify("Markdown preview failed to listen on the socket", vim.log.levels.ERROR)
    return nil
  end

  session.timer = assert(vim.uv.new_timer())
  local group = vim.api.nvim_create_augroup("MarkdownPreview:" .. buf, { clear = true })
  session.group = group

  local function schedule_render()
    session.timer:stop()
    session.timer:start(
      150,
      0,
      vim.schedule_wrap(function()
        if sessions[buf] == session then
          render(session)
        end
      end)
    )
  end

  vim.api.nvim_create_autocmd({ "TextChanged", "TextChangedI" }, {
    group = group,
    buffer = buf,
    callback = schedule_render,
  })

  vim.api.nvim_create_autocmd({ "BufWipeout", "BufDelete" }, {
    group = group,
    buffer = buf,
    callback = function()
      stop(buf, { silent = true })
    end,
  })

  sessions[buf] = session
  render(session)

  local url = ("http://127.0.0.1:%d"):format(session.port)
  local ok = pcall(vim.ui.open, url)
  if ok then
    vim.notify("Markdown preview: " .. url)
  else
    stop(buf, { silent = true })
    vim.notify("Markdown preview: open " .. url .. " manually", vim.log.levels.WARN)
  end

  return session
end

function M.stop(buf)
  stop(buf or vim.api.nvim_get_current_buf())
end

function M.toggle(buf)
  buf = buf or vim.api.nvim_get_current_buf()

  if sessions[buf] then
    M.stop(buf)
  else
    M.start(buf)
  end
end

return M
