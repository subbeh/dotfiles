vim.pack.add({
  "https://github.com/mason-org/mason.nvim",
  "https://github.com/mfussenegger/nvim-lint",
  "https://github.com/rshkarin/mason-nvim-lint",
})

require("mason").setup()

--- Call `fn` at most once per `ms`, restarting the delay on each call.
local function debounce(ms, fn)
  local timer = assert(vim.uv.new_timer())
  return function()
    timer:start(ms, 0, function()
      timer:stop()
      vim.schedule(fn)
    end)
  end
end

local lint = require("lint")

lint.linters_by_ft = {
  lua = { "luacheck" },
  systemd = { "systemd-analyze" },
  ["yaml.ansible"] = { "ansible_lint" },
  zsh = { "zsh" },
}

local augroup = vim.api.nvim_create_augroup("user.lint", { clear = true })
vim.api.nvim_create_autocmd("FileType", {
  group = augroup,
  pattern = vim.tbl_keys(lint.linters_by_ft),
  callback = function(args)
    vim.api.nvim_clear_autocmds({ buffer = args.buf, group = augroup })
    local debounced_lint = debounce(100, function()
      -- luacheck looks for .luacheckrc from its working directory up, not from the file.
      lint.try_lint(nil, { cwd = vim.bo.filetype == "lua" and vim.fs.root(0, ".luacheckrc") or nil })
    end)
    debounced_lint()
    vim.api.nvim_create_autocmd({ "BufWritePost", "BufReadPost", "InsertLeave" }, {
      group = augroup,
      buffer = args.buf,
      callback = function()
        debounced_lint()
      end,
      desc = "lint",
    })
  end,
  desc = "setup nvim-lint",
})

require("mason-nvim-lint").setup({
  ensure_installed = { "ansible-lint" },
  -- luacheck is a system package; "ansible_lint" is not a mason name, so looking it up logs an error.
  ignore_install = { "ansible_lint", "luacheck", "systemd-analyze", "zsh" },
})
