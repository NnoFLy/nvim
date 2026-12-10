local function date(format)
    return function()
        return os.date(format or "%Y-%m-%d")
    end
end

require("abbr").add("*", {
    ["teh"] = "the ",

    [";date"]       = date("%Y-%m-%d"),
    [";date-eu"]    = date("%d.%m.%Y"),
    [";date-us"]    = date("%m/%d/%Y"),
    [";date-short"] = date("%d/%m/%y"),
    [";date-long"]  = date("%A, %d %B %Y"),
    [";date-iso"]   = date("%Y%m%d"),

    -- Time
    [";time"]       = date("%H:%M"),
    [";time-sec"]   = date("%H:%M:%S"),
    [";time-12"]    = date("%I:%M %p"),

    -- Combined
    [";dt"] = date("%Y-%m-%d %H:%M"),
    [";ts"] = date("%Y%m%d-%H%M%S"),

    [";file"] = function() return vim.fn.expand("%:t") end,
    [";f"] = function() return vim.fn.expand("%:t") end,

    [";path"] = function() return vim.fn.expand("%:p") end,
    [";p"] = function() return vim.fn.expand("%:p") end,

    [";uuid"] = function()
        return vim.fn.system("uuidgen"):gsub("%s+$", "")
    end,

    [";rnd"] = function()
        return tostring(math.random(1000, 9999))
    end,
})

require("abbr").add("markdown", {
    ["`"] = "```<CR>```<up>",
})

vim.keymap.set("n", "<leader>A", "<cmd>AbbrList<cr>")
