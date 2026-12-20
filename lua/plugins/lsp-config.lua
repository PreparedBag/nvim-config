local tabout_on = true
local autocomplete_on = true

local function raw(keys)
    return vim.api.nvim_replace_termcodes(keys, true, false, true)
end

return {
    {
        "abecodes/tabout.nvim",
        enabled = require("config.flags").get("LSP_ENABLED"),
        dependencies = { "nvim-treesitter/nvim-treesitter", "L3MON4D3/LuaSnip" },
        opts = {
            tabkey = "<Tab>",
            backwards_tabkey = "<S-Tab>",
            act_as_tab = true,
            act_as_shift_tab = true,
            enable_backwards = true,
            completion = false,
            tabouts = {
                { open = "'", close = "'" },
                { open = '"', close = '"' },
                { open = "`", close = "`" },
                { open = "(", close = ")" },
                { open = "[", close = "]" },
                { open = "{", close = "}" },
            },
            ignore_beginning = true,
            exclude = {},
        },
    },
    {
        'saghen/blink.cmp',
        enabled = require("config.flags").get("LSP_ENABLED"),
        dependencies = { 'rafamadriz/friendly-snippets' },
        version = '1.*',
        keys = {
            {
                "<leader>lo",

                function()
                    tabout_on = not tabout_on
                    vim.notify("Tabout " .. (tabout_on and "enabled" or "disabled"), vim.log.levels.INFO)
                end,
                desc = "Toggle Tabout",
            },
            {
                "<leader>lt",
                function()
                    autocomplete_on = not autocomplete_on
                    if not autocomplete_on then
                        require("blink.cmp").hide()
                    end
                    vim.notify("Autocomplete " .. (autocomplete_on and "enabled" or "disabled"), vim.log.levels.INFO)
                end,
                desc = "Toggle Autocomplete",
            },
        },
        opts = {
            keymap = {
                preset = 'none',
                ['<C-space>'] = { 'show', 'hide' },
                ['<C-s>'] = { function(cmp) cmp.show({ providers = { 'snippets' } }) end },
                ['<C-j>'] = { 'select_next', 'fallback' },
                ['<C-k>'] = { 'select_prev', 'fallback' },
                ['<CR>'] = { 'accept', 'fallback' },
                ['<C-e>'] = { 'hide', 'fallback' },
                ['<C-y>'] = { 'accept', 'fallback' },
                ['<Tab>'] = {
                    function()
                        local ok, neogen = pcall(require, "neogen")
                        if ok and neogen.jumpable() then
                            neogen.jump_next()
                            return true
                        end
                        return false
                    end,
                    function()
                        if vim.snippet.active({ direction = 1 }) then
                            vim.snippet.jump(1)
                            return true
                        end
                        return false
                    end,
                    'snippet_forward',
                    function()
                        if not tabout_on then
                            vim.api.nvim_feedkeys(raw('<Tab>'), 'n', false)
                            return true
                        end
                        return false
                    end,
                    'fallback',
                },
                ['<S-Tab>'] = {
                    function()
                        local ok, neogen = pcall(require, "neogen")
                        if ok and neogen.jumpable(true) then
                            neogen.jump_prev()
                            return true
                        end
                        return false
                    end,
                    function()
                        if vim.snippet.active({ direction = -1 }) then
                            vim.snippet.jump(-1)
                            return true
                        end
                        return false
                    end,
                    'snippet_backward',
                    function()
                        if not tabout_on then
                            vim.api.nvim_feedkeys(raw('<S-Tab>'), 'n', false)
                            return true
                        end
                        return false
                    end,
                    'fallback',
                },
            },
            snippets = { preset = 'luasnip' },
            appearance = {
                nerd_font_variant = 'mono'
            },
            completion = {
                menu = {
                    auto_show = function() return autocomplete_on end,
                },
                documentation = { auto_show = true },
            },
            sources = {
                default = function(ctx)
                    local ok, node = pcall(vim.treesitter.get_node)
                    if ok and node and vim.tbl_contains({ 'comment', 'line_comment', 'block_comment' }, node:type()) then
                        return {}
                    end

                    local bufnr = ctx and ctx.bufnr or vim.api.nvim_get_current_buf()
                    if #vim.lsp.get_clients({ bufnr = bufnr }) > 0 then
                        return { 'lsp', 'path', 'buffer' }
                    end
                    return { 'path', 'buffer' }
                end,
            },
            fuzzy = {
                implementation = "prefer_rust_with_warning"
            }
        },
        opts_extend = { "sources.default" }
    },
    {
        "danymat/neogen",
        enabled = require("config.flags").get("LSP_ENABLED"),
        dependencies = "nvim-treesitter/nvim-treesitter",
        keys = {
            {
                "<leader>lg",
                function() require("neogen").generate() end,
                desc = "Generate Doc Comment",
            },
        },
        opts = {
            snippet_engine = "luasnip",
            languages = {
                c          = { template = { annotation_convention = "doxygen" } },
                cpp        = { template = { annotation_convention = "doxygen" } },
                java       = { template = { annotation_convention = "javadoc" } },
                python     = { template = { annotation_convention = "google_docstrings" } },
                javascript = { template = { annotation_convention = "jsdoc" } },
                typescript = { template = { annotation_convention = "tsdoc" } },
                lua        = { template = { annotation_convention = "emmylua" } },
                rust       = { template = { annotation_convention = "rustdoc" } },
                go         = { template = { annotation_convention = "godoc" } },
            },
        },
    },
    {
        "Wansmer/treesj",
        enabled = require("config.flags").get("LSP_ENABLED"),
        dependencies = { "nvim-treesitter/nvim-treesitter" },
        keys = {
            { "<leader>J", "<cmd>TSJToggle<cr>", desc = "Toggle Split/Join" },
        },
        opts = {
            use_default_keymaps = false, -- using our own <leader>J above
            -- OPTION: update max length
            max_join_length = 500,
        },
    },
    -- OPTION: comment/uncomment for autopairs
    {
        "windwp/nvim-autopairs",
        event = "InsertEnter",
        enabled = require("config.flags").get("LSP_ENABLED"),
        opts = {
            check_ts = true, -- treesitter-aware: skip pairing inside strings/comments
            fast_wrap = {},  -- <M-e> fast-wraps the next node in a pair
        },
    },
    {
        "williamboman/mason.nvim",
        cmd = "Mason",
        enabled = require("config.flags").get("LSP_ENABLED"),
        build = ":MasonUpdate",
        config = function()
            require("mason").setup()
        end
    },
    {
        "L3MON4D3/LuaSnip",
        version = "v2.*",
        build = "make install_jsregexp",
        enabled = require("config.flags").get("LSP_ENABLED"),
        dependencies = { "rafamadriz/friendly-snippets" },
        config = function()
            require("luasnip.loaders.from_vscode").lazy_load()
            require("luasnip.loaders.from_lua").lazy_load({
                paths = vim.fn.stdpath("config") .. "/snippets",
            })
        end,
    },
    {
        "williamboman/mason-lspconfig.nvim",
        enabled = require("config.flags").get("LSP_ENABLED"),
        event = { "BufReadPost", "BufNewFile" },
        dependencies = { "neovim/nvim-lspconfig" },
        config = function()
            -- ============================================================================
            -- LOCAL HELPERS
            -- ============================================================================

            local is_valid_lsp_buffer = function(bufnr)
                bufnr = bufnr or vim.api.nvim_get_current_buf()
                if vim.api.nvim_get_option_value("buftype", { buf = bufnr }) ~= "" then
                    return false
                end
                local ft = vim.api.nvim_get_option_value("filetype", { buf = bufnr })
                local excluded = { "oil", "help", "qf", "netrw", "man", "lazy", "mason" }
                for _, e in ipairs(excluded) do
                    if ft == e then return false end
                end
                return true
            end

            -- ============================================================================
            -- LSP ON_ATTACH - BUFFER-LOCAL KEYMAPS
            -- ============================================================================

            local on_attach = function(client, bufnr)
                if not is_valid_lsp_buffer(bufnr) then
                    vim.lsp.buf_detach_client(bufnr, client.id)
                    return
                end

                local opts = { noremap = true, silent = true, buffer = bufnr }

                -- Small helper so per-map descriptions stay tidy
                local function map(mode, lhs, rhs, desc)
                    vim.keymap.set(mode, lhs, rhs,
                        vim.tbl_extend('force', opts, { desc = desc }))
                end

                -- Navigation
                map("n", "gd", function() require("telescope.builtin").lsp_definitions({ initial_mode = "normal" }) end,
                    "Go to Definition")
                map("n", "gD", vim.lsp.buf.declaration, "Go to Declaration")
                map("n", "gi",
                    function() require("telescope.builtin").lsp_implementations({ initial_mode = "normal" }) end,
                    "Go to Implementation")
                map("n", "gt",
                    function() require("telescope.builtin").lsp_type_definitions({ initial_mode = "normal" }) end,
                    "Go to Type Definition")

                map("n", "<leader>lq", function()
                    local items = vim.diagnostic.toqflist(vim.diagnostic.get(0))
                    for _, it in ipairs(items) do
                        it.text = (it.text or ""):gsub("%s*\n%s*", " ")
                    end
                    local name = vim.fn.expand("%:t")
                    if name == "" then name = "[No Name]" end
                    vim.fn.setqflist({}, " ", { title = "Diagnostics: " .. name, items = items })
                end, "Buffer Diagnostics to Quickfix")

                map("n", "<leader>ld",
                    function() require("telescope.builtin").diagnostics({ initial_mode = "normal" }) end,
                    "Project Diagnostics")

                -- Information
                map("n", "K", vim.lsp.buf.hover, "Hover")
                map("n", "<C-h>", vim.lsp.buf.signature_help, "Signature Help")

                -- Code actions and refactoring
                map("n", "<leader>la", vim.lsp.buf.code_action, "Code Actions")
                map("n", "<leader>ln", vim.lsp.buf.rename, "Refactor Symbol")
                map("n", "<leader>lf", function()
                    vim.lsp.buf.format({ async = true })
                end, "Format")

                -- Diagnostics
                map("n", "<leader>ll", function()
                    local cfg = vim.diagnostic.config() or {}
                    vim.diagnostic.config({
                        virtual_lines = not cfg.virtual_lines and { current_line = true } or false,
                    })
                end, "Toggle Line Diagnostics")
                map("n", "<leader>lk", function() vim.diagnostic.jump({ count = -1 }) end, "Prev Diagnostic")
                map("n", "<leader>lj", function() vim.diagnostic.jump({ count = 1 }) end, "Next Diagnostic")
                map("n", "<leader>le", function()
                    vim.diagnostic.jump({ count = 1, severity = vim.diagnostic.severity.ERROR })
                end, "Next Error")

                -- References via LSP; falls back to ripgrep only if the LSP returns nothing.
                map("n", "<leader>lr", function()
                    local word = vim.fn.expand("<cword>")
                    -- local bufnr = vim.api.nvim_get_current_buf()

                    local function ripgrep()
                        require("telescope.builtin").grep_string({
                            search = word,
                            initial_mode = "normal",
                            prompt_title = "Ripgrep: " .. word,
                        })
                    end

                    -- Clients on this buffer that actually support references
                    local clients = vim.lsp.get_clients({ bufnr = bufnr, method = "textDocument/references" })
                    if #clients == 0 then
                        vim.notify("No LSP references support, using ripgrep", vim.log.levels.INFO)
                        ripgrep()
                        return
                    end

                    -- Pass encoding explicitly -> no more position_encoding warning
                    local params = vim.lsp.util.make_position_params(0, clients[1].offset_encoding) --[[@as lsp.ReferenceParams]]
                    params.context = { includeDeclaration = true }

                    vim.lsp.buf_request_all(bufnr, "textDocument/references", params, function(results)
                        local items = {}
                        for _, res in pairs(results) do
                            if res and res.result then
                                vim.list_extend(items, res.result)
                            end
                        end

                        if #items == 0 then
                            vim.notify("No LSP references found, falling back to ripgrep", vim.log.levels.INFO)
                            vim.schedule(ripgrep)
                        else
                            vim.schedule(function()
                                local pickers = require("telescope.pickers")
                                local finders = require("telescope.finders")
                                local conf = require("telescope.config").values
                                local make_entry = require("telescope.make_entry")

                                local locations = vim.lsp.util.locations_to_items(
                                    items, clients[1].offset_encoding
                                )

                                pickers.new({}, {
                                    prompt_title = "References: " .. word,
                                    initial_mode = "normal",
                                    finder = finders.new_table({
                                        results = locations,
                                        entry_maker = make_entry.gen_from_quickfix({}),
                                    }),
                                    previewer = conf.qflist_previewer({}),
                                    sorter = conf.generic_sorter({}),
                                }):find()
                            end)
                        end
                    end)
                end, "Show References")
            end

            -- ============================================================================
            -- GLOBAL LSP KEYMAPS
            -- ============================================================================

            -- Detach LSP from current buffer only
            vim.keymap.set('n', '<leader>lc', function()
                local bufnr = vim.api.nvim_get_current_buf()
                local clients = vim.lsp.get_clients({ bufnr = bufnr })

                if #clients == 0 then
                    vim.notify("No LSP clients attached", vim.log.levels.WARN)
                    return
                end

                for _, client in ipairs(clients) do
                    vim.lsp.buf_detach_client(bufnr, client.id)
                end

                vim.api.nvim_input('<Esc>')
                vim.notify("LSP detached from buffer")
            end, { noremap = true, silent = true, desc = 'Detach LSP from Buffer' })

            -- Attach a suitable LSP to the current buffer
            vim.keymap.set('n', '<leader>ls', function()
                local bufnr = vim.api.nvim_get_current_buf()
                local filetype = vim.bo[bufnr].filetype

                if filetype == "" then
                    vim.notify("No filetype set for buffer", vim.log.levels.WARN)
                    return
                end

                local all_clients = vim.lsp.get_clients()
                local attached = 0

                for _, client in ipairs(all_clients) do
                    local fts = client.config.filetypes --[[@as string[]?]]
                    if fts then
                        for _, ft in ipairs(fts) do
                            if ft == filetype then
                                vim.lsp.buf_attach_client(bufnr, client.id)
                                on_attach(client, bufnr)
                                attached = attached + 1
                                break
                            end
                        end
                    end
                end

                if attached > 0 then
                    vim.notify("LSP attached to buffer")
                else
                    vim.notify("No suitable LSP clients found for " .. filetype, vim.log.levels.WARN)
                end
            end, { noremap = true, silent = true, desc = 'Attach LSP to Buffer' })

            -- ============================================================================
            -- LSP SERVER SETUP
            -- ============================================================================

            local flags = require("config.flags")

            local capabilities = vim.lsp.protocol.make_client_capabilities()
            pcall(function()
                capabilities = require("blink.cmp").get_lsp_capabilities(capabilities)
            end)

            -- Each key is a flag suffix under LSP_ENABLED_ and, lowercased, is
            -- also the lsp.config key and mason-lspconfig package name
            -- (CLANGD -> clangd, LUA_LS -> lua_ls, ...). Toggle these in the
            -- <leader>M "LSP_ENABLED" submenu. on_attach + capabilities are
            -- shared, injected in the loop below.
            local servers = {
                CLANGD = {
                    -- OPTION: dropped --clang-tidy to reduce CPU load. add back in if needed.
                    cmd = { "clangd", "--background-index", "-j=4", "--query-driver=/usr/bin/arm-none-eabi-*" },
                    filetypes = { "c", "cpp", "objc", "objcpp", "cuda" },
                    root_markers = { ".git", "compile_commands.json" },
                },
                PYLSP = {
                    cmd = { "pylsp" },
                    filetypes = { "python" },
                    -- HACK: webui.py and setup.py used for project specific markers.
                    root_markers = { ".git", "pyproject.toml", "setup.py", "webui.py", "main.py", "index.py", "setup.cfg", "requirements.txt", "Pipfile" },
                },
                LUA_LS = {
                    cmd = { vim.fn.stdpath("data") .. "/mason/bin/lua-language-server" },
                    filetypes = { "lua" },
                    root_markers = { ".luarc.json", ".git" },
                    settings = {
                        Lua = {
                            runtime = { version = "LuaJIT" },
                            diagnostics = { globals = { "vim" } },
                            workspace = {
                                library = { vim.env.VIMRUNTIME .. "/lua" },
                                checkThirdParty = false,
                            },
                            telemetry = { enable = false },
                        },
                    },
                },
                TS_LS = {
                    cmd = { "typescript-language-server", "--stdio" },
                    filetypes = { "javascript", "javascriptreact", "typescript", "typescriptreact" },
                    root_markers = { ".git", "package.json" },
                },
                HTML = {
                    cmd = { "vscode-html-language-server", "--stdio" },
                    filetypes = { "html" },
                    root_markers = { ".git" },
                    settings = {
                        css  = { validate = false },
                        less = { validate = false },
                        scss = { validate = false },
                        html = {
                            format = {
                                wrapLineLength = 0, -- disable wrapping/reflow
                                unformatted = "",
                                contentUnformatted = "",
                            },
                        },
                    },
                },
                CSSLS = {
                    cmd = { "vscode-css-language-server", "--stdio" },
                    filetypes = { "css", "scss", "less" },
                    root_markers = { ".git" },
                },
                JDTLS = {
                    cmd = { "jdtls" },
                    filetypes = { "java" },
                    root_markers = {
                        ".git", "pom.xml", "build.gradle",
                        "build.gradle.kts", "settings.gradle",
                    },
                    settings = {
                        java = {
                            format = {
                                enabled = true,
                                settings = {
                                    url = vim.fn.stdpath("config") .. "/java-format.xml",
                                    profile = "Default",
                                },
                            },
                        },
                    },
                },
                GOPLS = {
                    cmd = { "gopls" },
                    filetypes = { "go", "gomod", "gowork", "gotmpl" },
                    root_markers = { "go.mod", ".git", "go.work" },
                    settings = {
                        gopls = {
                            analyses = { unusedparams = true, shadow = true },
                            staticcheck = true,
                        },
                    },
                },
                RUST = {
                    cmd = { "rust-analyzer" },
                    filetypes = { "rust" },
                    root_markers = { ".git", "Cargo.toml", "Cargo.lock" },
                    settings = {
                        ["rust-analyzer"] = {
                            cargo = { allFeatures = true },
                            checkOnSave = { command = "clippy" },
                        },
                    },
                },
                BASHLS = {
                    cmd = { "bash-language-server", "start" },
                    filetypes = { "sh" },
                    root_markers = { ".git" },
                    cmd_env = { GLOB_PATTERN = "*@(.sh|.inc|.bash|.command)" },
                },
            }

            -- Register + collect every server whose submenu flag is on.
            local install_list = {}
            local enabled = {}
            for suffix, config in pairs(servers) do
                if flags.get("LSP_ENABLED_" .. suffix) then
                    local name = suffix:lower()
                    config.on_attach = on_attach
                    config.capabilities = capabilities
                    vim.lsp.config[name] = config
                    table.insert(install_list, name)
                    enabled[name] = true
                end
            end

            require("mason-lspconfig").setup({
                ensure_installed = install_list,
                handlers = {
                    function(server_name)
                        -- only enable servers whose flag is on, even if an old
                        -- one is still installed on disk from a previous toggle
                        if enabled[server_name] then
                            vim.lsp.enable(server_name)
                        end
                    end,
                },
            })
        end
    }
}
