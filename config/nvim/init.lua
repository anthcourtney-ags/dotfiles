-- Personal nvim config. Symlinked into ~/.config/nvim/init.lua by install.sh.
-- Works on macOS (brew install neovim) and Codespaces / Linux (install.sh
-- pulls the stable tarball into /opt/nvim).

-- Leader MUST be set before lazy.nvim loads, otherwise <leader>-prefixed
-- keymaps in plugin specs bind against the wrong leader.
vim.g.mapleader = " "
vim.g.maplocalleader = " "

-- Sensible defaults.
local opt = vim.opt
opt.number = true
opt.relativenumber = true
opt.expandtab = true
opt.shiftwidth = 2
opt.tabstop = 2
opt.softtabstop = 2
opt.smartindent = true
opt.ignorecase = true
opt.smartcase = true
opt.termguicolors = true
opt.signcolumn = "yes"
opt.undofile = true
opt.clipboard = "unnamedplus"
opt.scrolloff = 4
opt.splitright = true
opt.splitbelow = true
opt.updatetime = 250
opt.cursorline = true

-- Filetype detection nvim doesn't ship by default. Both are required for
-- their language servers to attach:
--   .mdx → nvim detects as `conf`; the correct filetype is `mdx`. (mdx_analyzer
--          is currently omitted from the server list — upstream ships a bad
--          `import uri from 'vscode-uri'` that crashes under Node 18+ strict
--          ESM interop. Filetype fix stays so treesitter/marksman still work,
--          and re-adding the server is a one-line change once upstream fixes
--          github.com/mdx-js/mdx-analyzer.)
--   .tpl → nvim detects as `smarty`; helm_ls needs `helm`. Pattern-matches
--          Helm's directory convention (templates/*.tpl under a chart) so a
--          non-Helm .tpl file (Smarty, Perl) elsewhere still picks up the
--          upstream default.
vim.filetype.add({
  extension = { mdx = "mdx" },
  pattern   = { [".*/templates/.*%.tpl"] = "helm" },
})

-- Bootstrap lazy.nvim. First run git-clones into stdpath("data")/lazy/lazy.nvim
-- (~/.local/share/nvim/lazy/lazy.nvim on Linux) and lazy.nvim installs declared
-- plugins on the next event tick. First interactive `nvim` in a fresh codespace
-- pays a one-time plugin install (~10-20s); subsequent launches are instant.
-- install.sh used to pre-run `+Lazy! sync` headlessly to avoid this, but that
-- forced install.sh to run >60s and lost the race against early SSH — see
-- install.sh's header comment for the trade.
local lazypath = vim.fn.stdpath("data") .. "/lazy/lazy.nvim"
if not (vim.uv or vim.loop).fs_stat(lazypath) then
  vim.fn.system({
    "git", "clone", "--filter=blob:none", "--branch=stable",
    "https://github.com/folke/lazy.nvim.git", lazypath,
  })
end
vim.opt.rtp:prepend(lazypath)

