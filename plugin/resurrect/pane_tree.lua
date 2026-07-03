local wezterm = require("wezterm") --[[@as Wezterm]] --- this type cast invokes the LSP module for Wezterm
local utils = require("resurrect.utils")
local file_io = require("resurrect.file_io")

---@class pane_tree_module
---@field max_nlines integer
local pub = {}
pub.max_nlines = 3500

---@alias Pane any
---@alias PaneInformation {left: integer, top: integer, height: integer, width: integer}
---@alias pane_tree {left: integer, top: integer, height: integer, width: integer, bottom: pane_tree?, right: pane_tree?, text: string, cwd: string, domain?: string, process?: local_process_info?, pane: Pane?, is_active: boolean, is_zoomed: boolean, alt_screen_active: boolean, tty?: string, restore?: restore_metadata}
---@alias local_process_info {name: string, argv: string[], cwd: string, executable: string}
---@alias restore_metadata {type: "pi-jump"|"shell-command", command: string, sessionId?: string, leafId?: string, source?: string}

local function home_dir()
    return os.getenv("HOME") or ""
end

local function path_join(...)
    return table.concat({ ... }, utils.separator)
end

local function sanitize_registry_key(value)
    if not value or value == "" then
        return "unknown"
    end

    local key = value:gsub("^/dev/", "")
    key = key:gsub("[^%w%._%-]+", "_"):gsub("^_+", ""):gsub("_+$", "")
    if key == "" then
        return "unknown"
    end
    return key
end

local function load_json_quietly(path)
    local ok, json = pcall(file_io.load_json, path)
    if not ok then
        return nil
    end
    return json
end

local function process_is_alive(pid)
    if type(pid) ~= "number" then
        return false
    end

    local ok, exit_type, code = os.execute("kill -0 " .. tostring(pid) .. " >/dev/null 2>&1")
    return ok == true or ok == 0 or code == 0 or (exit_type == "exit" and ok == true)
end

local function registry_matches_live_tty(registry, tty)
    if type(registry) ~= "table" then
        return false
    end

    if type(registry.tty) == "string" and registry.tty ~= tty then
        return false
    end

    return process_is_alive(registry.pid)
end

local function strip_terminal_escapes(text)
    if type(text) ~= "string" or text == "" then
        return ""
    end

    local cleaned = text
    cleaned = cleaned:gsub("\27%][^\7]*\7", "")
    cleaned = cleaned:gsub("\27%][^\27]*\27\\", "")
    cleaned = cleaned:gsub("\27%[[%d;:%?]*[ -/]*[@-~]", "")
    cleaned = cleaned:gsub("\27%([A-Za-z0-9]", "")
    cleaned = cleaned:gsub("\27[@-~]", "")
    return cleaned
end

function pub.pi_restore_metadata_from_text(text)
    local cleaned = strip_terminal_escapes(text)
    local session_id = nil
    local leaf_id = nil

    for matched_session_id, matched_leaf_id in cleaned:gmatch(
        "(%x%x%x%x%x%x%x%x%-%x%x%x%x%-%x%x%x%x%-%x%x%x%x%-%x%x%x%x%x%x%x%x%x%x%x%x):(%x%x%x%x%x%x%x%x)"
    ) do
        session_id = matched_session_id
        leaf_id = matched_leaf_id
    end

    if not session_id or not leaf_id then
        return nil
    end

    local jump_target = session_id .. ":" .. leaf_id
    return {
        type = "pi-jump",
        command = "pi --jump " .. jump_target,
        sessionId = session_id,
        leafId = leaf_id,
        source = "pi-footer-text",
    }
end

local function get_pane_tty_name(pane)
    if not pane or not pane.get_tty_name then
        return nil
    end

    local ok, tty = pcall(function()
        return pane:get_tty_name()
    end)
    if not ok or not tty or tty == "" then
        return nil
    end
    return tty
end

local function pi_registry_path_for_tty(tty)
    return path_join(
        home_dir(),
        ".pi",
        "agent",
        "logs",
        "pi-jump-tree",
        "runtime",
        "by-tty",
        sanitize_registry_key(tty) .. ".json"
    )
end

local function shell_command_path_for_tty(tty)
    return path_join(
        home_dir(),
        ".config",
        "terminal-session",
        "commands",
        "by-tty",
        sanitize_registry_key(tty) .. ".json"
    )
end

local function pi_restore_metadata(tty)
    local registry = load_json_quietly(pi_registry_path_for_tty(tty))
    if not registry_matches_live_tty(registry, tty) then
        return nil
    end
    if not registry or type(registry.jumpCommand) ~= "string" or registry.jumpCommand == "" then
        return nil
    end

    return {
        type = "pi-jump",
        command = registry.jumpCommand,
        sessionId = registry.sessionId,
        leafId = registry.leafId,
        source = "pi-jump-tree",
    }
end

local function shell_restore_metadata(tty)
    local command_state = load_json_quietly(shell_command_path_for_tty(tty))
    if not command_state or command_state.active ~= true then
        return nil
    end
    if type(command_state.command) ~= "string" or command_state.command == "" then
        return nil
    end

    return {
        type = "shell-command",
        command = command_state.command,
        source = "terminal-session",
    }
