local M = {}
local timers = {}
local typst_watchers = {}

local function stop_typst_watch(buf)
  local job = typst_watchers[buf]
  typst_watchers[buf] = nil
  if job then vim.fn.jobstop(job) end
end

local function start_typst_watch(event)
  local buf = event.buf
  if typst_watchers[buf] or vim.bo[buf].buftype ~= '' then return end
  local path = vim.api.nvim_buf_get_name(buf)
  local job = vim.fn.jobstart({ 'typst', 'watch', path }, {
    cwd = vim.fs.dirname(path),
    on_exit = function(id, code)
      if typst_watchers[buf] ~= id then return end
      typst_watchers[buf] = nil
      if code ~= 0 then
        vim.notify('Typst watcher exited with code ' .. code .. ' for ' .. path, vim.log.levels.WARN)
      end
    end,
  })
  if job > 0 then
    typst_watchers[buf] = job
  else
    vim.notify('Could not start the Typst watcher for ' .. path, vim.log.levels.WARN)
  end
end

local function diagnostic_text(d)
  return d.code and (d.code .. ': ' .. d.message) or d.message
end

local function yank_diagnostic()
  local diagnostics = vim.diagnostic.get(0, { lnum = vim.fn.line('.') - 1 })
  if #diagnostics == 0 then
    vim.notify('No diagnostics on this line')
    return
  end
  table.sort(diagnostics, function(a, b)
    if a.severity == b.severity then return a.col < b.col end
    return a.severity < b.severity
  end)
  local text = table.concat(vim.tbl_map(diagnostic_text, diagnostics), '\n')
  vim.fn.setreg('"', text, 'v')
  if vim.fn.has('clipboard') == 1 then vim.fn.setreg('+', text, 'v') end
end

