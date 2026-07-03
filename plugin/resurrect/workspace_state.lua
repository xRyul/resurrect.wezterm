local wezterm = require("wezterm") --[[@as Wezterm]] --- this type cast invokes the LSP module for Wezterm
local window_state_mod = require("resurrect.window_state")

local pub = {}

local function pane_tree_has_payload(pane_tree)
    if type(pane_tree) ~= "table" then
        return false
    end

    if pane_tree.cwd or pane_tree.domain or pane_tree.text or pane_tree.restore or pane_tree.process or pane_tree.tty then
        return true
    end

    return pane_tree_has_payload(pane_tree.right) or pane_tree_has_payload(pane_tree.bottom)
end

local function is_restorable_window_state(window_state)
    if type(window_state) ~= "table" or type(window_state.tabs) ~= "table" or #window_state.tabs == 0 then
        return false
    end

    for _, tab_state in ipairs(window_state.tabs) do
        if pane_tree_has_payload(tab_state.pane_tree) then
            return true
        end
    end

    return false
end

local function restorable_window_states(workspace_state)
    local window_states = {}
    for _, window_state in ipairs(workspace_state.window_states or {}) do
        if is_restorable_window_state(window_state) then
            table.insert(window_states, window_state)
        end
    end
    return window_states
end

---restore workspace state
---@param workspace_state workspace_state
---@param opts? restore_opts
function pub.restore_workspace(workspace_state, opts)
	if workspace_state == nil then
		return
	end

	wezterm.emit("resurrect.workspace_state.restore_workspace.start")
	if opts == nil then
		opts = {}
	end

    local window_states = restorable_window_states(workspace_state)
    if #window_states == 0 then
        wezterm.emit("resurrect.workspace_state.restore_workspace.finished")
        return
    end

	for i, window_state in ipairs(window_states) do
		if i == 1 and opts.window then
			-- inner size is in pixels
			if opts.resize_window == true or opts.resize_window == nil then
				opts.window:gui_window():set_inner_size(window_state.size.pixel_width, window_state.size.pixel_height)
			end
			if not opts.close_open_tabs then
				opts.tab = opts.window:active_tab()
				if not opts.close_open_panes then
					opts.pane = opts.window:active_pane()
				end
			end
		else
			local spawn_window_args = {
				width = window_state.size.cols,
				height = window_state.size.rows,
				cwd = window_state.tabs[1].pane_tree.cwd,
			}
			if opts.spawn_in_workspace then
				spawn_window_args.workspace = workspace_state.workspace
			end
			opts.tab, opts.pane, opts.window = wezterm.mux.spawn_window(spawn_window_args)
		end

		window_state_mod.restore_window(opts.window, window_state, opts)
	end
	wezterm.emit("resurrect.workspace_state.restore_workspace.finished")
end

---Returns the state of the current workspace
---@return workspace_state
function pub.get_workspace_state()
	local workspace_state = {
		workspace = wezterm.mux.get_active_workspace(),
		window_states = {},
	}
	for _, mux_win in ipairs(wezterm.mux.all_windows()) do
		if mux_win:get_workspace() == workspace_state.workspace then
			local window_state = window_state_mod.get_window_state(mux_win)
			if is_restorable_window_state(window_state) then
				table.insert(workspace_state.window_states, window_state)
			end
		end
	end
	return workspace_state
end

return pub
