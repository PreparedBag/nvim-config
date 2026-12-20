return {
    'mfussenegger/nvim-dap',
    enabled = require("config.flags").get("DAP_ENABLED"),
    ft = { 'c', 'cpp' },
    dependencies = {
        'rcarriga/nvim-dap-ui',
        'nvim-neotest/nvim-nio',
        'theHamsta/nvim-dap-virtual-text',
        'nvim-telescope/telescope.nvim',
    },

    config = function()
        local dap = require('dap')
        local dapui = require('dapui')
        local dapvt = require('nvim-dap-virtual-text')

        local I, W, E = vim.log.levels.INFO, vim.log.levels.WARN, vim.log.levels.ERROR
        local function notify(msg, lvl) vim.notify(msg, lvl or I) end

        -- ========================================================================
        -- 0. TARGETS
        --    `server` picks the backend: 'jlink' (default) or 'openocd'.
        --    Anything not set falls back to the backend's defaults below.
        -- ========================================================================
        local defaults = {
            jlink   = { interface = 'SWD', speed = '4000', gdb_port = 2331 },
            openocd = { speed = '2000', gdb_port = 3333 },
        }

        -- Fields each backend can't run without.
        local required = {
            jlink   = { 'device' },
            openocd = { 'openocd_cfg' },
        }

        local presets = {
            ['050-merlin-hh'] = { server = 'jlink', device = 'STM32L433CC' },
            ['061-scavenger'] = { server = 'jlink', device = 'STM32G0B1KB' },
            ['STM32G071RB']   = {
                server      = 'openocd',
                openocd_cfg = { 'interface/stlink.cfg', 'target/stm32g0x.cfg' },
            },
            -- ['NAME'] = { server = 'jlink', device = 'DEVICE' },  -- speed/port optional
        }

        local active = nil       -- resolved config table
        local selected_elf = nil -- path to ELF being debugged

        -- GDB server job state (shared by flash/recover/start/stop below)
        local server_job = nil
        local server_ready = false

        -- ========================================================================
        -- 1. BACKENDS  (J-Link / OpenOCD)
        --    flash_cmd / recover_cmd return: cmd, cleanup_fn (or nil on failure)
        -- ========================================================================
        local function jlink_exe(cfg, script_path, script_body)
            local f = io.open(script_path, 'w')
            if not f then return nil end
            f:write(script_body)
            f:close()

            local cmd = {
                'JLinkExe', '-device', cfg.device, '-if', cfg.interface,
                '-speed', cfg.speed, '-autoconnect', '1', '-CommandFile', script_path,
            }
            return cmd, function() os.remove(script_path) end
        end

        local function openocd_base(cfg)
            local cmd = { 'openocd' }
            for _, file in ipairs(cfg.openocd_cfg) do
                vim.list_extend(cmd, { '-f', file })
            end
            if cfg.speed ~= '' then
                vim.list_extend(cmd, { '-c', 'adapter speed ' .. cfg.speed })
            end
            return cmd
        end

        local backends = {
            jlink = {
                label         = 'J-Link',
                ready_pattern = 'Waiting for GDB connection',
                reset_cmd     = 'monitor reset', -- J-Link reset also halts
                exclusive     = false,
                stderr_filter = nil,             -- report all stderr

                server_cmd    = function(cfg)
                    return {
                        'JLinkGDBServer',
                        '-device', cfg.device,
                        '-if', cfg.interface,
                        '-speed', cfg.speed,
                        '-port', tostring(cfg.gdb_port),
                    }
                end,

                flash_cmd     = function(cfg, elf)
                    local body = ('erase\nloadfile %s\nreset\ngo\nexit\n'):format(elf)
                    return jlink_exe(cfg, '/tmp/jlink_flash.jlink', body)
                end,

                recover_cmd   = function(cfg)
                    -- reset (halts), then go (resume)
                    return jlink_exe(cfg, '/tmp/jlink_recover.jlink', 'r\ng\nexit\n')
                end,
            },

            openocd = {
                label         = 'OpenOCD',
                ready_pattern = 'Listening on port %d+ for gdb connections',
                reset_cmd     = 'monitor reset halt', -- plain `reset` would let it run
                exclusive     = true,                 -- only one openocd can own the probe
                stderr_filter = 'Error',              -- openocd logs everything to stderr

                server_cmd    = function(cfg)
                    local cmd = openocd_base(cfg)
                    vim.list_extend(cmd, { '-c', 'gdb_port ' .. tostring(cfg.gdb_port) })
                    return cmd
                end,

                flash_cmd     = function(cfg, elf)
                    local cmd = openocd_base(cfg)
                    vim.list_extend(cmd, { '-c', ('program {%s} verify reset exit'):format(elf) })
                    return cmd, function() end
                end,

                recover_cmd   = function(cfg)
                    local cmd = openocd_base(cfg)
                    vim.list_extend(cmd, { '-c', 'init', '-c', 'reset run', '-c', 'shutdown' })
                    return cmd, function() end
                end,
            },
        }

        local function backend()
            return backends[active and active.server or 'jlink']
        end

        -- True if the probe is held by a running server that won't share it.
        local function probe_busy(be)
            if be.exclusive and server_job then
                notify(be.label .. ' server is using the probe — stop it first (<Leader>dq)', W)
                return true
            end
            return false
        end

        -- ========================================================================
        -- 2. CONFIG RESOLUTION  (project file > single preset > picker)
        -- ========================================================================

        -- Fill in backend defaults and check required fields. Returns cfg or nil.
        local function normalize(name, raw)
            local server = raw.server or 'jlink'
            if not defaults[server] then
                notify(('DAP config %s: unknown server "%s"'):format(name, server), E)
                return nil
            end

            local cfg = vim.tbl_extend('force', defaults[server], raw, { server = server })
            cfg.speed = tostring(cfg.speed) -- allow speed = 4000 or '4000'

            for _, key in ipairs(required[server]) do
                if cfg[key] == nil then
                    notify(('DAP config %s: missing "%s"'):format(name, key), E)
                    return nil
                end
            end
            return cfg
        end

        local function resolve_config(cb)
            if active then
                if cb then cb() end
                return
            end

            local available = require('config.project').section('dap') or presets

            local function activate(name)
                local cfg = normalize(name, available[name])
                if not cfg then return false end
                active = cfg
                notify(('DAP config: %s (%s)'):format(name, backends[cfg.server].label))
                return true
            end

            local names = vim.tbl_keys(available)
            if #names == 1 then
                if activate(names[1]) and cb then cb() end
                return
            end

            table.sort(names)
            vim.ui.select(names, { prompt = 'Debug Target: ' }, function(choice)
                if choice and activate(choice) and cb then cb() end
            end)
        end

        -- ========================================================================
        -- 3. STATE  (single source of truth)
        --    active/inactive = dap.session()  |  running/paused = listeners
        -- ========================================================================
        local running = false

        local function state()
            if not dap.session() then return 'inactive' end
            return running and 'running' or 'paused'
        end

        -- --- Visual: dapui window titles + REPL state label --------------------
        local titles = {
            dapui_scopes      = 'SCOPES',
            dapui_breakpoints = 'BREAKPOINTS',
            dapui_stacks      = 'STACKS',
            dapui_watches     = 'WATCHES',
            dapui_console     = 'CONSOLE',
            ['dap-repl']      = 'REPL',
        }

        local function winbar_for(ft)
            local base = titles[ft]
            if not base then return nil end
            if ft ~= 'dap-repl' then
                return '%=%#DapWinBar# ' .. base .. ' %*%='
            end
            local s = state()
            local hl, label = 'DapStateOff', 'INACTIVE'
            if s == 'running' then
                hl, label = 'DapStateRun', 'RUNNING'
            elseif s == 'paused' then
                hl, label = 'DapStatePause', 'PAUSED'
            end
            return '%=%#' .. hl .. '# REPL · ' .. label .. ' %*%='
        end

        local function style_win(win)
            if not vim.api.nvim_win_is_valid(win) then return end
            local buf = vim.api.nvim_win_get_buf(win)
            local wb = winbar_for(vim.bo[buf].filetype)
            if not wb then return end
            local opt = vim.api.nvim_set_option_value
            opt('winbar', wb, { win = win })
            opt('winhighlight', 'WinBar:CursorLine,WinBarNC:CursorLine', { win = win })
            for _, o in ipairs({ 'cursorline', 'cursorcolumn', 'number', 'relativenumber' }) do
                opt(o, false, { win = win })
            end
            opt('signcolumn', 'no', { win = win })
        end

        vim.api.nvim_create_autocmd({ 'BufWinEnter', 'WinEnter', 'FileType' }, {
            callback = function() style_win(vim.api.nvim_get_current_win()) end,
        })

        -- Re-read truth and repaint everything. Scheduled so dap.session()
        -- reflects post-event state (terminate/exit/restart/attach).
        local function refresh()
            vim.schedule(function()
                for _, win in ipairs(vim.api.nvim_list_wins()) do
                    style_win(win)
                end
            end)
        end

        local COL = {
            run = '#98c379',
            pause = '#e5c07b',
        }

        local function hl_fg(name)
            local hl = vim.api.nvim_get_hl(0, { name = name, link = false })
            return hl and hl.fg
        end

        local theme = require("after.theme-utils")
        theme.on_colorscheme(function()
            vim.api.nvim_set_hl(0, 'DapWinBar', { fg = hl_fg('Title'), bold = true })
            vim.api.nvim_set_hl(0, 'DapUIWindowSeparator', { fg = 'none', bg = 'none' })
            vim.api.nvim_set_hl(0, 'DapStateRun', { fg = COL.run, bold = true })
            vim.api.nvim_set_hl(0, 'DapStatePause', { fg = COL.pause, bold = true })
            vim.api.nvim_set_hl(0, 'DapStateOff', { fg = hl_fg('Title'), bold = true })
        end)

        -- --- State listeners (the actual sync) --------------------------------
        local function mark(v)
            running = v
            refresh()
        end

        dap.listeners.after.event_initialized['ui'] = function() mark(true) end
        dap.listeners.after.event_stopped['ui']     = function() mark(false) end
        dap.listeners.after.event_continued['ui']   = function() mark(true) end
        dap.listeners.after.event_terminated['ui']  = function() mark(false) end
        dap.listeners.after.event_exited['ui']      = function() mark(false) end
        dap.listeners.after.disconnect['ui']        = function() mark(false) end

        -- cpptools is unreliable about event_continued, so also mark running
        -- off the request responses themselves.
        for _, req in ipairs({ 'continue', 'next', 'stepIn', 'stepOut', 'stepBack', 'reverseContinue' }) do
            dap.listeners.after[req]['ui'] = function() mark(true) end
        end

        -- ========================================================================
        -- 4. dap-virtual-text
        -- ========================================================================
        dapvt.setup({
            enabled = true,
            enabled_commands = true,
            highlight_changed_variables = true,
            highlight_new_as_changed = false,
            show_stop_reason = true,
            commented = false,
            only_first_definition = true,
            all_references = false,
            filter_references_pattern = '<module',
            virt_text_pos = 'eol',
            all_frames = false,
            virt_lines = false,
            virt_text_win_col = nil,
        })

        -- ========================================================================
        -- 5. dap-ui  (controls disabled -> no button row; state shown in winbar)
        -- ========================================================================
        dapui.setup({
            icons = { expanded = '▾', collapsed = '▸', current_frame = '▸' },
            mappings = {
                expand = { '<CR>', '<2-LeftMouse>' },
                open = 'o',
                remove = 'd',
                edit = 'e',
                repl = 'r',
                toggle = 't',
            },
            element_mappings = {},
            expand_lines = true,
            layouts = {
                {
                    elements = {
                        { id = 'breakpoints', size = 0.15 },
                        { id = 'watches',     size = 0.55 },
                        { id = 'scopes',      size = 0.15 },
                        { id = 'stacks',      size = 0.15 },
                    },
                    size = 45,
                    position = 'left',
                },
                {
                    elements = { { id = 'repl', size = 1.0 } },
                    size = 10,
                    position = 'bottom',
                },
            },
            controls = { enabled = false },
            floating = {
                max_height = 0.9,
                max_width = 0.9,
                border = 'single',
                mappings = { close = { 'q', '<Esc>' } },
            },
            windows = { indent = 1 },
            render = { max_type_length = 100, max_value_lines = 100, indent = 1 },
        })

        -- Auto open/close UI + auto-scroll REPL
        dap.listeners.after.event_initialized['dapui'] = function()
            vim.defer_fn(function() pcall(dapui.open) end, 100)
        end
        dap.listeners.before.event_terminated['dapui'] = function() pcall(dapui.close) end
        dap.listeners.before.event_exited['dapui']     = function() pcall(dapui.close) end

        dap.listeners.after.event_output['scroll']     = function()
            vim.schedule(function()
                for _, win in ipairs(vim.fn.win_findbuf(vim.fn.bufnr('dap-repl'))) do
                    vim.api.nvim_win_call(win, function() vim.cmd('normal! G') end)
                end
            end)
        end

        -- ========================================================================
        -- 6. Signs
        -- ========================================================================
        vim.fn.sign_define('DapBreakpoint', { text = '🔴', texthl = 'DapBreakpoint' })
        vim.fn.sign_define('DapBreakpointCondition', { text = '🟡', texthl = 'DapBreakpoint' })
        vim.fn.sign_define('DapBreakpointRejected', { text = '🚫', texthl = 'DapBreakpointRejected' })
        vim.fn.sign_define('DapStopped', { text = '▶️', texthl = 'DapStopped', linehl = 'debugPC' })
        vim.fn.sign_define('DapLogPoint', { text = '📝', texthl = 'DapLogPoint' })

        -- ========================================================================
        -- 7. Adapter + configuration (port pulled from `active` at launch)
        --    The GDB server is started by start_server(), not by cpptools,
        --    so no debugServerPath / serverStarted here.
        -- ========================================================================
        dap.adapters.cppdbg = {
            id = 'cppdbg',
            type = 'executable',
            command = vim.fn.stdpath('data') .. '/mason/bin/OpenDebugAD7',
        }

        dap.configurations.c = {
            {
                name = 'STM32 (GDB server via cpptools)',
                type = 'cppdbg',
                request = 'launch',
                program = function()
                    if selected_elf then return selected_elf end
                    notify('No ELF set — use <Leader>dte', E)
                    return nil
                end,
                cwd = '${workspaceFolder}',
                stopAtEntry = false,
                MIMode = 'gdb',
                targetArchitecture = 'arm',
                miDebuggerPath = 'gdb-multiarch',
                miDebuggerServerAddress = function()
                    return 'localhost:' .. active.gdb_port
                end,
                filterStderr = true,
                filterStdout = false,
                externalConsole = false,
                setupCommands = {
                    { text = '-enable-pretty-printing', description = 'Pretty print', ignoreFailures = true },
                    { text = '-gdb-set mi-async on',    description = 'Async',        ignoreFailures = true },
                },
                -- Runs AFTER the remote connection is established — setupCommands
                -- can fire too early for `monitor` to be recognized yet.
                -- A function so the reset command follows the active backend
                -- (nvim-dap only resolves functions on top-level fields).
                postRemoteConnectCommands = function()
                    return {
                        {
                            text = backend().reset_cmd,
                            description = 'Reset to vector before halting',
                            ignoreFailures = true,
                        },
                    }
                end,
            },
        }
        dap.configurations.cpp = dap.configurations.c

        -- ========================================================================
        -- 8. ELF picker (Telescope)
        -- ========================================================================
        local function select_elf(cb)
            require('telescope.builtin').find_files({
                prompt_title = 'Select ELF for Debugging',
                cwd = vim.fn.getcwd(),
                hidden = true,
                find_command = { 'rg', '--files', '--hidden', '--no-ignore', '--glob', '!.git/*' },
                attach_mappings = function(bufnr)
                    local actions = require('telescope.actions')
                    local astate = require('telescope.actions.state')
                    actions.select_default:replace(function()
                        actions.close(bufnr)
                        local sel = astate.get_selected_entry()
                        if not sel then return end
                        selected_elf = sel.path or sel[1]
                        notify('ELF: ' .. selected_elf)
                        if cb then vim.defer_fn(cb, 100) end
                    end)
                    return true
                end,
            })
        end

        -- ========================================================================
        -- 9. Flash (independent of the debug session)
        -- ========================================================================
        local function flash_elf()
            if not active then
                resolve_config(flash_elf)
                return
            end
            if not selected_elf then
                select_elf(flash_elf)
                return
            end
            if vim.fn.filereadable(selected_elf) ~= 1 then
                notify('ELF not found: ' .. selected_elf, E)
                return
            end

            local be = backend()
            if probe_busy(be) then return end

            local cmd, cleanup = be.flash_cmd(active, selected_elf)
            if not cmd then
                notify('Cannot write flash script', E)
                return
            end

            notify('Flashing ' .. selected_elf .. '...')
            local out = {}
            local function collect(_, d)
                for _, l in ipairs(d or {}) do
                    if l ~= '' then table.insert(out, l) end
                end
            end

            vim.fn.jobstart(cmd, {
                on_stdout = collect,
                on_stderr = collect,
                on_exit = function(_, code)
                    if code == 0 then
                        notify('Flash complete!')
                    else
                        local tail = table.concat({ unpack(out, math.max(1, #out - 8)) }, '\n')
                        notify('Flash failed (' .. code .. ')\n' .. tail, E)
                    end
                    cleanup()
                end,
            })
        end

        -- ========================================================================
        -- 10. GDB Server + session lifecycle
        -- ========================================================================

        -- Start a debug session against the running GDB server.
        -- No dap.continue() here: calling it while the session is still
        -- starting makes nvim-dap show its "Session active" picker.
        -- Instead, resume once on the first stop (the reset/halt from
        -- postRemoteConnectCommands); later stops are real breakpoints.
        local function launch_session()
            if dap.session() then return end
            dap.listeners.after.event_stopped['autostart'] = function()
                dap.listeners.after.event_stopped['autostart'] = nil
                dap.continue()
            end
            dap.run(dap.configurations.c[1])
        end

        local function start_server()
            if server_job then
                notify('GDB Server already running')
                return
            end
            if not active then
                resolve_config(start_server)
                return
            end
            if not selected_elf then
                select_elf(start_server)
                return
            end

            server_ready = false
            local be = backend()
            local cmd = be.server_cmd(active)
            local port = active.gdb_port

            -- fire-once: line can arrive fragmented or repeat.
            -- Checked on both streams (JLinkGDBServer: stdout, OpenOCD: stderr).
            local function check_ready(data)
                for _, line in ipairs(data or {}) do
                    if not server_ready and line:match(be.ready_pattern) then
                        server_ready = true
                        notify('GDB Server ready on :' .. port)
                        -- JLinkGDBServer can misreport its own state if commanded
                        -- too soon after this line; 500ms clears that window.
                        vim.defer_fn(launch_session, 500)
                    end
                end
            end

            server_job = vim.fn.jobstart(cmd, {
                on_stdout = function(_, data) check_ready(data) end,
                on_stderr = function(_, data)
                    check_ready(data)
                    local lines = {}
                    for _, l in ipairs(data or {}) do
                        local wanted = not be.stderr_filter or l:match(be.stderr_filter)
                        if l ~= '' and wanted then table.insert(lines, l) end
                    end
                    if #lines > 0 then
                        notify(be.label .. ': ' .. table.concat(lines, '\n'), W)
                    end
                end,
                on_exit = function(_, code)
                    server_job = nil
                    server_ready = false
                    -- server died: tear down any dangling session so state clears
                    if dap.session() then pcall(dap.terminate) end
                    notify('GDB Server stopped' .. (code ~= 0 and (' (code ' .. code .. ')') or ''),
                        code ~= 0 and W or I)
                end,
            })

            if not server_job or server_job <= 0 then
                server_job = nil
                notify('Failed to start GDB Server (' .. cmd[1] .. ')', E)
            else
                notify('Starting ' .. be.label .. ' GDB Server...')
            end
        end

        local function kill_server()
            if server_job then
                pcall(vim.fn.jobstop, server_job)
                server_job = nil
            end
            server_ready = false
        end

        -- Full teardown for <Leader>dq
        local function teardown()
            local function finish()
                dap.listeners.after.event_stopped['autostart'] = nil
                pcall(dap.close) -- no-op if the session already closed itself
                pcall(dapui.close)
                pcall(function() dap.repl.close() end)
                vim.cmd('silent! sign unplace *')
                running = false
                kill_server()
                refresh()
                notify('DAP torn down')
            end
            if dap.session() then
                dap.terminate(nil, nil, function() vim.schedule(finish) end)
                vim.defer_fn(function() if dap.session() then finish() end end, 1500)
            else
                finish()
            end
        end

        -- Manual recover: reset + resume, no erase/reflash.
        local function recover_target()
            if not active then
                resolve_config(recover_target)
                return
            end

            local be = backend()
            if probe_busy(be) then return end

            local cmd, cleanup = be.recover_cmd(active)
            if not cmd then
                notify('Cannot write recover script', E)
                return
            end

            notify('Recovering target...')
            vim.fn.jobstart(cmd, {
                on_exit = function(_, code)
                    notify(code == 0 and 'Target recovered' or ('Recover failed (' .. code .. ')'),
                        code == 0 and I or E)
                    cleanup()
                end,
            })
        end

        -- True restart: end the current session and relaunch a fresh one
        -- against the SAME still-running GDB server, so the full launch
        -- sequence (including postRemoteConnectCommands' reset) runs again.
        -- Relaunch waits for the terminate/disconnect event: the terminate
        -- callback can fire while dap.session() still points at the old one.
        local function restart_target()
            if not server_job then
                notify('No GDB server running — use <Leader>ds', W)
                return
            end
            if not dap.session() then
                launch_session()
                return
            end

            local function relaunch()
                dap.listeners.after.event_terminated['restart'] = nil
                dap.listeners.after.disconnect['restart'] = nil
                vim.schedule(launch_session)
            end
            dap.listeners.after.event_terminated['restart'] = relaunch
            dap.listeners.after.disconnect['restart'] = relaunch
            dap.terminate()
        end

        -- ========================================================================
        -- 11. Expression under the cursor (word + . -> [] chains)
        -- ========================================================================
        local function expr_under_cursor()
            local line = vim.fn.getline('.')
            local col = vim.fn.col('.') - 1

            local finish = col
            while finish <= #line and line:sub(finish, finish):match('[%w_]') do
                finish = finish + 1
            end

            local start = col
            while start > 0 and line:sub(start, start):match('[%w_%.%->%[%]]') do
                start = start - 1
            end
            start = start + 1

            return line:sub(start, finish - 1)
        end

        -- ========================================================================
        -- 12. Keymaps
        -- ========================================================================
        local function map(lhs, rhs, desc)
            vim.keymap.set('n', lhs, rhs, { noremap = true, silent = true, desc = desc })
        end

        -- Target / session lifecycle
        map('<Leader>ds', start_server, 'Start Debug Session')
        map('<Leader>dtp', function()
            active = nil
            resolve_config()
        end, 'Pick Target')
        map('<Leader>dte', function() select_elf() end, 'Set ELF')
        map('<Leader>dtf', flash_elf, 'Flash ELF')
        map('<Leader>dtr', recover_target, 'Recover Target')
        map('<Leader>dtt', dap.terminate, 'Terminate')
        map('<Leader>dq', teardown, 'Stop Debug Session')

        map('<Leader>dc', dap.continue, 'Continue')
        map('<Leader>dr', restart_target, 'Restart Target')
        map('<Leader>dp', dap.pause, 'Pause')

        -- Stepping
        map('<Leader>di', dap.step_into, 'Step Into')
        map('<Leader>do', dap.step_over, 'Step Over')
        map('<Leader>dO', dap.step_out, 'Step Out')
        map('<Leader>dC', dap.run_to_cursor, 'Run to Cursor')

        -- Breakpoints
        map('<Leader>db', dap.toggle_breakpoint, 'Toggle Breakpoint')
        map('<Leader>dB', function()
            dap.set_breakpoint(vim.fn.input('Breakpoint condition: '))
        end, 'Conditional Breakpoint')
        map('<Leader>dx', dap.clear_breakpoints, 'Clear Breakpoints')

        -- Eval / watches / print
        vim.keymap.set({ 'n', 'v' }, '<Leader>de', dapui.eval,
            { noremap = true, silent = true, desc = 'Eval' })
        map('<Leader>dw', function()
            local w = expr_under_cursor()
            if w == '' then
                notify('No variable under cursor', W)
                return
            end
            dapui.elements.watches.add(w)
            notify("Watch: '" .. w .. "'")
        end, 'Add to Watches')
        map('<Leader>dW', function()
            local w = expr_under_cursor()
            if w == '' then
                notify('No variable under cursor', W)
                return
            end
            dap.repl.execute('`p ' .. w)
            notify("Printed '" .. w .. "'")
        end, 'Print Variable')

        -- Stack navigation
        map('<Leader>dj', dap.up, 'Stack Up')
        map('<Leader>dk', dap.down, 'Stack Down')

        -- UI toggle
        map('<Leader>du', function()
            local open = false
            for _, win in ipairs(vim.api.nvim_list_wins()) do
                if titles[vim.bo[vim.api.nvim_win_get_buf(win)].filetype] then
                    open = true
                    break
                end
            end
            dapui.close()
            if not open then
                vim.defer_fn(function()
                    dapui.open({ reset = true })
                    vim.schedule(function() vim.cmd('wincmd =') end)
                end, 50)
            end
        end, 'Toggle UI')

        -- Jump to watches window (toggle back)
        map('<Leader>ww', function()
            if vim.bo.filetype == 'dapui_watches' then
                if vim.g.dap_return_win and vim.api.nvim_win_is_valid(vim.g.dap_return_win) then
                    vim.api.nvim_set_current_win(vim.g.dap_return_win)
                    vim.g.dap_return_win = nil
                end
                return
            end
            vim.g.dap_return_win = vim.api.nvim_get_current_win()
            for _, win in ipairs(vim.api.nvim_list_wins()) do
                if vim.bo[vim.api.nvim_win_get_buf(win)].filetype == 'dapui_watches' then
                    vim.api.nvim_set_current_win(win)
                    return
                end
            end
            notify('Watches window not found', W)
        end, 'Toggle Watches')

        -- Logging
        map('<Leader>dv', function()
            dap.set_log_level('TRACE')
            notify('DAP log: ' .. vim.fn.stdpath('cache') .. '/dap.log')
        end, 'Verbose Logging')

        notify('DAP Configured Successfully!')
    end,
}
