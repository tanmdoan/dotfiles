local function prefix(key, action, args)
  rex.bind("ctrl+a>" .. key, action, args)
end

local lastChange = {}

local function remember(run)
  return function(ctx)
    if run() ~= false and ctx.client_id then
      lastChange[ctx.client_id] = run
    end
  end
end

local function repeatable(key, name, title, action, args)
  rex.action({
    name = name,
    title = title,
    category = "Repeatable Changes",
    repeats = action == "pane.resize",
    run = remember(function()
      rex.client.queue(action, args)
    end),
  })
  prefix(key, name)
end

rex.action({
  name = "repeat_last_change",
  title = "Repeat Last Change",
  run = function(ctx)
    local run = lastChange[ctx.client_id]
    if run then run() end
  end,
})
rex.bind("ctrl+.", "repeat_last_change")

prefix("a", "pane.send_key", { key = "ctrl+a" })
prefix("ctrl+l", "pane.send_key", { key = "ctrl+l" })
prefix("r", "client.config.reload")
prefix("shift+/", "client.key_hints.show")
prefix("s", "session.switch")
local rexessions = loadfile(os.getenv("HOME") .. "/.local/share/rexessions/init.lua")
if rexessions then
  rexessions().setup({ key = "ctrl+a>o" })
else
  prefix("o", "session.switch")
end
prefix("p", "client.palette.toggle")
repeatable("c", "new_tab", "New Tab", "client.tab.new")
prefix("n", "client.tab.next")
prefix("t>h", "client.tab.previous")
prefix("t>j", "client.tab.next")
prefix("t>k", "client.tab.previous")
prefix("t>l", "client.tab.next")
prefix(",", "client.tab.rename")
prefix("shift+,", "pane.rename")
prefix("w", "client.tab.move_to_new_window")
prefix("shift+4", "session.rename")
prefix("`", "client.tab.goto", { index = 1 })
for i = 1, 9 do
  prefix(tostring(i), "client.tab.goto", { index = i })
end

local function previousTab()
  local view = assert(rex.session.view({}))
  assert(rex.call("focus_history.reverse", { session_id = view.session_id, not_window_id = view.active_window_id }))
  return true
end

prefix("ctrl+a", previousTab)
prefix("ctrl+z", previousTab)
repeatable("shift+\\", "split_right", "Split Right", "pane.split", { direction = "right" })
repeatable("-", "split_down", "Split Down", "pane.split", { direction = "down" })
prefix("x", "pane.close")
prefix("shift+1", "pane.move_to_new_tab")
prefix("f", "pane.float")
repeatable("shift+f", "new_floating_pane", "New Floating Pane", "pane.new_floating")
prefix("m", "pane.minimize_floating")
prefix("shift+m", "pane.minimize_all_floating")
prefix("z", "pane.zoom")
prefix("up", "pane.zoom")
prefix("down", "pane.zoom")

local function focusedPair(node, focused)
  local split = node and node.split
  if not split then return end
  local before, after = split.before.block_id, split.after.block_id
  if before and after and (before == focused or after == focused) then return split end
  return focusedPair(split.before, focused) or focusedPair(split.after, focused)
end

rex.action({
  name = "toggle_split_orientation",
  title = "Toggle Split Orientation",
  run = remember(function()
    local view = assert(rex.session.view({}))
    for _, window in ipairs(view.windows) do
      if window.window_id == view.active_window_id then
        for _, layer in ipairs(window.layers) do
          local split = focusedPair(layer.layout, window.focused_block_id)
          if split then
            assert(rex.session.move_block({
              block_id = split.after.block_id,
              anchor_block_id = split.before.block_id,
              direction = split.direction == "horizontal" and "vertical" or "horizontal",
              ratio = split.ratio,
            }))
            return
          end
        end
      end
    end
    return false
  end),
})
prefix("space", "toggle_split_orientation")

local function inVim()
  local process = rex.block.call("com.superlogical.terminal", "process", {})
  local name = process and process.foreground and process.foreground.name or ""
  name = name:lower():gsub("diff$", "")
  return name:match("^g?n?vim?x?$") or name:match("^g?view$")
end

for key, direction in pairs({ h = "left", j = "down", k = "up", l = "right" }) do
  prefix(key, "pane.focus", { direction = direction })
  repeatable("shift+" .. key, "resize_" .. direction, "Resize " .. direction, "pane.resize", {
    direction = direction,
    amount = 10,
  })
  rex.bind("ctrl+" .. key, function()
    if inVim() then return false end
    assert(rex.session.focus_direction({ direction = direction, wrap = true }))
    return true
  end)
end

rex.bind("ctrl+\\", function()
  if inVim() then return false end
  local view = assert(rex.session.view({}))
  assert(rex.call("focus_history.reverse", { session_id = view.session_id, window_id = view.active_window_id }))
  return true
end)

prefix("[", "pane.copy_mode.enter")
prefix("]", "pane.paste")
prefix("ctrl+c", "pane.copy")
prefix("ctrl+v", "pane.paste")
rex.action({
  name = "search_backwards",
  title = "Search Scrollback Backwards",
  run = function()
    rex.client.queue("pane.copy_mode.enter")
    rex.client.queue("pane.copy_mode.search", { direction = "backward" })
  end,
})
prefix("e", "search_backwards")

-- These are persistent Mac client preferences, not server-side rex.set options.
rex.action({
  name = "dotfiles_appearance",
  title = "Apply Dotfiles Appearance",
  run = function()
    rex.client.queue("client.setting.interface.toolbar.layout", { value = "left" })
    rex.client.queue("client.setting.terminal.typography.font", { value = "Hack Nerd Font Mono" })
    rex.client.queue("client.setting.terminal.typography.size", { value = 12 })
    rex.client.queue("client.setting.terminal.cursor.style", { value = "block" })
    rex.client.queue("client.setting.terminal.cursor.blink", { value = "normal" })
    rex.client.queue("client.setting.terminal.keyboard.option", { value = "sends_alt" })
  end,
})
prefix("shift+a", "dotfiles_appearance")
