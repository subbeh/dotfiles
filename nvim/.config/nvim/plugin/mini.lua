vim.pack.add({ "https://github.com/nvim-mini/mini.nvim" })

local colors = require("colors")
local icons = require("icons")

require("mini.align").setup()
require("mini.bracketed").setup()
require("mini.git").setup()
require("mini.icons").setup()
-- breadcrumbs.nvim only draws the winbar filetype icon if it can require
-- nvim-web-devicons; the mock routes that lookup to mini.icons.
require("mini.icons").mock_nvim_web_devicons()
require("mini.pairs").setup()
require("mini.sessions").setup()
require("mini.surround").setup()
require("mini.comment").setup()

-- With cmdheight=0 the interactive status/hints mini.align echoes flash and get
-- wiped on the next redraw. align_user() runs the interactive loop synchronously,
-- so temporarily give the command line a row while it runs, then restore.
local align_user = MiniAlign.align_user
MiniAlign.align_user = function(mode)
  local saved = vim.o.cmdheight
  if saved == 0 then
    vim.o.cmdheight = 1
  end
  local ok, err = pcall(align_user, mode)
  vim.o.cmdheight = saved
  if not ok then
    error(err)
  end
end

-- autocmds --
vim.api.nvim_create_autocmd({ "FileType", "BufEnter" }, {
  callback = function()
    vim.schedule(function()
      local disabled = {
        help = true,
        snacks_picker_input = true,
        snacks_input = true,
      }
      if disabled[vim.bo.filetype] then
        vim.b.miniindentscope_disable = true
        vim.b.minicompletion_disable = true
      end
    end)
    if vim.bo.buftype == "" then
      require("mini.map").open()
    end
  end,
})

-- animate --
local animate = require("mini.animate")

-- Wheel ticks restart the animation mid-flight and stutter, so skip animating for a moment after one.
local last_wheel = 0
for _, key in ipairs({ "<ScrollWheelUp>", "<ScrollWheelDown>" }) do
  vim.keymap.set({ "", "i" }, key, function()
    last_wheel = vim.uv.now()
    return key
  end, { expr = true })
end
local function not_wheel()
  return vim.uv.now() - last_wheel > 100
end

animate.setup({
  cursor = {
    timing = animate.gen_timing.linear({ duration = 100, unit = "total" }),
    path = animate.gen_path.line({
      -- keep mini.animate's default check so one-line moves (j/k) stay unanimated
      predicate = function(destination)
        return not_wheel() and (destination[1] < -1 or 1 < destination[1])
      end,
    }),
  },
  scroll = {
    timing = animate.gen_timing.linear({ duration = 10, unit = "total" }),
    subscroll = animate.gen_subscroll.equal({
      predicate = function(total_scroll)
        return not_wheel() and total_scroll > 1
      end,
    }),
  },
  resize = {
    enable = false,
  },
})

-- diff --
require("mini.diff").setup({
  view = {
    style = "sign",
    signs = {
      add = icons.ui.BoldLineMiddle,
      change = icons.ui.BoldLineDashedMiddle,
      delete = icons.ui.BoldLineMiddle,
    },
  },
})

-- map --
local minimap = require("mini.map")
require("mini.map").setup({
  -- Clear out text encoding symbols so only the scrollbar remains
  symbols = {
    -- encode = minimap.gen_encode_symbols.color("file", "bg"),
    scroll_line = icons.ui.BoldLineFull,
    scroll_view = icons.ui.BoldLineMiddle,
  },
  -- Integrated signs (optional: diagnostics, git, etc.)
  integrations = {
    minimap.gen_integration.builtin_search(),
    minimap.gen_integration.diagnostic(),
  },
  -- Adjust the window appearance
  window = {
    side = "right",
    width = 1, -- Keeps the bar ultra-thin
    winblend = 25, -- Sets transparency
  },
})

-- motion --
require("mini.jump").setup()
require("mini.jump2d").setup({
  mappings = { start_jumping = "<CR>" },
})

-- textobjects --
require("mini.ai").setup({
  n_lines = 500,
  custom_textobjects = {
    f = require("mini.ai").gen_spec.treesitter({ a = "@function.outer", i = "@function.inner" }),
    c = require("mini.ai").gen_spec.treesitter({ a = "@class.outer", i = "@class.inner" }),
    a = require("mini.ai").gen_spec.treesitter({ a = "@parameter.outer", i = "@parameter.inner" }),
  },
})