local function wrap_message(message, width)
  local rows = {}
  for line in message:gmatch('[^\n]+') do
    local row = ''
    for spaces, word in line:gmatch('(%s*)(%S+)') do
      if vim.fn.strdisplaywidth(row .. spaces .. word) <= width then
        row = row .. spaces .. word
      else
        if row ~= '' then rows[#rows + 1] = row end
        row = word
        -- Split long identifiers at character boundaries.
        if vim.fn.strdisplaywidth(word) > width then
          row = ''
          for _, char in ipairs(vim.fn.split(word, '\\zs')) do
            if row ~= '' and vim.fn.strdisplaywidth(row .. char) > width then
              rows[#rows + 1], row = row, ''
            end
            row = row .. char
          end
        end
      end
    end
    rows[#rows + 1] = row
  end
  return table.concat(rows, '\n')
end

-- Native virtual lines draw a six-cell connector but clip text at the window edge.
local show_lines = vim.diagnostic.handlers.virtual_lines.show
local function show_wrapped_lines(ns, buf, diagnostics, opts)
  local win = buf == vim.api.nvim_get_current_buf() and vim.api.nvim_get_current_win() or vim.fn.bufwinid(buf)
  if win == -1 or not opts.virtual_lines.current_line or opts.virtual_lines.format then
    return show_lines(ns, buf, diagnostics, opts)
  end
  local info = vim.fn.getwininfo(win)[1]
  local width = info.width - info.textoff - 6
  local wrapped = {}
  for i, d in ipairs(diagnostics) do
    local copy = vim.tbl_extend('force', {}, d)
    local line = vim.api.nvim_buf_get_lines(buf, d.lnum, d.lnum + 1, false)[1] or ''
    local indent = vim.fn.strdisplaywidth(line:sub(1, d.col))
    -- Move the connector left when the source column leaves too little space.
    if width - indent < 20 then copy.col, indent = 0, 0 end
    local message = diagnostic_text(d)
    copy.code = nil
    copy.message = wrap_message(message, math.max(1, width - indent))
    wrapped[i] = copy
  end
  show_lines(ns, buf, wrapped, opts)
end


local function cancel(buf)
  local timer = timers[buf]
  timers[buf] = nil
  if timer and not timer:is_closing() then timer:stop(); timer:close() end
end

function M.save(buf)
  if vim.g.autosave_enabled == false or not vim.api.nvim_buf_is_valid(buf)
      or not vim.api.nvim_buf_is_loaded(buf) then return false end
  local bo = vim.bo[buf]
  if vim.b[buf].autosave == false or not bo.modified or not bo.modifiable
      or bo.readonly or bo.buftype ~= '' or vim.api.nvim_buf_get_name(buf) == '' then return false end
  local mc = require('multicursor-nvim')
  if mc.hasCursors() or vim.fn.pumvisible() == 1 or vim.snippet.active() then return false end
  -- Do not use :write!: external changes and write errors must remain visible.
  local ok, err = pcall(vim.api.nvim_buf_call, buf, function() vim.cmd('silent update') end)
  if not ok then vim.notify_once('Autosave: ' .. tostring(err), vim.log.levels.WARN) end
  return ok
end

function M.project_root()
  local buf = vim.api.nvim_get_current_buf()
  local state = require('path-lsp').health(buf)
  if state then return state.root end
  local path = vim.api.nvim_buf_get_name(buf)
  local directory = path ~= '' and vim.fs.dirname(path) or vim.fn.getcwd()
  return vim.fs.root(directory, { '.git', 'flake.nix', 'package.json', 'Cargo.toml', 'pyproject.toml' }) or directory
end

local function pick(name, directory)
  return function()
    local cwd = directory and directory() or vim.fn.getcwd()
    require('telescope.builtin')[name]({ cwd = cwd, hidden = false })
  end
end

local function terminal(command, cwd)
  if vim.fn.executable(command) ~= 1 then
    vim.notify(command .. ' is not on PATH', vim.log.levels.ERROR)
    return
  end
  vim.cmd.tabnew()
  local buf = vim.api.nvim_get_current_buf()
  vim.bo[buf].bufhidden = 'hide'
  local job = vim.fn.jobstart({ command }, {
    cwd = cwd,
    term = true,
    on_exit = function(_, code)
      if code == 0 and vim.api.nvim_buf_is_valid(buf) then
        vim.api.nvim_buf_delete(buf, { force = true })
      end
    end,
  })
  if job > 0 then
    vim.cmd.startinsert()
  else
    vim.cmd.tabclose()
    vim.notify('Could not start ' .. command, vim.log.levels.ERROR)
  end
end

-- Either popup can arrive first, and cmp can flip sides as results change.
function M.place_signature()
  local api = vim.api
  local sig = _G._LSP_SIG_CFG and _G._LSP_SIG_CFG.winnr
  if not sig or not api.nvim_win_is_valid(sig) then return end
  for _, win in ipairs(api.nvim_tabpage_list_wins(0)) do
    if vim.bo[api.nvim_win_get_buf(win)].filetype == 'cmp_menu' then
      local menu = api.nvim_win_get_config(win)
      if menu.relative ~= 'editor' then return end
      local cursor = vim.fn.screenrow() - 1
      local height = api.nvim_win_get_height(sig) + 2 -- rounded border
      local bottom = vim.o.lines - vim.o.cmdheight
      local row
      if menu.row > cursor then
        row = cursor - height
        if row < 0 then row = menu.row + menu.height end
      else
        row = cursor + 1
        if row + height > bottom then row = menu.row - height end
      end
      if row >= 0 and row + height <= bottom then
        api.nvim_win_set_config(sig, {
          relative = 'editor', anchor = 'NW', row = row, col = menu.col,
        })
      end
      return
    end
  end
end

function M.setup(opts)
  require('cmp').event:on('menu_opened', M.place_signature)
  opts = opts or {}
  local startup_directory = vim.fn.getcwd()
  -- Oil can rewrite directory arguments before this setup runs.
  local first_argument = vim.fn.argv(0):gsub('^oil://', '')
  if vim.fn.isdirectory(first_argument) == 1 then
    startup_directory = vim.fn.fnamemodify(first_argument, ':p:h')
  end
  vim.g.autosave_enabled = false
  local group = vim.api.nvim_create_augroup('editor-workflow', { clear = true })
  local function scroll_margin()
    local height = vim.api.nvim_win_get_height(0)
    vim.opt_local.scrolloff = math.floor(height / 3)
  end

  vim.api.nvim_create_autocmd({ 'WinEnter', 'WinResized' }, {
    group = group,
    callback = function(event)
      if event.event == 'WinResized' then
        for _, win in ipairs(vim.v.event.windows) do
          vim.api.nvim_win_call(win, scroll_margin)
        end
      else
        scroll_margin()
      end
    end,
  })
  scroll_margin()

  vim.api.nvim_create_autocmd({ 'CursorMoved', 'CursorMovedI' }, {
    group = group,
    callback = function()
      if vim.bo.buftype == '' and vim.fn.line('w$') == vim.fn.line('$')
          and vim.fn.winline() > vim.api.nvim_win_get_height(0) - vim.wo.scrolloff then
        -- Native scrolloff stops at EOF. Centering can expose the space below it.
        vim.cmd.normal({ args = { 'zz' }, bang = true })
      end
    end,
  })

  for key, motion in pairs({ j = 'gj', k = 'gk' }) do
    vim.keymap.set({ 'n', 'x' }, key, function()
      return vim.wo.wrap and vim.v.count == 0 and motion or key
    end, { expr = true, desc = 'Move by screen row when wrapping' })
  end

  vim.api.nvim_create_autocmd({ 'TextChanged', 'TextChangedI' }, {
    group = group,
    callback = function(event)
      cancel(event.buf)
      timers[event.buf] = vim.defer_fn(function()
        timers[event.buf] = nil
        M.save(event.buf)
      end, opts.autosave_delay or 1500)
    end,
  })
  vim.api.nvim_create_autocmd('FocusLost', { group = group, callback = function()
    for _, buf in ipairs(vim.api.nvim_list_bufs()) do cancel(buf); M.save(buf) end
  end })
  vim.api.nvim_create_autocmd({ 'BufWipeout', 'BufWritePost' }, {
    group = group, callback = function(event) cancel(event.buf) end,
  })
  vim.api.nvim_create_autocmd('VimLeavePre', { group = group, callback = function()
    for buf in pairs(timers) do cancel(buf) end
    for buf in pairs(typst_watchers) do stop_typst_watch(buf) end
  end })
  vim.api.nvim_create_autocmd({ 'BufReadPost', 'BufWritePost' }, {
    group = group, pattern = '*.typ', callback = start_typst_watch,
  })
  vim.api.nvim_create_autocmd({ 'BufUnload', 'BufFilePre' }, {
    group = group, callback = function(event) stop_typst_watch(event.buf) end,
  })

  vim.api.nvim_create_autocmd({ 'BufEnter', 'BufWinEnter' }, {
    group = group, callback = function(event) require('editor-spelling').attach(event.buf) end,
  })
  require('editor-spelling').attach(vim.api.nvim_get_current_buf())

  vim.diagnostic.handlers.virtual_lines.show = show_wrapped_lines
  vim.api.nvim_create_autocmd({ 'WinResized', 'BufWinEnter', 'WinEnter' }, {
    group = group, callback = function() vim.diagnostic.show(nil, 0) end,
  })
  vim.diagnostic.config({
    severity_sort = true, underline = true, signs = true, update_in_insert = false,
    virtual_text = { spacing = 2, severity = { min = vim.diagnostic.severity.WARN } },
    virtual_lines = { current_line = true },
    float = { border = 'rounded', source = 'if_many' },
  })
  vim.api.nvim_create_user_command('YankDiagnostic', yank_diagnostic, {
    desc = 'Yank all diagnostics on the current line',
  })
  -- Native [d, ]d and CTRL-W d remain the diagnostic navigation/float keys.
  vim.api.nvim_create_autocmd('CursorHold', { group = group, callback = function(event)
    if #vim.lsp.get_clients({ bufnr = event.buf, method = 'textDocument/documentHighlight' }) > 0 then
      vim.lsp.buf.document_highlight()
    end
  end })
  vim.api.nvim_create_autocmd({ 'CursorMoved', 'InsertEnter', 'BufLeave' }, {
    group = group, callback = function() vim.lsp.buf.clear_references() end,
  })

  require('nvim-treesitter-textobjects').setup({ select = { lookahead = true } })
  local map = function(mode, key, action, description)
    vim.keymap.set(mode, key, action, { silent = true, desc = description })
  end
  -- Neovim 0.12 already provides an/in (grow/shrink) and [n/]n (siblings).
  -- Add objects that compose with native d/c/y/v operators, without replacing them.
  for key, capture in pairs({ af = '@function.outer', ['if'] = '@function.inner',
      ac = '@class.outer', ic = '@class.inner', aa = '@parameter.outer', ia = '@parameter.inner' }) do
    map({ 'x', 'o' }, key, function()
      require('nvim-treesitter-textobjects.select').select_textobject(capture, 'textobjects')
    end, 'Select ' .. capture)
  end
  map('n', 'grd', vim.lsp.buf.definition, 'LSP definition')
  map({ 'n', 'x' }, '<leader>p', '"+p', 'Paste from clipboard')
  map({ 'n', 'x' }, '<leader>y', '"+y', 'Yank to clipboard')
  -- Visual P replaces without overwriting the source register.
  map('x', 'R', 'P', 'Replace selection with register')
  vim.keymap.set('n', 'R', function()
    return 'v"' .. vim.v.register .. 'P'
  end, { expr = true, silent = true, desc = 'Replace character with register' })
  map('x', '<leader>R', '"+P', 'Replace selection with clipboard')
  map('n', '<leader>R', 'v"+P', 'Replace char from clipboard')
  -- Keep the native LSP jump maps under g and move actions to Space.
  for _, key in ipairs({ 'grn', 'grx', 'gO', 'gra' }) do
    pcall(vim.keymap.del, 'n', key)
  end
  pcall(vim.keymap.del, 'x', 'gra')
  map('n', '<leader>f', pick('find_files', function() return startup_directory end), 'Find files (startup dir)')
  map('n', '<leader>F', pick('find_files'), 'Find files (cwd)')
  map('n', '<D-/>', pick('live_grep', function() return startup_directory end), 'Grep startup dir')
  map('n', '<leader>/', pick('live_grep', M.project_root), 'Grep project')
  map('n', '<leader>G', pick('live_grep'), 'Grep cwd')
  map('n', '<leader>b', pick('buffers', M.project_root), 'Buffers')
  map('n', 'gt', '<cmd>BufferLineCycleNext<CR>', 'Next buffer')
  map('n', 'gT', '<cmd>BufferLineCyclePrev<CR>', 'Previous buffer')
  map('n', '<leader>ey', '<cmd>Yazi<CR>', 'Yazi (current file)')
  map('n', '<leader>eY', '<cmd>Yazi cwd<CR>', 'Yazi (cwd)')
  map('n', '<leader>eo', '<cmd>Oil<CR>', 'Oil')
  map('n', '<leader>gg', function()
    local root = vim.fs.root(M.project_root(), '.git')
    if root then
      terminal('lazygit', root)
    else
      vim.notify('No Git repository found for the current project', vim.log.levels.WARN)
    end
  end, 'LazyGit')
  map('n', '<leader>gs', pick('git_status', true), 'Changed files')
  map('n', '<leader>tc', function() terminal('codex', M.project_root()) end, 'Codex')
  map('n', '<leader>s', pick('lsp_document_symbols', true), 'Document symbols')
  map('n', '<leader>S', pick('lsp_dynamic_workspace_symbols', true), 'Workspace symbols')
  map('n', '<leader>d', '<cmd>Trouble diagnostics toggle<CR>', 'Diagnostics panel')
  map('n', '<leader>D', pick('diagnostics', true), 'Find diagnostics')
  map({ 'n', 'x' }, '<leader>a', vim.lsp.buf.code_action, 'Code action')
  map('n', '<leader>r', vim.lsp.buf.rename, 'Rename symbol')
  map('n', '<leader>k', vim.lsp.buf.hover, 'Hover documentation')
  map('n', '<leader>cf', '<cmd>PathLspFormat<CR>', 'Format buffer')
  map('n', '<leader>ck', vim.lsp.buf.signature_help, 'Signature help')
  map('n', '<leader>cl', vim.lsp.codelens.run, 'Run code lens')
  map('n', '<leader>ch', '<cmd>PathLspHealth<CR>', 'Language health')
  map('n', '<leader>cR', '<cmd>PathLspReload<CR>', 'Reload language tools')
  map('n', '<leader>j', function() require('flash').jump() end, 'Jump to text')
  map('n', '<leader>ua', function()
    vim.g.autosave_enabled = not vim.g.autosave_enabled
    vim.notify('Autosave ' .. (vim.g.autosave_enabled and 'enabled' or 'disabled'))
  end, 'Toggle autosave')
  map('n', '<leader>uw', function() vim.wo.wrap = not vim.wo.wrap end, 'Toggle soft wrap')
  map('n', '<leader>us', function() vim.wo.spell = not vim.wo.spell end, 'Toggle spell checking')
  map('n', '<leader>uh', function()
    local buf = vim.api.nvim_get_current_buf()
    vim.lsp.inlay_hint.enable(not vim.lsp.inlay_hint.is_enabled({ bufnr = buf }), { bufnr = buf })
  end, 'Toggle inlay hints')
  map('n', '<leader>ud', function()
    vim.diagnostic.enable(not vim.diagnostic.is_enabled())
  end, 'Toggle diagnostics')

  local mc = require('multicursor-nvim')
  map({ 'n', 'x' }, '<leader>mn', function() mc.matchAddCursor(1) end, 'Add next match')
  map({ 'n', 'x' }, '<leader>mN', function() mc.matchAddCursor(-1) end, 'Add previous match')
  map({ 'n', 'x' }, '<leader>ms', function() mc.matchSkipCursor(1) end, 'Skip next match')
  map({ 'n', 'x' }, '<leader>mS', function() mc.matchSkipCursor(-1) end, 'Skip previous match')
  map({ 'n', 'x' }, '<leader>ma', mc.matchAllAddCursors, 'Add all matches')
  map({ 'n', 'x' }, '<leader>mj', function() mc.lineAddCursor(1) end, 'Add cursor below')
  map({ 'n', 'x' }, '<leader>mk', function() mc.lineAddCursor(-1) end, 'Add cursor above')
  map({ 'n', 'x' }, '<leader>mJ', function() mc.lineSkipCursor(1) end, 'Skip line below')
  map({ 'n', 'x' }, '<leader>mK', function() mc.lineSkipCursor(-1) end, 'Skip line above')
  map({ 'n', 'x' }, '<leader>mt', mc.toggleCursor, 'Toggle cursors')
  map({ 'n', 'x' }, '<leader>mx', mc.clearCursors, 'Clear extra cursors')
  map('n', '<leader>mr', mc.restoreCursors, 'Restore cursors')
  map('x', '<leader>m/', mc.splitCursors, 'Split selection by regex')
  map('x', '<leader>mm', mc.matchCursors, 'Match within selection')
  -- Only active during multiple-cursor editing; ordinary Escape remains untouched.
  mc.addKeymapLayer(function(set)
    set('n', '<Esc>', function()
      if not mc.cursorsEnabled() then mc.enableCursors() else mc.clearCursors() end
    end)
    set({ 'n', 'x' }, '<leader>m[', mc.prevCursor)
    set({ 'n', 'x' }, '<leader>m]', mc.nextCursor)
  end)
  require('which-key').add({
    { '<leader>c', group = 'Language tools' }, { '<leader>u', group = 'Toggles' },
    { '<leader>g', group = 'Git' }, { '<leader>e', group = 'File explorers' },
    { '<leader>t', group = 'Tools' },
    { '<leader>m', group = 'Multiple cursors', mode = { 'n', 'x' } },
  })
  map('n', '<leader>?', function() require('which-key').show({ keys = '<Space>', loop = false }) end, 'Show Space menu')
end

return M