end

local function restore_metadata_for_tty(tty)
    return pi_restore_metadata(tty) or shell_restore_metadata(tty)
end

---compare function returns true if a is more left than b
---@param a PaneInformation
---@param b PaneInformation
---@return boolean
local function compare_pane_by_coord(a, b)
	if a.left == b.left then
		return a.top < b.top
	else
		return a.left < b.left
	end
end

---@param root PaneInformation
---@param pane PaneInformation
---@return boolean
local function is_right(root, pane)
	if root.left + root.width < pane.left then
		return true
	end
	return false
end

---@param root PaneInformation
---@param pane PaneInformation
---@return boolean
local function is_bottom(root, pane)
	if root.top + root.height < pane.top then
		return true
	end
	return false
end

---@param root pane_tree
---@param panes PaneInformation
---@return pane_tree | nil
local function pop_connected_bottom(root, panes)
	for i, pane in ipairs(panes) do
		if root.left == pane.left and root.top + root.height + 1 == pane.top then
			table.remove(panes, i)
			return pane
		end
	end
end

---@param root pane_tree
---@param panes PaneInformation
---@return pane_tree | nil
local function pop_connected_right(root, panes)
	for i, pane in ipairs(panes) do
		if root.top == pane.top and root.left + root.width + 1 == pane.left then
			table.remove(panes, i)
			return pane
		end
	end
end

---@param root pane_tree | nil
---@param panes PaneInformation[]
---@return pane_tree | nil
local function insert_panes(root, panes)
	if root == nil then
		return nil
	end

	local domain = root.pane:get_domain_name()
	if not wezterm.mux.get_domain(domain):is_spawnable() then
		wezterm.log_warn("Domain " .. domain .. " is not spawnable")
		wezterm.emit("resurrect.error", "Domain " .. domain .. " is not spawnable")
	else
		root.domain = domain

		if not root.pane:get_current_working_dir() then
			root.cwd = ""
		else
			root.cwd = root.pane:get_current_working_dir().file_path
			if utils.is_windows then
				root.cwd = root.cwd:gsub("^/([a-zA-Z]):", "%1:")
			end
		end

		local tty = get_pane_tty_name(root.pane)
		if tty then
			root.tty = tty
			root.restore = restore_metadata_for_tty(tty)
		end

		if domain == "local" then
			-- pane:inject_output() is unavailable for non-local domains,
			-- only saving local scrollback because it would slow down the process
			-- See: https://github.com/MLFlexer/resurrect.wezterm/issues/41
			root.alt_screen_active = root.pane:is_alt_screen_active()
			if root.alt_screen_active then
				local process_info = root.pane:get_foreground_process_info()
				process_info.children = nil
				process_info.pid = nil
				process_info.ppid = nil
				root.process = process_info
			else
				local nlines = root.pane:get_dimensions().scrollback_rows
				if nlines > pub.max_nlines then
					nlines = pub.max_nlines
				end
				root.text = root.pane:get_lines_as_escapes(nlines)
				local text_pi_restore = pub.pi_restore_metadata_from_text(root.text)
				if text_pi_restore and not root.restore then
					root.restore = text_pi_restore
				end
			end
		end
	end

	root.pane = nil

	if #panes == 0 then
		return root
	end

	local right, bottom = {}, {}
	for _, pane in ipairs(panes) do
		if is_right(root, pane) then
			table.insert(right, pane)
		end
		if is_bottom(root, pane) then
			table.insert(bottom, pane)
		end
	end

	if #right > 0 then
		local right_child = pop_connected_right(root, right)
		root.right = insert_panes(right_child, right)
	end

	if #bottom > 0 then
		local bottom_child = pop_connected_bottom(root, bottom)
		root.bottom = insert_panes(bottom_child, bottom)
	end

	return root
end

---Create a pane tree from a list of PaneInformation
---@param panes PaneInformation
---@return pane_tree | nil
function pub.create_pane_tree(panes)
	table.sort(panes, compare_pane_by_coord)
	local root = table.remove(panes, 1)
	return insert_panes(root, panes)
end

---maps over the pane tree
---@param pane_tree pane_tree
---@param f fun(pane_tree: pane_tree): pane_tree
---@return nil
function pub.map(pane_tree, f)
	if pane_tree == nil then
		return nil
	end

	pane_tree = f(pane_tree)
	if pane_tree.right then
		pub.map(pane_tree.right, f)
	end
	if pane_tree.bottom then
		pub.map(pane_tree.bottom, f)
	end

	return pane_tree
end

function pub.fold(pane_tree, acc, f)
	if pane_tree == nil then
		return acc
	end

	acc = f(acc, pane_tree)
	if pane_tree.right then
		acc = pub.fold(pane_tree.right, acc, f)
	end
	if pane_tree.bottom then
		acc = pub.fold(pane_tree.bottom, acc, f)
	end

	return acc
end

return pub
