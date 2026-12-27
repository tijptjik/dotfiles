local helpers = {}
local zen_extensions_subscription
local zen_extension_title_subscription
local staged_zen_windows = {}
local zen_workspace_snapshot_timer
local zen_workspace_restore_pending = false
local voxtype_media_timer

local function command_output(command)
    local process = io.popen(command .. " 2>/dev/null")
    if process == nil then
        return ""
    end

    local output = process:read("*a")
    process:close()
    return output
end

-- Return the original shortcut to Kitty instead of consuming terminal paste.
function helpers.telegram_clipboard_shortcut()
    local window = hl.get_active_window()
    if window == nil
        or (window.class or ""):lower():find("kitty", 1, true)
        or (window.initial_class or ""):lower():find("kitty", 1, true) then
        return { pass_event = true }
    end
    return hl.dispatch(hl.dsp.exec_cmd("$HOME/.local/bin/notjikctl telegram save-clipboard"))
end

local function is_idle(voxtype_status)
    return voxtype_status:match("^idle%s*$") ~= nil
end

local function file_exists(path)
    local file = io.open(path, "r")
    if file == nil then
        return false
    end

    file:close()
    return true
end

-- Toggle a named special workspace on DP-1 without leaving the focused window
-- on another monitor.
function helpers.toggle_special_workspace(name)
    local target_monitor = "DP-1"
    local special_workspace = name or "chat"
    local active_window = hl.get_active_window()
    local focused_monitor = hl.get_active_monitor()

    if focused_monitor ~= nil and focused_monitor.name == target_monitor then
        hl.dispatch(hl.dsp.workspace.toggle_special(special_workspace))
        return
    end

    hl.config({ cursor = { no_warps = true } })
    hl.dispatch(hl.dsp.focus({ monitor = target_monitor }))
    hl.dispatch(hl.dsp.workspace.toggle_special(special_workspace))
    if active_window ~= nil then
        hl.dispatch(hl.dsp.focus({ window = active_window }))
    end
    hl.config({ cursor = { no_warps = false } })
end

-- Toggle the active window's floating state. Zen and kitty windows receive the
-- same monitor-relative size and centering treatment as the previous helper.
function helpers.toggle_float()
    local active_window = hl.get_active_window()
    if active_window == nil then
        return
    end

    if active_window.floating then
        hl.dispatch(hl.dsp.window.float({ action = "unset", window = active_window }))
        return
    end

    local is_sized_window = active_window.class:match("zen") ~= nil or active_window.class:match("kitty") ~= nil
    hl.dispatch(hl.dsp.window.float({ action = "set", window = active_window }))

    if not is_sized_window or active_window.monitor == nil then
        return
    end

    local window_height = math.floor(active_window.monitor.height / 1.33)
    local window_width = math.floor(window_height * 1.66)
    hl.dispatch(hl.dsp.window.resize({ x = window_width, y = window_height, relative = false, window = active_window }))
    hl.dispatch(hl.dsp.window.center({ window = active_window }))
end