require("lazy").setup({
  -- Colorscheme. Loaded eagerly with priority 1000 so it's active before any
  -- file is read (avoids the brief flash of default colors).
  {
    "folke/tokyonight.nvim",
    lazy = false,
    priority = 1000,
    config = function() vim.cmd.colorscheme("tokyonight-night") end,
  },

  -- Fuzzy finder.
  --   <leader>ff  → find files     (includes hidden dotfiles; uses fd if present, falls back to find)
  --   <leader>fw  → find word      (live_grep via ripgrep)
  --   <leader>fb  → find buffers
  --   <leader>fh  → find help tags
  --   <leader>fg  → find git-tracked files (skips .gitignore'd noise)
  {
    "nvim-telescope/telescope.nvim",
    dependencies = { "nvim-lua/plenary.nvim" },
    cmd = "Telescope",
    keys = {
      { "<leader>ff", function() require("telescope.builtin").find_files({ hidden = true }) end, desc = "Find files" },
      { "<leader>fw", function() require("telescope.builtin").live_grep() end,  desc = "Find word (live grep)" },
      { "<leader>fb", function() require("telescope.builtin").buffers() end,    desc = "Find buffers" },
      { "<leader>fh", function() require("telescope.builtin").help_tags() end,  desc = "Find help tags" },
      { "<leader>fg", function() require("telescope.builtin").git_files() end,  desc = "Find git files" },
    },
    opts = {
      defaults = {
        layout_strategy = "horizontal",
        layout_config = { prompt_position = "top", width = 0.9 },
        sorting_strategy = "ascending",
        -- Show hidden dotfiles everywhere, but never descend into .git/ internals.
        file_ignore_patterns = { "%.git/" },
      },
    },
  },

  -- Treesitter syntax highlighting + indent. Parsers in `ensure_installed` get
  -- prefetched; everything else installs lazily on first relevant buffer open.
  --
  -- branch = "master" is REQUIRED: nvim-treesitter's default branch flipped to
  -- `main` (a full rewrite with a different API — `require("nvim-treesitter").setup()`,
  -- no `configs` submodule). The classic, stable API used below
  -- (`nvim-treesitter.configs.setup({...})`) lives on `master`.
  {
    "nvim-treesitter/nvim-treesitter",
    branch = "master",
    build = ":TSUpdate",
    event = { "BufReadPost", "BufNewFile" },
    config = function()
      require("nvim-treesitter.configs").setup({
        ensure_installed = {
          "lua", "vim", "vimdoc", "bash", "json", "yaml",
          "typescript", "javascript", "tsx", "python",
          "markdown", "markdown_inline", "html", "css",
          "go", "gomod", "gosum", "gowork", "sql", "toml",
        },
        highlight = { enable = true },
        indent = { enable = true },
      })
    end,
  },

  -- Statusline. Mode indicator + filename + git branch.
  {
    "nvim-lualine/lualine.nvim",
    event = "VeryLazy",
    opts = { options = { theme = "tokyonight", globalstatus = true } },
  },

  -- LSP infrastructure. mason.nvim manages language-server binaries
  -- (typescript-language-server, terraform-ls, prisma-language-server, …);
  -- mason-lspconfig translates lspconfig server names → mason package
  -- names and ensures the `ensure_installed` list is downloaded on first
  -- launch. nvim-lspconfig owns the per-server start/attach configuration.
  --
  -- Loaded on VeryLazy (post-UIEnter) so:
  --   1. install.sh's headless `Lazy! sync` actually triggers the mason
  --      install path — a `BufReadPre` trigger would never fire because
  --      no buffer is ever opened in headless mode.
  --   2. Filetype autocmds that lspconfig registers are in place before
  --      the first interactive buffer loads, so `:edit foo.ts` attaches
  --      ts_ls without a manual `:LspStart`.
  -- Startup cost is ~0ms — actual server processes only spawn when a
  -- matching buffer attaches.
  {
    "neovim/nvim-lspconfig",
    event = "VeryLazy",
    dependencies = {
      { "williamboman/mason.nvim", build = ":MasonUpdate", opts = {} },
      "williamboman/mason-lspconfig.nvim",
      "b0o/SchemaStore.nvim", -- JSON/YAML schemas: k8s, helm, GH actions, package.json…
      "hrsh7th/cmp-nvim-lsp", -- adds completion capabilities to every server
    },
    config = function()
      -- Servers picked for the aigentsphere_fuse stack:
      --   ts_ls / eslint / tailwindcss → web/, worker/, website/, ee/, packages/
      --   terraformls                  → terraform/
      --   yamlls + SchemaStore         → helm-charts/, .github/workflows/, k8s manifests
      --   jsonls + SchemaStore         → package.json, tsconfig.json, turbo.json…
      --   bashls                       → scripts/**/*.sh, entrypoint.sh
      --   dockerls                     → */Dockerfile
      --   prismals                     → packages/shared/prisma/schema.prisma
      --   gopls                        → plugins/glean/**/*.go (+ go.mod/sum/work)
      --   helm_ls                      → helm-charts/*/templates/*.tpl + values.yaml
      --   sqls                         → packages/shared/prisma/migrations/**/*.sql
      --                                   (Go-based; sqlls's bundled protocol
      --                                   crashes on Node 18+ package-exports)
      --   html                          → web/, website/ static HTML + email templates
      --   taplo                         → packages/shared/prisma/migration_lock.toml
      --                                   + pyproject.toml / Cargo.toml in adjacent repos
      -- Plus general-use servers:
      --   lua_ls   → editing THIS file
      --   pyright  → python (sparse in fuse, dense in adjacent repos)
      --   marksman → CONTRIBUTING.md, architecture/**/*.md
      --   cssls    → web/src/styles/globals.css
      local servers = {
        ts_ls       = {},
        eslint      = {},
        tailwindcss = {},
        terraformls = {},
        bashls      = {},
        dockerls    = {},
        prismals    = {},
        pyright     = {},
        marksman    = {},
        cssls       = {},
        gopls        = {},
        helm_ls      = {},
        sqls         = {},
        html         = {},
        taplo        = {},
        lua_ls = {
          -- Teach lua_ls about nvim's runtime so `vim.api`/`vim.keymap`
          -- don't show as undefined globals when editing this config.
          settings = {
            Lua = {
              runtime     = { version = "LuaJIT" },
              workspace   = { checkThirdParty = false, library = vim.api.nvim_get_runtime_file("", true) },
              diagnostics = { globals = { "vim" } },
              telemetry   = { enable = false },
            },
          },
        },
        yamlls = {
          settings = {
            yaml = {
              -- Disable yamlls' bundled schemastore (stale) and feed it
              -- the live catalog from SchemaStore.nvim — covers k8s
              -- manifests, helm Chart.yaml, GH Actions, ansible, etc.
              schemaStore = { enable = false, url = "" },
              schemas     = require("schemastore").yaml.schemas(),
              keyOrdering = false,
              format      = { enable = true },
              validate    = true,
            },
          },
        },
        jsonls = {
          settings = {
            json = {
              schemas  = require("schemastore").json.schemas(),
              validate = { enable = true },
            },
          },
        },
      }

      -- Advertise nvim-cmp's snippet + completion capabilities. Set as
      -- a `*` default so every server (including ones mason-lspconfig
      -- auto-enables that we don't explicitly configure) picks them up.
      -- Servers gate features (auto-imports, snippet completions,
      -- resolveSupport) on what the client claims to support.
      local capabilities = vim.tbl_deep_extend(
        "force",
        vim.lsp.protocol.make_client_capabilities(),
        require("cmp_nvim_lsp").default_capabilities()
      )
      vim.lsp.config("*", { capabilities = capabilities })

      require("mason").setup()
      require("mason-lspconfig").setup({
        ensure_installed       = vim.tbl_keys(servers),
        automatic_installation = true,
      })

      -- 0.11+ API: nvim-lspconfig ships per-server defaults (cmd,
      -- filetypes, root_markers) under `lsp/<name>.lua` on its
      -- runtimepath; vim.lsp.config(name, opts) merges our overrides
      -- on top, vim.lsp.enable({...}) registers the filetype autocmd
      -- that spawns each server when a matching buffer opens. The
      -- legacy `require('lspconfig')[name].setup{}` works but throws a
      -- deprecation warning on 0.11+ and is gone in lspconfig v3.
      for name, opts in pairs(servers) do
        if next(opts) ~= nil then
          vim.lsp.config(name, opts)
        end
      end
      vim.lsp.enable(vim.tbl_keys(servers))

      -- Diagnostics presentation. Inline virtual text gets noisy on TSX
      -- files with 10+ eslint warnings — short prefix + sort-by-severity
      -- keeps the gutter readable. `update_in_insert = false` defers
      -- diagnostic recomputation until you leave insert mode (matches
      -- VSCode; otherwise every keystroke triggers a re-lint).
      vim.diagnostic.config({
        virtual_text     = { spacing = 4, prefix = "●" },
        severity_sort    = true,
        update_in_insert = false,
        float            = { border = "rounded", source = "if_many" },
      })
    end,
  },

  -- Completion. nvim-cmp wires LSP results, snippets, buffer words, and
  -- paths into a single popup. LuaSnip is the snippet runtime cmp needs
  -- (cmp itself doesn't expand snippets — it just renders the menu).
  {
    "hrsh7th/nvim-cmp",
    event = "InsertEnter",
    dependencies = {
      "hrsh7th/cmp-nvim-lsp",
      "hrsh7th/cmp-buffer",
      "hrsh7th/cmp-path",
      "L3MON4D3/LuaSnip",
      "saadparwaiz1/cmp_luasnip",
    },
    config = function()
      local cmp     = require("cmp")
      local luasnip = require("luasnip")

      cmp.setup({
        snippet = {
          expand = function(args) luasnip.lsp_expand(args.body) end,
        },
        mapping = cmp.mapping.preset.insert({
          ["<C-Space>"] = cmp.mapping.complete(),
          ["<C-e>"]     = cmp.mapping.abort(),
          -- `select = false` → <CR> on no explicit selection sends a real
          -- newline. Auto-confirming the first item turns Enter into a
          -- footgun in JSX/TSX where you often want a literal newline
          -- between props.
          ["<CR>"] = cmp.mapping.confirm({ select = false }),
          ["<Tab>"] = cmp.mapping(function(fallback)
            if cmp.visible() then cmp.select_next_item()
            elseif luasnip.expand_or_jumpable() then luasnip.expand_or_jump()
            else fallback() end
          end, { "i", "s" }),
          ["<S-Tab>"] = cmp.mapping(function(fallback)
            if cmp.visible() then cmp.select_prev_item()
            elseif luasnip.jumpable(-1) then luasnip.jump(-1)
            else fallback() end
          end, { "i", "s" }),
        }),
        -- Two-tier sources: LSP + snippets first; buffer/path only as
        -- fallback. Cuts noise in TS files where buffer-word completion
        -- would otherwise drown out ts_ls suggestions.
        sources = cmp.config.sources({
          { name = "nvim_lsp" },
          { name = "luasnip"  },
        }, {
          { name = "buffer" },
          { name = "path"   },
        }),
      })
    end,
  },
}, {
  install = { colorscheme = { "tokyonight-night" } },
  change_detection = { notify = false },
})

-- Non-plugin keymaps.
local map = vim.keymap.set
map("n", "<leader>w", "<cmd>write<cr>",      { desc = "Write file" })
map("n", "<leader>q", "<cmd>quit<cr>",       { desc = "Quit" })
map("n", "<esc>",     "<cmd>nohlsearch<cr>", { desc = "Clear search highlight" })
-- Window navigation
map("n", "<C-h>", "<C-w>h", { desc = "Window: left"  })
map("n", "<C-j>", "<C-w>j", { desc = "Window: down"  })
map("n", "<C-k>", "<C-w>k", { desc = "Window: up"    })
map("n", "<C-l>", "<C-w>l", { desc = "Window: right" })

-- LSP buffer-local keymaps. Bound on LspAttach so they only exist on
-- buffers where a server is actually running — `K` keeps its default
-- (`:h keyword`) lookup in plain-text buffers, `gd` doesn't shadow vim's
-- builtin in non-LSP files, etc.
vim.api.nvim_create_autocmd("LspAttach", {
  group = vim.api.nvim_create_augroup("user-lsp-attach", { clear = true }),
  callback = function(event)
    local function lmap(lhs, rhs, desc)
      vim.keymap.set("n", lhs, rhs, { buffer = event.buf, desc = "LSP: " .. desc })
    end
    -- `gd` prefers textDocument/definition; when no attached client
    -- advertises definitionProvider (jsonls doesn't, stock yamlls
    -- doesn't), fall through to textDocument/documentLink and jump on
    -- any link whose range covers the cursor. That's how VS Code's
    -- Ctrl-click resolves `$ref` in JSON — jsonls ships
    -- documentLinkProvider but no definitionProvider.
    lmap("gd", function()
      local buf = vim.api.nvim_get_current_buf()
      local clients = vim.lsp.get_clients({ bufnr = buf })
      for _, c in ipairs(clients) do
        if c.server_capabilities and c.server_capabilities.definitionProvider then
          return vim.lsp.buf.definition()
        end
      end
      -- Fallback: resolve documentLinks and jump if cursor sits in one.
      for _, c in ipairs(clients) do
        if c.server_capabilities and c.server_capabilities.documentLinkProvider then
          local params = { textDocument = vim.lsp.util.make_text_document_params(buf) }
          c:request("textDocument/documentLink", params, function(err, links)
            if err or not links or #links == 0 then
              vim.notify("gd: no definition/link under cursor", vim.log.levels.INFO)
              return
            end
            local pos = vim.api.nvim_win_get_cursor(0)
            local row, col = pos[1] - 1, pos[2] -- 0-indexed for LSP
            for _, link in ipairs(links) do
              local s, e = link.range.start, link.range["end"]
              local in_row = row >= s.line and row <= e.line
              local after_start = row > s.line or col >= s.character
              local before_end  = row < e.line or col <= e.character
              if in_row and after_start and before_end and link.target then
                -- vscode-json-language-server encodes intra-doc jumps as
                -- file://…#<line>,<char> (1-indexed, both).
                local uri, frag = link.target:match("^([^#]+)#?(.*)$")
                local path = vim.uri_to_fname(uri)
                vim.cmd.edit(vim.fn.fnameescape(path))
                local l, ch = frag:match("^(%d+),(%d+)$")
                if l then vim.api.nvim_win_set_cursor(0, { tonumber(l), tonumber(ch) - 1 }) end
                return
              end
            end
            vim.notify("gd: no definition/link under cursor", vim.log.levels.INFO)
          end, buf)
          return
        end
      end
      vim.lsp.buf.definition() -- no capable client — surface stock message
    end, "Goto definition (documentLink fallback)")
    lmap("gD",         vim.lsp.buf.declaration,     "Goto declaration")
    lmap("gr",         vim.lsp.buf.references,      "List references")
    lmap("gi",         vim.lsp.buf.implementation,  "Goto implementation")
    lmap("gt",         vim.lsp.buf.type_definition, "Goto type definition")
    lmap("K",          vim.lsp.buf.hover,           "Hover docs")
    lmap("<leader>rn", vim.lsp.buf.rename,          "Rename symbol")
    lmap("<leader>ca", vim.lsp.buf.code_action,     "Code action")
    lmap("<leader>cf", function() vim.lsp.buf.format({ async = true }) end, "Format buffer")
    -- vim.diagnostic.jump is the 0.11+ replacement for goto_prev/goto_next.
    -- `float = true` pops the message after jumping so you don't have to
    -- chase it with <leader>e.
    lmap("[d", function() vim.diagnostic.jump({ count = -1, float = true }) end, "Prev diagnostic")
    lmap("]d", function() vim.diagnostic.jump({ count =  1, float = true }) end, "Next diagnostic")
    lmap("<leader>e",  vim.diagnostic.open_float,   "Show line diagnostic")
  end,
})