local hipatterns = require("mini.hipatterns")

-- Resolve a dotted palette path ("yellow.base") against the generated colors
-- module (which mirrors .mate/theme.yaml). Returns a "#rrggbb" string or nil.
local function palette_hex(path)
  local node = colors
  for key in path:gmatch("[^.]+") do
    if type(node) ~= "table" then
      return nil
    end
    node = node[key]
  end
  return type(node) == "string" and node or nil
end

hipatterns.setup({
  highlighters = {
    fixme = { pattern = "%f[%w]()FIXME()%f[%W]", group = "MiniHipatternsFixme" },
    hack = { pattern = "%f[%w]()HACK()%f[%W]", group = "MiniHipatternsHack" },
    todo = { pattern = "%f[%w]()TODO()%f[%W]", group = "MiniHipatternsTodo" },
    note = { pattern = "%f[%w]()NOTE()%f[%W]", group = "MiniHipatternsNote" },

    -- Highlight hex color strings (`#rrggbb`) using that color
    hex_color = hipatterns.gen_highlighter.hex_color(),

    -- Highlight statemate template refs like `{{ .Vars.color.yellow.base }}`
    -- with the colour they resolve to via .mate/theme.yaml (looked up in the
    -- generated `colors` module, which shares the same keys).
    template_color = {
      pattern = "{{%s*%.Vars%.color%.[%w.]+%s*}}",
      group = function(_, _, data)
        local hex = palette_hex(data.full_match:match("%.color%.([%w.]+)"))
        return hex and hipatterns.compute_hex_color_group(hex, "bg") or nil
      end,
    },
  },
})

-- statusline --
-- stylua: ignore start
local mode_names = {
  n = "NOR", v = "VIS", V = "V-L", ["\22"] = "V-B",
  s = "SEL", S = "S-L", ["\19"] = "S-B",
  i = "INS", R = "REP", c = "CMD", r = "PRM", ["!"] = "SHL", t = "TRM",
}
-- stylua: ignore end

-- Color an icon separately from its section text: switch to "<hl>Icon", draw the
-- icon, then switch back so the rest of the section keeps the section highlight.
local function with_icon(icon, text, hl)
  return "%#" .. hl .. "Icon#" .. icon .. "%#" .. hl .. "#" .. text
end

require("mini.statusline").setup({
  content = {
    active = function()
      local status = require("mini.statusline")
      local _, mode_hl = status.section_mode({ trunc_width = 9999 })
      local mode = mode_names[vim.fn.mode()] or "MISC"
      local summary = vim.b.minigit_summary
      local head = summary and summary.head_name
      -- Off the default branch (or detached): show the branch in red.
      local on_default = head == nil or head == "main" or head == "master"
      local git_hl = on_default and "MiniStatuslineDevinfoGit" or "MiniStatuslineDevinfoGitAlert"
      local git = status.section_git({
        trunc_width = 40,
        icon = with_icon(vim.trim(icons.git.Branch), "", git_hl),
      })
      if git ~= "" and summary ~= nil and summary.root ~= nil then
        git = with_icon(icons.git.Repo, vim.fn.fnamemodify(summary.root, ":t"), "MiniStatuslineDevinfoRepo") .. " " .. git
      end
      -- section_lsp() only renders one "+" per client; name them instead.
      local lsp = ""
      if not status.is_truncated(60) then
        local names = vim.tbl_map(function(client)
          return client.name
        end, vim.lsp.get_clients({ bufnr = 0 }))
        if #names > 0 then
          lsp = with_icon(icons.ui.Flash, table.concat(names, ","), "MiniStatuslineDevinfoLsp")
        end
      end
      local formatter = ""
      local linter = ""
      if not status.is_truncated(60) then
        local formatter_names = vim.tbl_map(function(f)
          return f.name
        end, require("conform").list_formatters(0))
        if #formatter_names > 0 then
          formatter = with_icon(icons.ui.Pencil, table.concat(formatter_names, ","), "MiniStatuslineDevinfoFormatter")
        end
        local linter_names = require("lint").linters_by_ft[vim.bo.filetype] or {}
        if #linter_names > 0 then
          linter = with_icon(icons.ui.Bug, table.concat(linter_names, ","), "MiniStatuslineDevinfoLinter")
        end
      end
      local cwd = with_icon(icons.ui.Folder, vim.fn.fnamemodify(vim.fn.getcwd(), ":~"), "MiniStatuslineDirinfo")
      local filename = vim.fn.expand("%:.")
      filename = filename ~= "" and with_icon(icons.ui.File, filename, "MiniStatuslineFileinfo") or ""
      local filetype = vim.bo.filetype
      if filetype ~= "" then
        local ft_icon, ft_hl = require("mini.icons").get("filetype", filetype)
        filetype = "%#" .. ft_hl .. "#" .. ft_icon .. "%#MiniStatuslineFileinfo# " .. filetype
      end

      return status.combine_groups({
        { hl = mode_hl, strings = { mode } },
        { hl = "MiniStatuslineDevinfo", strings = { git, lsp, formatter, linter } },
        "%#StatusLine#%=",
        { hl = "MiniStatuslineFilename", strings = {} },
        "%#StatusLine#%=",
        { hl = "MiniStatuslineDirinfo", strings = { cwd } },
        { hl = "MiniStatuslineFileinfo", strings = { filename } },
        { hl = "MiniStatuslineFileinfo", strings = { filetype } },
      })
    end,
  },
  use_icons = true,
})

