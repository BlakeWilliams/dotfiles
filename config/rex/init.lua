-- Rex config
--
-- Layout of this file:
--   1. Helpers
--   2. macOS-native bindings (no prefix)
--   3. tmux-style bindings (prefix ctrl+s, migrated from ~/.tmux.conf)

------------------------------------------------------------------------------
-- 1. Helpers
------------------------------------------------------------------------------

-- Ask in the command palette before running a destructive action
local function confirm_action(name, title, question, action)
  rex.action{
    name  = name,
    title = title,
    run   = function(ctx, args)
      local answer = rex.ui.pick{
        title = question,
        items = {
          { id = "no", title = "No" },
          { id = "yes", title = "Yes" },
        },
      }
      if answer == "yes" then rex.client.queue(action) end
    end,
  }
end

------------------------------------------------------------------------------
-- 2. macOS-native bindings
------------------------------------------------------------------------------

-- Pane focus (cmd+k replaces the default session picker; macOS may keep cmd+h for Hide)
rex.bind("cmd+h", "pane.focus", { direction = "left" })
rex.bind("cmd+j", "pane.focus", { direction = "down" })
rex.bind("cmd+k", "pane.focus", { direction = "up" })
rex.bind("cmd+l", "pane.focus", { direction = "right" })

-- Splits
rex.bind("shift+cmd+h", "pane.split", { direction = "left" })
rex.bind("shift+cmd+j", "pane.split", { direction = "down" })
rex.bind("shift+cmd+k", "pane.split", { direction = "up" })
rex.bind("shift+cmd+l", "pane.split", { direction = "right" })

-- Zoom
rex.bind("shift+cmd+m", "pane.zoom")

-- Balance splits
rex.bind("cmd+b", "pane.balance")

-- Resize (takes ctrl+h/j/k/l away from terminal programs)
rex.bind("ctrl+h", "pane.resize", { amount = 2, direction = "left" })
rex.bind("ctrl+j", "pane.resize", { amount = 2, direction = "down" })
rex.bind("ctrl+k", "pane.resize", { amount = 2, direction = "up" })
rex.bind("ctrl+l", "pane.resize", { amount = 2, direction = "right" })

-- Sessions
rex.bind("cmd+s", "session.switch")

------------------------------------------------------------------------------
-- 3. tmux-style bindings (prefix ctrl+s, migrated from ~/.tmux.conf)
------------------------------------------------------------------------------

-- Pass the prefix through to programs that use it
rex.bind("ctrl+s>ctrl+s", "pane.send_key", { key = "ctrl+s" })

-- Pane focus
rex.bind("ctrl+s>h", "pane.focus", { direction = "left" })
rex.bind("ctrl+s>j", "pane.focus", { direction = "down" })
rex.bind("ctrl+s>k", "pane.focus", { direction = "up" })
rex.bind("ctrl+s>l", "pane.focus", { direction = "right" })
rex.bind("alt+h", "pane.focus", { direction = "left" })
rex.bind("alt+j", "pane.focus", { direction = "down" })
rex.bind("alt+k", "pane.focus", { direction = "up" })
rex.bind("alt+l", "pane.focus", { direction = "right" })

-- Repeat mode (tmux bind -r)
rex.mode("repeat", { exclusive = true })
rex.bind("ctrl+s>r", "client.mode.enter", { name = "repeat" })
rex.bind("repeat/enter", "client.mode.exit")
rex.bind("repeat/escape", "client.mode.exit")

-- Resize
rex.bind("ctrl+s>alt+h", "pane.resize", { amount = 2, direction = "left" })
rex.bind("repeat/alt+h", "pane.resize", { amount = 2, direction = "left" })
rex.bind("ctrl+s>alt+k", "pane.resize", { amount = 2, direction = "up" })
rex.bind("repeat/alt+k", "pane.resize", { amount = 2, direction = "up" })
rex.bind("ctrl+s>alt+j", "pane.resize", { amount = 2, direction = "down" })
rex.bind("repeat/alt+j", "pane.resize", { amount = 2, direction = "down" })
rex.bind("ctrl+s>alt+l", "pane.resize", { amount = 2, direction = "right" })
rex.bind("repeat/alt+l", "pane.resize", { amount = 2, direction = "right" })

-- Splits
rex.bind("ctrl+s>shift+5", "pane.split", { direction = "right" })
rex.bind("ctrl+s>shift+\\", "pane.split", { direction = "right" })
rex.bind("ctrl+s>shift+'", "pane.split", { direction = "down" })
rex.bind("ctrl+s>-", "pane.split", { direction = "down" })

-- Panes
rex.bind("ctrl+s>z", "pane.zoom")
rex.bind("ctrl+s>f", "pane.float")
rex.bind("ctrl+s>t", "pane.new_floating")
rex.bind("ctrl+s>space", "pane.balance")
rex.bind("ctrl+s>shift+1", "pane.move_to_new_tab")
confirm_action("confirm_close_pane", "Close Pane (Confirm)…", "Close this pane?", "pane.close")
rex.bind("ctrl+s>x", "confirm_close_pane")

-- Tabs
rex.bind("ctrl+s>c", "client.tab.new")
rex.bind("ctrl+s>n", "client.tab.next")
rex.bind("ctrl+s>p", "client.tab.previous")
rex.bind("ctrl+s>shift+,", "client.tab.move.backward")
rex.bind("ctrl+s>shift+.", "client.tab.move.forward")
rex.bind("ctrl+s>,", "client.tab.rename")

-- Sessions
rex.bind("ctrl+s>s", "session.switch")
rex.bind("ctrl+s>shift+9", "session.previous")
rex.bind("ctrl+s>shift+0", "session.next")
rex.bind("ctrl+s>shift+4", "session.rename")
confirm_action("confirm_close_session", "Close Session (Confirm)…", "Kill this session?", "session.close")
rex.bind("ctrl+s>shift+x", "confirm_close_session")

-- Copy mode
rex.bind("ctrl+s>[", "pane.copy_mode.enter")

-- Rex extras
rex.bind("ctrl+s>/", "client.find.open")
rex.bind("ctrl+s>a", "pane.view_activity")
rex.bind("ctrl+s>shift+r", "client.config.reload")
rex.bind("ctrl+s>shift+;", "client.palette.toggle")
