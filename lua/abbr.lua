
local M = {}

local GROUP_NAME = "CustomSpaceAbbreviations"

local MAP_DESC = "custom-space-abbr:expand"

local registrations = {}
local installed = {}
local warned = {}

local space_termcode = vim.api.nvim_replace_termcodes(
    "<Space>",
    true,
    false,
    true
)

local group = vim.api.nvim_create_augroup(GROUP_NAME, {
    clear = true,
})

-- ---------------------------------------------------------
-- Pattern handling
-- ---------------------------------------------------------

local function normalize_patterns(pattern)
    local patterns

    if type(pattern) == "string" then
        patterns = vim.split(pattern, ",", {
            trimempty = true,
        })
    elseif type(pattern) == "table" then
        patterns = vim.deepcopy(pattern)
    else
        error("Pattern must be a string or a list of strings", 3)
    end

    local result = {}
    local seen = {}

    for _, item in ipairs(patterns) do
        assert(
            type(item) == "string" and item ~= "",
            "Patterns must be non-empty strings"
        )

        item = vim.trim(item)

        if item ~= "" and not seen[item] then
            seen[item] = true
            table.insert(result, item)
        end
    end

    assert(#result > 0, "At least one pattern is required")

    return result
end

local function pattern_matches(pattern, ft)
    if pattern == "*" then
        return true
    end

    local ok, regex = pcall(vim.fn.glob2regpat, pattern)

    if not ok then
        return false
    end

    local match_ok, result = pcall(vim.fn.match, ft, regex)

    return match_ok and result >= 0
end

local function registration_matches(registration, ft)
    for _, pattern in ipairs(registration.patterns) do
        if pattern_matches(pattern, ft) then
            return true
        end
    end

    return false
end

-- ---------------------------------------------------------
-- Abbreviation handling
-- ---------------------------------------------------------

local function normalize_abbreviations(abbrs)
    assert(
        type(abbrs) == "table",
        "Abbreviations must be a table"
    )

    local result = {}

    for key, value in pairs(abbrs) do
        assert(
            type(key) == "string" and key ~= "",
            "Abbreviation keys must be non-empty strings"
        )

        assert(
            not key:find("[\r\n]"),
            "Abbreviation keys cannot contain newlines"
        )

        assert(
            type(value) == "string" or type(value) == "function",
            "Abbreviation values must be strings or functions"
        )

        result[key] = value
    end

    return result
end

local function get_effective_abbreviations(ft)
    local result = {}
    local sources = {}

    -- Registrations added later have higher priority.
    for _, registration in ipairs(registrations) do
        if registration_matches(registration, ft) then
            for key, value in pairs(registration.abbrs) do
                result[key] = value
                sources[key] = registration
            end
        end
    end

    return result, sources
end

local function get_sorted_keys(abbrs)
    local keys = vim.tbl_keys(abbrs)

    table.sort(keys, function(a, b)
        if #a == #b then
            return a < b
        end

        return #a > #b
    end)

    return keys
end

-- ---------------------------------------------------------
-- Keymap ownership
-- ---------------------------------------------------------

local function is_space_lhs(lhs)
    if lhs == " " or lhs == "<Space>" then
        return true
    end

    local ok, termcodes = pcall(
        vim.api.nvim_replace_termcodes,
        lhs,
        true,
        false,
        true
    )

    return ok and termcodes == space_termcode
end

local function find_space_mapping(mappings)
    for _, mapping in ipairs(mappings) do
        if is_space_lhs(mapping.lhs) then
            return mapping
        end
    end
end

local function is_our_mapping(mapping, buf)
    if not mapping then
        return false
    end

    return (
        (installed[buf] ~= nil
            and mapping.callback == installed[buf])
        or mapping.desc == MAP_DESC
    )
end

local function warn_conflict(buf, scope)
    if warned[buf] then
        return
    end

    warned[buf] = true

    vim.notify(
        string.format(
            "Custom abbreviations disabled in buffer %d: "
                .. "an existing insert-mode <Space> mapping exists (%s).",
            buf,
            scope
        ),
        vim.log.levels.WARN,
        {
            title = "Custom abbreviations",
        }
    )
end

-- Remove mappings left behind by an earlier module instance.
local function cleanup_old_mappings()
    for _, buf in ipairs(vim.api.nvim_list_bufs()) do
        if vim.api.nvim_buf_is_valid(buf) then
            local mapping = find_space_mapping(
                vim.api.nvim_buf_get_keymap(buf, "i")
            )

            if mapping and mapping.desc == MAP_DESC then
                pcall(
                    vim.keymap.del,
                    "i",
                    "<Space>",
                    { buffer = buf }
                )
            end
        end
    end
end

cleanup_old_mappings()

-- ---------------------------------------------------------
-- Buffer mappings
-- ---------------------------------------------------------

local function report_error(message)
    vim.schedule(function()
        vim.notify(
            message,
            vim.log.levels.ERROR,
            {
                title = "Custom abbreviations",
            }
        )
    end)
end

local function refresh_buffer(buf)
    if not vim.api.nvim_buf_is_valid(buf) then
        return
    end

    local ft = vim.bo[buf].filetype

    local abbrs = get_effective_abbreviations(ft)

    local local_mapping = find_space_mapping(
        vim.api.nvim_buf_get_keymap(buf, "i")
    )

    local owns_mapping = is_our_mapping(local_mapping, buf)

    -- Nothing to expand: remove only our own mapping.
    if not next(abbrs) then
        if owns_mapping then
            pcall(
                vim.keymap.del,
                "i",
                "<Space>",
                { buffer = buf }
            )
        end

        installed[buf] = nil
        warned[buf] = nil

        return
    end

    -- Never overwrite another buffer-local mapping.
    if local_mapping and not owns_mapping then
        installed[buf] = nil
        warn_conflict(buf, "buffer-local")
        return
    end

    -- Also respect existing global insert-mode mappings.
    if not local_mapping then
        local global_mapping = find_space_mapping(
            vim.api.nvim_get_keymap("i")
        )

        if global_mapping then
            installed[buf] = nil
            warn_conflict(buf, "global")
            return
        end
    end

    warned[buf] = nil

    local keys = get_sorted_keys(abbrs)

    local function expand_space()
        local cursor = vim.api.nvim_win_get_cursor(0)

        local line = vim.api.nvim_buf_get_lines(
            buf,
            cursor[1] - 1,
            cursor[1],
            false
        )[1] or ""

        -- Cursor column is a zero-based byte offset.
        local before = line:sub(1, cursor[2])

        for _, key in ipairs(keys) do
            if before:sub(-#key) == key then
                local value = abbrs[key]

                if type(value) == "function" then
                    local ok, result = pcall(value)

                    if not ok then
                        report_error(
                            "Expansion failed for '"
                                .. key
                                .. "': "
                                .. tostring(result)
                        )

                        return " "
                    end

                    value = result
                end

                if type(value) ~= "string" then
                    report_error(
                        "Abbreviation '"
                            .. key
                            .. "' must produce a string"
                    )

                    return " "
                end

                return string.rep("<BS>", vim.fn.strchars(key)) .. value
            end
        end

        return " "
    end

    vim.keymap.set("i", "<Space>", expand_space, {
        buffer = buf,
        expr = true,
        replace_keycodes = true,
        silent = true,
        desc = MAP_DESC,
    })

    installed[buf] = expand_space
end

local function refresh_all()
    for _, buf in ipairs(vim.api.nvim_list_bufs()) do
        if vim.api.nvim_buf_is_loaded(buf) then
            refresh_buffer(buf)
        end
    end
end

-- ---------------------------------------------------------
-- Autocommands
-- ---------------------------------------------------------

vim.api.nvim_create_autocmd("FileType", {
    group = group,
    callback = function(ev)
        refresh_buffer(ev.buf)
    end,
})

vim.api.nvim_create_autocmd("BufWipeout", {
    group = group,
    callback = function(ev)
        installed[ev.buf] = nil
        warned[ev.buf] = nil
    end,
})

-- ---------------------------------------------------------
-- Public API
-- ---------------------------------------------------------

function M.add(pattern, abbrs)
    local registration = {
        patterns = normalize_patterns(pattern),
        abbrs = normalize_abbreviations(abbrs),
    }

    table.insert(registrations, registration)

    refresh_all()

    return registration
end

function M.remove(registration)
    for i = #registrations, 1, -1 do
        if registrations[i] == registration then
            table.remove(registrations, i)
            refresh_all()
            return true
        end
    end

    return false
end

function M.clear()
    registrations = {}
    refresh_all()
end

function M.refresh()
    refresh_all()
end

function M.date(format)
    assert(
        format == nil or type(format) == "string",
        "Date format must be a string"
    )

    return function()
        return os.date(format or "%Y-%m-%d")
    end
end

-- ---------------------------------------------------------
-- Floating window
-- ---------------------------------------------------------

local function format_value(value)
    if type(value) == "function" then
        return "<dynamic function>"
    end

    -- Keep every entry on a single line.
    return vim.inspect(value):gsub("[\r\n]+", " ")
end

local function show_abbreviations()
    local current_buf = vim.api.nvim_get_current_buf()
    local current_ft = vim.bo[current_buf].filetype

    local current_abbrs, current_sources =
        get_effective_abbreviations(current_ft)

    local other_abbrs = {}
    local global = {}

    -- Collect abbreviation sources from loaded buffers.
    local buffer_sources = {}

    for _, buf in ipairs(vim.api.nvim_list_bufs()) do
        if vim.api.nvim_buf_is_loaded(buf) then
            local ft = vim.bo[buf].filetype

            if ft ~= "" then
                local _, sources = get_effective_abbreviations(ft)

                table.insert(buffer_sources, sources)
            end
        end
    end

    -- Categorize effective abbreviations.
    for key, value in pairs(current_abbrs) do
        local source = current_sources[key]
        local is_global = false

        for _, pattern in ipairs(source.patterns) do
            if pattern == "*" then
                is_global = true
                break
            end
        end

        if is_global then
            table.insert(global, { key, value })
        else
            local count = 0

            for _, sources in ipairs(buffer_sources) do
                if sources[key] == source then
                    count = count + 1
                end
            end

            table.insert(other_abbrs, { key, value })
        end
    end

    local function sort_entries(entries)
        table.sort(entries, function(a, b)
            return a[1] < b[1]
        end)
    end

    sort_entries(other_abbrs)
    sort_entries(global)

    local lines = {}

    local function add_section(title, entries)
        table.insert(lines, title)
        table.insert(lines, string.rep("─", #title))

        if #entries == 0 then
            table.insert(lines, "  (none)")
        else
            for _, entry in ipairs(entries) do
                table.insert(
                    lines,
                    string.format(
                        "  %-22s → %s",
                        entry[1],
                        format_value(entry[2])
                    )
                )
            end
        end

        table.insert(lines, "")
    end

    if #other_abbrs > 1 then
        add_section(
            "CURRENT BUFFER " .. "(" .. (current_ft ~= "" and current_ft or "<none>") .. ")",
            other_abbrs
        )
    end
    add_section("ALL BUFFERS (*)", global)

    -- Create floating buffer.
    local float_buf = vim.api.nvim_create_buf(false, true)

    vim.bo[float_buf].buftype = "nofile"
    vim.bo[float_buf].bufhidden = "wipe"
    vim.bo[float_buf].swapfile = false
    vim.bo[float_buf].filetype = "text"

    vim.api.nvim_buf_set_lines(
        float_buf,
        0,
        -1,
        false,
        lines
    )

    vim.bo[float_buf].modifiable = false

    -- Calculate dimensions.
    local max_line_width = 0

    for _, line in ipairs(lines) do
        max_line_width = math.max(
            max_line_width,
            vim.fn.strdisplaywidth(line)
        )
    end

    local max_width = math.max(1, vim.o.columns - 2)
    local max_height = math.max(1, vim.o.lines - 2)

    local width = math.min(
        math.max(20, max_line_width + 4),
        max_width
    )

    local height = math.min(#lines, max_height)

    local win = vim.api.nvim_open_win(float_buf, true, {
        relative = "editor",
        width = width,
        height = height,
        row = math.max(
            0,
            math.floor((vim.o.lines - height) / 2)
        ),
        col = math.max(
            0,
            math.floor((vim.o.columns - width) / 2)
        ),
        style = "minimal",
        border = "rounded",
    })

    vim.wo[win].wrap = false
    vim.wo[win].cursorline = true
    vim.wo[win].number = false
    vim.wo[win].relativenumber = false
    vim.wo[win].signcolumn = "no"
    vim.wo[win].foldcolumn = "0"

    local function close()
        if vim.api.nvim_win_is_valid(win) then
            vim.api.nvim_win_close(win, true)
        end
    end

    vim.keymap.set("n", "q", close, {
        buffer = float_buf,
        silent = true,
    })

    vim.keymap.set("n", "<Esc>", close, {
        buffer = float_buf,
        silent = true,
    })
end

-- ---------------------------------------------------------
-- User command
-- ---------------------------------------------------------

pcall(vim.api.nvim_del_user_command, "AbbrList")

vim.api.nvim_create_user_command(
    "AbbrList",
    show_abbreviations,
    {
        desc = "Show abbreviations for the current buffer",
    }
)

return M