-- keymap hints --
require("mini.clue").setup({
  triggers = {
    -- Leader triggers
    { mode = { "n", "x" }, keys = "<Leader>" },
    -- `[` and `]` keys
    { mode = "n", keys = "[" },
    { mode = "n", keys = "]" },
    -- Built-in completion
    { mode = "i", keys = "<C-x>" },
    -- `g` key
    { mode = { "n", "x" }, keys = "g" },
    -- Marks
    { mode = { "n", "x" }, keys = "'" },
    { mode = { "n", "x" }, keys = "`" },
    -- Registers
    { mode = { "n", "x" }, keys = '"' },
    { mode = { "i", "c" }, keys = "<C-r>" },
    -- Window commands
    { mode = "n", keys = "<C-w>" },
    -- `z` key
    { mode = { "n", "x" }, keys = "z" },
  },
  clues = {
    require("mini.clue").gen_clues.square_brackets(),
    require("mini.clue").gen_clues.builtin_completion(),
    require("mini.clue").gen_clues.g(),
    require("mini.clue").gen_clues.marks(),
    require("mini.clue").gen_clues.registers(),
    require("mini.clue").gen_clues.windows(),
    require("mini.clue").gen_clues.z(),
    { mode = "n", keys = "<Leader>b", desc = "+Buffers" },
    { mode = "n", keys = "<Leader>c", desc = "+Code" },
    { mode = "n", keys = "<Leader>f", desc = "+Find" },
    { mode = "n", keys = "<Leader>g", desc = "+Git" },
    { mode = "n", keys = "<Leader>gh", desc = "+GitHub" },
    { mode = "n", keys = "<Leader>l", desc = "+LSP" },
    { mode = "n", keys = "<Leader>p", desc = "+Pack" },
    { mode = "n", keys = "<Leader>s", desc = "+System" },
    { mode = "n", keys = "<Leader>S", desc = "+Session" },
    { mode = "n", keys = "<Leader>u", desc = "+UI" },
    { mode = "n", keys = "<Leader>x", desc = "+Copy" },
  },
  window = {
    delay = 0,
    config = { width = "auto" },
  },
})

-- The snacks dashboard is unlisted and gets its filetype with events ignored,
-- so mini.clue never maps triggers there. Map them before each update so the
-- dashboard's item keys (e.g. `g`) are set afterwards and win over triggers.
vim.api.nvim_create_autocmd("User", {
  pattern = "SnacksDashboardUpdatePre",
  callback = function()
    if vim.bo.filetype == "snacks_dashboard" then
      require("mini.clue").ensure_buf_triggers()
    end
  end,
})

-- indent scope
require("mini.indentscope").setup({
  symbol = icons.ui.LineMiddle,
  options = { try_as_border = true },
})