-- Tile up to six HYPE.HK Zen Browser windows on the active workspace. These
-- values intentionally retain the fixed desktop canvas from the original helper.
function helpers.layout_zen_hypehk_mobile()
    local window_width = 500
    local window_height = 889
    local spacing = 24
    local max_windows = 6
    local screen_width = 3440
    local screen_height = 1440
    local screen_x = 0
    local screen_y = 0
    local title = "HYPE.HK — Zen Browser"
    local workspace = hl.get_active_workspace()

    if workspace == nil then
        return
    end

    local windows = {}
    for _, window in ipairs(hl.get_workspace_windows(workspace)) do
        if window.title == title then
            windows[#windows + 1] = window
        end
    end

    local window_count = math.min(#windows, max_windows)
    local total_width = window_count * window_width + (window_count - 1) * spacing
    local start_x = screen_x + math.floor((screen_width - total_width) / 2)
    local start_y = screen_y + math.floor((screen_height - window_height) / 2)

    for index = 1, window_count do
        local window = windows[index]
        local x = start_x + (index - 1) * (window_width + spacing)

        hl.dispatch(hl.dsp.window.float({ action = "set", window = window }))
        hl.dispatch(hl.dsp.window.resize({ x = window_width, y = window_height, relative = false, window = window }))
        hl.dispatch(hl.dsp.window.move({ x = x, y = start_y, relative = false, window = window }))
    end
end

-- Pause media while Voxtype records, then resume it when recording completes.
function helpers.toggle_voxtype()
    local voxtype = os.getenv("HOME") .. "/.local/bin/voxtype"
    local toggle = voxtype .. " record toggle"
    local pause_flag = "/tmp/voxtype_music_paused"
    local function player_command(player, action)
        local quoted = "'" .. player:gsub("'", "'\\''") .. "'"
        return "playerctl --player=" .. quoted .. " " .. action
    end
    local function resume_media()
        if voxtype_media_timer ~= nil then
            voxtype_media_timer:set_enabled(false)
            voxtype_media_timer = nil
        end
        local flag = io.open(pause_flag, "r")
        if flag ~= nil then
            for player in flag:lines() do
                if player ~= "" then
                    os.execute(player_command(player, "play"))
                end
            end
            flag:close()
            os.remove(pause_flag)
        end
    end
    local status = command_output(voxtype .. " status")

    if status == "" then
        os.execute(toggle)
        return
    end

    if not is_idle(status) then
        os.execute(toggle)
        resume_media()
        return
    end

    -- Save exact MPRIS instance names; an unrelated paused player can be first.
    local paused_players = {}
    for player in command_output("playerctl --list-all"):gmatch("[^\r\n]+") do
        if command_output(player_command(player, "status")):match("^Playing") ~= nil then
            -- Hyprland can reap the child before os.execute gets its exit status.
            -- Let the shell confirm success through stdout instead.
            if command_output(player_command(player, "pause") .. " >/dev/null 2>&1 && printf paused") == "paused" then
                table.insert(paused_players, player)
            end
        end
    end
    if #paused_players > 0 then
        local flag = io.open(pause_flag, "w")
        if flag ~= nil then
            flag:write(table.concat(paused_players, "\n"), "\n")
            flag:close()
        end
    end

    os.execute(toggle)

    if not file_exists(pause_flag) then
        return
    end

    local polls = 0
    local recording_started = false
    local timer
    timer = hl.timer(function()
        local timer_status = command_output(voxtype .. " status")

        if not recording_started then
            polls = polls + 1
            if not is_idle(timer_status) or polls >= 50 then
                recording_started = true
                timer:set_timeout(200)
            end
            return
        end

        if is_idle(timer_status) then
            resume_media()
        end
    end, { timeout = 100, type = "repeat" })
    voxtype_media_timer = timer
end

-- Only float Zen's known extension popups. Regular browser windows must stay in
-- their original workspace so Hyprland can tile them as soon as they map.
function helpers.start_zen_extensions()
    if zen_extensions_subscription ~= nil then
        zen_extensions_subscription:remove()
    end
    if zen_extension_title_subscription ~= nil then
        zen_extension_title_subscription:remove()
    end

    local extensions = {
        { title = "(Bitwarden Password Manager) - Bitwarden", width = 800, height = 800 },
        { title = "(Authenticator) - Authenticator", width = 335, height = 525 },
    }

    local function float_extension(window)
        if window == nil or window.title == nil or window.class ~= "zen" then
            return false
        end

        for _, extension in ipairs(extensions) do
            if window.title:find(extension.title, 1, true) ~= nil then
                local monitor = window.monitor

                if monitor == nil then
                    return true
                end

                hl.dispatch(hl.dsp.window.float({ action = "set", window = window }))
                hl.dispatch(hl.dsp.window.resize({ x = extension.width, y = extension.height, relative = false, window = window }))
                -- Let Hyprland center the window in its own coordinate space.
                -- The monitor geometry exposed by hyprload can be physical
                -- pixels on scaled displays (such as li's scale-2 panel), while
                -- window move coordinates are logical pixels.
                hl.dispatch(hl.dsp.window.center({ window = window }))
                return true
            end
        end

        return false
    end

    zen_extension_title_subscription = hl.on("window.title", function(window)
        float_extension(window)
    end)

    for _, window in ipairs(hl.get_windows()) do
        float_extension(window)
    end

    return zen_extension_title_subscription
end

-- Persist Zen windows' workspaces during a session and use that snapshot to
-- place the browser windows that Zen restores after the next Hyprland start.
-- Application state (tabs, profiles, etc.) remains Zen's responsibility; this
-- only restores the Hyprland workspace assignment.
function helpers.start_zen_workspace_restore()
    local state_home = os.getenv("XDG_STATE_HOME") or (os.getenv("HOME") .. "/.local/state")
    local state_directory = state_home .. "/hypr"
    local state_path = state_directory .. "/zen-workspaces.lua"
    local state_tmp_path = state_path .. ".tmp"
    local extension_titles = {
        "(Bitwarden Password Manager) - Bitwarden",
        "(Authenticator) - Authenticator",
    }

    local function is_extension(window)
        if window == nil or window.title == nil then
            return false
        end

        for _, title in ipairs(extension_titles) do
            if window.title:find(title, 1, true) ~= nil then
                return true
            end
        end

        return false
    end

    local function is_zen_window(window)
        return window ~= nil and window.class == "zen" and not is_extension(window)
    end

    local function load_snapshot()
        local chunk = loadfile(state_path)
        if chunk == nil then
            return {}
        end

        local ok, snapshot = pcall(chunk)
        if not ok or type(snapshot) ~= "table" then
            return {}
        end

        local windows = {}
        for _, window in ipairs(snapshot) do
            if type(window) == "table" and type(window.workspace) == "string" then
                windows[#windows + 1] = window
            end
        end
        return windows
    end

    local function save_snapshot()
        local windows = {}
        for _, window in ipairs(hl.get_windows()) do
            if is_zen_window(window) and window.workspace ~= nil and window.workspace.name ~= nil then
                windows[#windows + 1] = {
                    title = window.title or "",
                    workspace = window.workspace.name,
                }
            end
        end

        local contents = { "return {\n" }
        for _, window in ipairs(windows) do
            contents[#contents + 1] = string.format(
                "  { title = %q, workspace = %q },\n",
                window.title,
                window.workspace
            )
        end
        contents[#contents + 1] = "}\n"

        os.execute("mkdir -p -- " .. string.format("%q", state_directory))
        local file = io.open(state_tmp_path, "w")
        if file == nil then
            return
        end

        file:write(table.concat(contents))
        file:close()
        os.rename(state_tmp_path, state_path)
    end

    local existing_zen_window = false
    for _, window in ipairs(hl.get_windows()) do
        if is_zen_window(window) then
            existing_zen_window = true
            break
        end
    end

    local remaining = load_snapshot()
    -- A config reload while Zen is already running must re-baseline the
    -- current layout, not try to replay an old snapshot into live windows.
    local restoring = #remaining > 0 and not existing_zen_window
    zen_workspace_restore_pending = restoring
    local assigned = {}

    local function restore_window(window)
        if not is_zen_window(window) or window.address == nil or assigned[window.address] or #remaining == 0 then
            return false
        end

        -- Prefer an exact previous title so a different browser-window
        -- creation order does not scramble the restored workspaces.
        local index = 1
        for candidate, saved in ipairs(remaining) do
            if saved.title == window.title then
                index = candidate
                break
            end
        end

        local saved = table.remove(remaining, index)
        assigned[window.address] = true
        local staged = staged_zen_windows[window.address]

        -- This callback is registered before the staging callback. Mark the
        -- handoff so that callback only cleans up the staging record instead
        -- of bouncing the window through its original workspace.
        if staged ~= nil then
            staged.restored = true
            if staged.timer ~= nil then
                staged.timer:set_enabled(false)
            end
        end

        -- Apply the tiled state before the workspace transfer: Hyprland then
        -- maps the window directly into the destination layout.
        hl.dispatch(hl.dsp.window.float({ action = "unset", window = window }))
        hl.dispatch(hl.dsp.window.move({ workspace = saved.workspace, follow = false, window = window }))
        restoring = #remaining > 0
        zen_workspace_restore_pending = restoring
        return true
    end

    if restoring then
        hl.on("window.title", function(window)
            if not is_zen_window(window) or window.title == nil or window.title == "" or window.title == "Zen Browser" then
                return
            end

            restore_window(window)
        end)

        hl.on("window.open_early", function(window)
            if window == nil or window.class ~= "zen" or window.address == nil then
                return
            end

            -- Restored blank/new-tab windows commonly retain Zen's generic
            -- title.  Give extension popups time to identify themselves, then
            -- assign any still-generic browser window in its creation order.
            hl.timer(function()
                restore_window(window)
            end, { timeout = 3000, type = "oneshot" })
        end)
    end

    -- Do not overwrite a prior snapshot until every expected Zen window has
    -- returned. If Zen fails to restore a window, the last good snapshot is
    -- preserved for the next launch instead of being silently lost.
    if zen_workspace_snapshot_timer ~= nil then
        zen_workspace_snapshot_timer:set_enabled(false)
    end

    zen_workspace_snapshot_timer = hl.timer(function()
        if not restoring then
            save_snapshot()
        end
    end, { timeout = 1000, type = "repeat" })
end

-- Detached cards stay above ordinary windows on their own workspace. Raising
-- their stacking order must not steal focus or pin them across workspaces.
local detached_card_subscriptions = {}
local detached_card_raise_timer

function helpers.start_detached_cards()
    if #detached_card_subscriptions > 0 then return end

    local function is_card(window)
        local title = window.initial_title or ""
        return window.mapped and window.floating
            and (title:match("^bartjik%-detached:") or title:match("^notjik%-detached:"))
    end

    local function raise_cards()
        local active = hl.get_active_window()
        for _, window in ipairs(hl.get_windows()) do
            if is_card(window) and (not active or window.address ~= active.address) then
                hl.dispatch(hl.dsp.window.alter_zorder({ mode = "top", window = window }))
            end
        end
        -- Preserve the interacted card above other detached cards.
        if active and is_card(active) then
            hl.dispatch(hl.dsp.window.alter_zorder({ mode = "top", window = active }))
        end
    end

    local function schedule_raise()
        if detached_card_raise_timer then detached_card_raise_timer:set_enabled(false) end
        -- Run after the compositor finishes raising the newly focused window.
        detached_card_raise_timer = hl.timer(raise_cards, { timeout = 1, type = "oneshot" })
    end

    for _, event in ipairs({ "window.active", "window.open" }) do
        table.insert(detached_card_subscriptions, hl.on(event, schedule_raise))
    end
    schedule_raise()
end

-- Layer panels are not native windows: let their own Super-drag handler see
-- the press instead of starting a move on the window beneath the layer.
function helpers.panel_under_pointer()
    local runtime, cursor = os.getenv("XDG_RUNTIME_DIR"), hl.get_cursor_pos()
    if not runtime or not cursor then return false end
    for _, layer in ipairs(hl.get_layers({ namespace = "bartjik-panel-shell" })) do
        if layer.mapped and layer.pid then
            local file = io.open(runtime .. "/bartjik-panel-" .. layer.pid .. ".rect", "r")
            if file then
                local x, y, width, height = file:read("*n", "*n", "*n", "*n")
                file:close()
                if x and y and width and height and width > 0 and height > 0 then
                    local px, py = cursor.x - x, cursor.y - y
                    local dx = math.max(12 - px, 0, px - (width - 12))
                    local dy = math.max(12 - py, 0, py - (height - 12))
                    if px >= 0 and py >= 0 and px < width and py < height
                        and dx * dx + dy * dy <= 144 then return true end
                end
            end
        end
    end
    return false
end

local native_drag_pending = false
function helpers.panel_aware_drag()
    -- Native drag asks Hyprland to call this binding again on release. Finish
    -- that same drag even if the pointer has since crossed an attached panel.
    if native_drag_pending then
        native_drag_pending = false
        return hl.dispatch(hl.dsp.window.drag())
    end
    if helpers.panel_under_pointer() then return { pass_event = true } end
    native_drag_pending = true
    return hl.dispatch(hl.dsp.window.drag())
end

return helpers
