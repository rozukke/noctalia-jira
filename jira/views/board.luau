--!nonstrict
local Board = {}

local DRAG_TYPE = "jira-issue"
local PANEL_WIDTH = 1280
local PANEL_PADDING = 16
local COLUMN_GAP = 12
local COLUMN_PADDING = 10
local SCROLLBAR_GUTTER = 24
local CARD_PADDING = 12
local TEXT_SAFETY_MARGIN = 18

local function cardTextWidth(columnCount)
  local cols = math.max(columnCount, 1)
  local available = PANEL_WIDTH - 2 * PANEL_PADDING - COLUMN_GAP * (cols - 1)
  local colInner = math.floor(available / cols) - 2 * COLUMN_PADDING
  return math.max(90, colInner - SCROLLBAR_GUTTER - 2 * CARD_PADDING - TEXT_SAFETY_MARGIN)
end

local function priorityColor(priority)
  local p = string.lower(priority or "")
  if string.find(p, "highest", 1, true) or string.find(p, "blocker", 1, true) or string.find(p, "critical", 1, true) or string.find(p, "high", 1, true) then
    return "error"
  elseif string.find(p, "low", 1, true) then
    return "on_surface_variant"
  end
  return "secondary"
end

local function buildColumns(issues, configuredColumns)
  local columns = {}
  local indexByLower = {}

  if type(configuredColumns) == "table" then
    for _, name in ipairs(configuredColumns) do
      local trimmed = noctalia.string.trim(tostring(name or ""))
      if trimmed ~= "" then
        local lower = string.lower(trimmed)
        if indexByLower[lower] == nil then
          local col = { name = trimmed, issues = {} }
          columns[#columns + 1] = col
          indexByLower[lower] = col
        end
      end
    end
  end

  for _, issue in ipairs(issues) do
    local st = issue.status ~= "" and issue.status or "Unknown"
    local lower = string.lower(st)
    local col = indexByLower[lower]
    if col == nil then
      col = { name = st, issues = {} }
      columns[#columns + 1] = col
      indexByLower[lower] = col
    end
    col.issues[#col.issues + 1] = issue
  end

  if #columns == 0 then
    columns[1] = { name = "To Do", issues = {} }
  end

  return columns
end

local function renderCard(issue, state, actions, textWidth)
  local isMoving = state.movingKey == issue.key
  local footer = {
    ui.label({
      text = issue.key,
      fontSize = 11,
      fontWeight = "bold",
      color = "primary",
    }),
    ui.spacer({ flexGrow = 1 }),
  }

  if issue.priority ~= "" then
    footer[#footer + 1] = ui.label({
      text = issue.priority,
      fontSize = 11,
      color = priorityColor(issue.priority),
    })
  end

  return ui.row({
    key = "card-" .. issue.key,
    fill = "surface_container_high/0.65",
    radius = 10,
    clip = true,
    opacity = isMoving and 0.45 or 1,
  }, {
    ui.dragSource({
      key = "drag-" .. issue.key,
      dragType = DRAG_TYPE,
      payload = issue.key,
      previewAncestor = 1,
      liftFromLayout = true,
      grabCursor = false,
      flexGrow = 1,
      onClick = function()
        actions.openIssue(issue.key)
      end,
    }, {
      ui.column({ gap = 6, padding = CARD_PADDING }, {
        ui.row({ gap = 6, align = "center" }, footer),
        ui.label({
          text = issue.summary,
          fontSize = 13,
          color = "on_surface",
          maxWidth = textWidth,
          maxLines = 2,
        }),
      }),
    }),
  })
end

local function renderAddFooter(state, actions)
  if state.addingTicket then
    return ui.column({ gap = 6, padding = 6, radius = 8, fill = "surface_container_high/0.6" }, {
      ui.input({
        key = "add-ticket-" .. tostring(state.addInputRev),
        value = state.addDraft or "",
        placeholder = noctalia.tr("board.add_placeholder"),
        controlSize = "sm",
        focus = true,
        enabled = not state.creatingTicket,
        onChange = actions.onAddDraftChange,
        onSubmit = function(text)
          actions.createTicket(text)
        end,
      }),
      ui.row({ gap = 6, justify = "end", align = "center" }, {
        ui.button({
          glyph = "close",
          variant = "ghost",
          controlSize = "sm",
          tooltip = noctalia.tr("action.cancel"),
          enabled = not state.creatingTicket,
          onClick = actions.cancelAddTicket,
        }),
        ui.button({
          text = noctalia.tr("action.create"),
          variant = "primary",
          controlSize = "sm",
          enabled = (not state.creatingTicket) and noctalia.string.trim(state.addDraft or "") ~= "",
          onClick = function()
            actions.createTicket(state.addDraft or "")
          end,
        }),
      }),
    })
  end

  return ui.row({ justify = "center" }, {
    ui.button({
      glyph = "plus",
      variant = "ghost",
      controlSize = "sm",
      tooltip = noctalia.tr("action.add_ticket"),
      onClick = actions.beginAddTicket,
    }),
  })
end

local function isDoneColumn(col, configuredDone)
  local name = string.lower(noctalia.string.trim(col.name or ""))
  if type(configuredDone) == "table" then
    for _, entry in ipairs(configuredDone) do
      if string.lower(noctalia.string.trim(tostring(entry or ""))) == name then
        return true
      end
    end
  end
  if
    name == "done"
    or name == "closed"
    or name == "resolved"
    or name == "complete"
    or name == "completed"
    or name == "cancelled"
    or name == "canceled"
    or name == "won't do"
    or name == "wont do"
    or name == "rejected"
    or name == "archived"
  then
    return true
  end
  if #col.issues > 0 then
    for _, issue in ipairs(col.issues) do
      if issue.isDone ~= true then
        return false
      end
    end
    return true
  end
  return false
end

local function renderColumnZone(col, showAdd, textWidth, state, actions)
  local cards = {}
  for _, issue in ipairs(col.issues) do
    cards[#cards + 1] = renderCard(issue, state, actions, textWidth)
  end

  if #cards == 0 then
    cards[1] = ui.column({ padding = 12, align = "center" }, {
      ui.label({ text = "—", fontSize = 12, color = "on_surface_variant" }),
    })
  end

  local colChildren = {
    ui.row({ gap = 6, align = "center", paddingH = 4 }, {
      ui.label({
        text = col.name,
        fontSize = 13,
        fontWeight = "semibold",
        color = "on_surface",
        maxWidth = math.max(80, textWidth - 26),
        maxLines = 1,
        flexGrow = 1,
      }),
      ui.row({
        paddingH = 7,
        paddingV = 2,
        radius = 999,
        fill = "surface_container_high/0.8",
      }, {
        ui.label({
          text = tostring(#col.issues),
          fontSize = 11,
          fontWeight = "bold",
          color = "on_surface_variant",
        }),
      }),
    }),
    ui.scroll({ flexGrow = 1, gap = 8 }, cards),
  }

  if showAdd then
    colChildren[#colChildren + 1] = renderAddFooter(state, actions)
  end

  return ui.dropZone({
    key = "col-" .. col.name,
    accepts = { DRAG_TYPE },
    value = col.name,
    onDrop = "onIssueDropped",
    direction = "column",
    flexGrow = 1,
    gap = 8,
    padding = COLUMN_PADDING,
    radius = 12,
    fill = "surface_container/0.4",
  }, colChildren)
end

function Board.render(issues, configuredColumns, configuredDone, state, actions)
  local columns = buildColumns(issues, configuredColumns)
  local activeCols = {}
  local doneCols = {}

  for _, col in ipairs(columns) do
    if isDoneColumn(col, configuredDone) then
      doneCols[#doneCols + 1] = col
    else
      activeCols[#activeCols + 1] = col
    end
  end

  local laneCount = #activeCols + (#doneCols > 0 and 1 or 0)
  local textWidth = cardTextWidth(laneCount)
  local colNodes = {}

  for idx, col in ipairs(activeCols) do
    colNodes[#colNodes + 1] = renderColumnZone(col, idx == 1, textWidth, state, actions)
  end

  if #doneCols == 1 then
    colNodes[#colNodes + 1] = renderColumnZone(doneCols[1], #activeCols == 0, textWidth, state, actions)
  elseif #doneCols > 1 then
    local stackedZones = {}
    for _, col in ipairs(doneCols) do
      stackedZones[#stackedZones + 1] = renderColumnZone(col, false, textWidth, state, actions)
    end
    colNodes[#colNodes + 1] = ui.column({
      key = "col-done-stack",
      flexGrow = 1,
      gap = COLUMN_GAP,
    }, stackedZones)
  end

  return ui.row({ flexGrow = 1, gap = COLUMN_GAP }, colNodes)
end

return Board