-- stylua: ignore start
-- highlighting --
local set = vim.api.nvim_set_hl
set(0, "MiniDiffSignAdd",                    { fg = colors.green.bright })
set(0, "MiniDiffSignChange",                 { fg = colors.yellow.bright })
set(0, "MiniDiffSignDelete",                 { fg = colors.red.bright })

set(0, "MiniIndentscopeSymbol",              { fg = colors.bg.lightest })

set(0, "MiniClueNextKey",                    { fg = colors.fg.default })
set(0, "MiniClueDescSingle",                 { fg = colors.red.base })
set(0, "MiniClueDescGroup",                  { fg = colors.yellow.base })

set(0, "MiniStatuslineModeNormal",           { bg = colors.blue.bright,    fg = colors.bg.default, bold = true, cterm = { bold = true } })
set(0, "MiniStatuslineModeInsert",           { bg = colors.green.bright,   fg = colors.bg.default, bold = true, cterm = { bold = true } })
set(0, "MiniStatuslineModeVisual",           { bg = colors.yellow.bright,  fg = colors.bg.default, bold = true, cterm = { bold = true } })
set(0, "MiniStatuslineModeReplace",          { bg = colors.red.bright,     fg = colors.bg.default, bold = true, cterm = { bold = true } })
set(0, "MiniStatuslineModeCommand",          { bg = colors.magenta.bright, fg = colors.bg.default, bold = true, cterm = { bold = true } })
set(0, "MiniStatuslineModeOther",            { bg = colors.fg.default,     fg = colors.bg.default, bold = true, cterm = { bold = true } })
set(0, "MiniStatuslineDevinfo",              { bg = colors.bg.default,     fg = colors.fg.default })
set(0, "MiniStatuslineDevinfoGit",           { bg = colors.bg.default,     fg = colors.fg.default })
set(0, "MiniStatuslineDevinfoGitIcon",       { bg = colors.bg.default,     fg = colors.yellow.base })
set(0, "MiniStatuslineDevinfoGitAlert",      { bg = colors.bg.default,     fg = colors.red.base })
set(0, "MiniStatuslineDevinfoGitAlertIcon",  { bg = colors.bg.default,     fg = colors.yellow.base })
set(0, "MiniStatuslineDevinfoRepo",          { bg = colors.bg.default,     fg = colors.fg.default })
set(0, "MiniStatuslineDevinfoRepoIcon",      { bg = colors.bg.default,     fg = colors.magenta.base })
set(0, "MiniStatuslineDevinfoLsp",           { bg = colors.bg.default,     fg = colors.fg.default })
set(0, "MiniStatuslineDevinfoLspIcon",       { bg = colors.bg.default,     fg = colors.blue.base })
set(0, "MiniStatuslineDevinfoFormatter",     { bg = colors.bg.default,     fg = colors.fg.default })
set(0, "MiniStatuslineDevinfoFormatterIcon", { bg = colors.bg.default,     fg = colors.green.base })
set(0, "MiniStatuslineDevinfoLinter",        { bg = colors.bg.default,     fg = colors.fg.default })
set(0, "MiniStatuslineDevinfoLinterIcon",    { bg = colors.bg.default,     fg = colors.cyan.base })
set(0, "MiniStatuslineDirinfo",              { fg = colors.fg.darkest })
set(0, "MiniStatuslineFileinfo",             { fg = colors.fg.default })
set(0, "MiniStatuslineDirinfoIcon",          { fg = colors.blue.base })
set(0, "MiniStatuslineFileinfoIcon",         { fg = colors.blue.base })

set(0, "MiniMapSymbolLine",          { fg = colors.blue.base })
set(0, "MiniMapSymbolView",          { fg = colors.bg.lightest })

set(0, "MiniIconsRed",                       { fg = colors.red.bright })
set(0, "MiniIconsBlue",                      { fg = colors.blue.bright })
set(0, "MiniIconsCyan",                      { fg = colors.cyan.bright })
set(0, "MiniIconsGrey",                      { fg = colors.white.base })
set(0, "MiniIconsAzure",                     { fg = colors.blue.base })
set(0, "MiniIconsGreen",                     { fg = colors.green.bright })
set(0, "MiniIconsOrange",                    { fg = colors.yellow.base })
set(0, "MiniIconsPurple",                    { fg = colors.magenta.bright })
set(0, "MiniIconsYellow",                    { fg = colors.yellow.bright })
