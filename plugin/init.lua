local wezterm = require("wezterm") --[[@as Wezterm]] --- this type cast invokes the LSP module for Wezterm

local pub = {}

--- checks if the user is on windows
local is_windows = wezterm.target_triple == "x86_64-pc-windows-msvc"
local separator = is_windows and "\\" or "/"
local plugin_path = wezterm.GLOBAL.resurrect_local_plugin_dir or os.getenv("WEZTERM_RESURRECT_PLUGIN_DIR")
if plugin_path then
    package.path = table.concat({
        plugin_path .. separator .. "plugin" .. separator .. "?.lua",
        plugin_path .. separator .. "plugin" .. separator .. "?" .. separator .. "init.lua",
        package.path,
    }, ";")
end

local function init()
	if not plugin_path then
		error("Could not determine resurrect.wezterm plugin path")
	end

	require("resurrect.state_manager").change_state_save_dir(plugin_path .. separator .. "state" .. separator)

	-- Export submodules
	pub.workspace_state = require("resurrect.workspace_state")
	pub.window_state = require("resurrect.window_state")
	pub.tab_state = require("resurrect.tab_state")
	pub.fuzzy_loader = require("resurrect.fuzzy_loader")
	pub.state_manager = require("resurrect.state_manager")
end

init()

return pub
