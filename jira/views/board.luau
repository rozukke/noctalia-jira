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
local DONE_DROP_RAIL_WIDTH = 152

local function cardTextWidth(columnCount, reservedWidth)
  local cols = math.max(columnCount, 1)
  local reserved = reservedWidth or 0
  local available = PANEL_WIDTH - 2 * PANEL_PADDING - reserved - COLUMN_GAP * (cols - 1)
  local colInner = math.floor(available / cols) - 2 * COLUMN_PADDING
  return math.max(90, colInner - SCROLLBAR_GUTTER - 2 * CARD_PADDING - TEXT_SAFETY_MARGIN)
end

local function priorityStyle(priority)
  local p = string.lower(noctalia.string.trim(priority or ""))
  if
    p == "p0"
    or p == "p1"
    or string.find(p, "highest", 1, true)
    or string.find(p, "blocker", 1, true)
    or string.find(p, "critical", 1, true)
    or string.find(p, "high", 1, true)
  then
    return "error", "error/0.18"
  elseif
    p == "p3"
    or p == "p4"
    or p == "p5"
    or string.find(p, "low", 1, true)
  then
    return "on_surface_variant", "surface_container_highest/0.75"
  end
  return "secondary", "secondary/0.18"
end

local function badge(text, textColor, fillColor, glyphName, maxWidth)
  local children = {}
  if glyphName ~= nil then
    children[#children + 1] = ui.glyph({
      name = glyphName,
      size = 10,
      color = textColor,
    })
  end
  children[#children + 1] = ui.label({
    text = text,
    fontSize = 10,
    fontWeight = "semibold",
    color = textColor,
    maxWidth = maxWidth,
    maxLines = 1,
  })
  return ui.row({
    gap = 4,
    align = "center",
    paddingH = 6,
    paddingV = 2,
    radius = 999,
    fill = fillColor,
  }, children)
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

local function renderCard(issue, cardPrefs, state, actions, textWidth)
  local isMoving = state.movingKey == issue.key
  local headerRow = {
    ui.label({
      text = issue.key,
      fontSize = 11,
      fontWeight = "bold",
      color = "primary",
    }),
    ui.spacer({ flexGrow = 1 }),
  }

  if cardPrefs.priority and issue.priority ~= "" then
    local fg, bg = priorityStyle(issue.priority)
    headerRow[#headerRow + 1] = badge(issue.priority, fg, bg)
  end

  local metaChips = {}

  if cardPrefs.release and type(issue.releases) == "table" and #issue.releases > 0 then
    local relText = issue.releases[1]
    if #issue.releases > 1 then
      relText = relText .. " +" .. tostring(#issue.releases - 1)
    end
    metaChips[#metaChips + 1] = badge(relText, "tertiary", "tertiary/0.16", "tag", math.max(60, textWidth - 24))
  end

  if cardPrefs.type and type(issue.issueType) == "string" and issue.issueType ~= "" then
    metaChips[#metaChips + 1] = badge(issue.issueType, "on_surface_variant", "surface_container_highest/0.7")
  end

  if cardPrefs.team and type(issue.teamName) == "string" and issue.teamName ~= "" then
    metaChips[#metaChips + 1] = badge(issue.teamName, "primary", "primary/0.15", "users", math.max(60, textWidth - 24))
  end

  if cardPrefs.labels and type(issue.labels) == "table" and #issue.labels > 0 then
    local maxShown = math.min(#issue.labels, 2)
    for i = 1, maxShown do
      metaChips[#metaChips + 1] = badge(issue.labels[i], "on_surface_variant", "surface_container_highest/0.65", nil, 80)
    end
    if #issue.labels > maxShown then
      metaChips[#metaChips + 1] = badge("+" .. tostring(#issue.labels - maxShown), "on_surface_variant", "surface_container_highest/0.55")
    end
  end

  if cardPrefs.updated and type(issue.updated) == "string" and issue.updated ~= "" then
    metaChips[#metaChips + 1] = badge(issue.updated, "on_surface_variant", "surface_container_highest/0.5", "clock")
  end

  local cardChildren = {
    ui.row({ gap = 6, align = "center", justify = "space_between" }, headerRow),
    ui.label({
      text = issue.summary,
      fontSize = 13,
      color = "on_surface",
      maxWidth = textWidth,
      maxLines = 2,
    }),
  }

  if #metaChips > 0 then
    cardChildren[#cardChildren + 1] = ui.row({ gap = 5, align = "center" }, metaChips)
  end

  return ui.row({
    key = "card-" .. issue.key,
    fill = "surface_container_high/0.65",
    radius = 10,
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
      ui.column({ gap = 6, padding = CARD_PADDING, flexGrow = 1 }, cardChildren),
    }),
  })
end

local function renderAddFooter(actions)
  return ui.row({ justify = "center" }, {
    ui.button({
      glyph = "plus",
      text = noctalia.tr("action.add_ticket"),
      variant = "ghost",
      controlSize = "sm",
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

local function renderColumnZone(col, showAdd, textWidth, cardPrefs, state, actions)
  local cards = {}
  for _, issue in ipairs(col.issues) do
    cards[#cards + 1] = renderCard(issue, cardPrefs, state, actions, textWidth)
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
    colChildren[#colChildren + 1] = renderAddFooter(actions)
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

local function renderCompactDoneDropZone(col)
  return ui.dropZone({
    key = "done-drop-" .. col.name,
    accepts = { DRAG_TYPE },
    value = col.name,
    onDrop = "onIssueDropped",
    direction = "column",
    flexGrow = 1,
    gap = 6,
    align = "center",
    justify = "center",
    padding = 10,
    radius = 12,
    fill = "surface_container/0.22",
    border = "outline/0.55",
    borderWidth = 1,
    hitSlop = 6,
  }, {
    ui.glyph({
      name = "circle-check",
      size = 16,
      color = "on_surface_variant",
    }),
    ui.label({
      text = col.name,
      fontSize = 12,
      fontWeight = "medium",
      color = "on_surface_variant",
      maxWidth = DONE_DROP_RAIL_WIDTH - 24,
      maxLines = 2,
      textAlign = "center",
    }),
  })
end

function Board.render(issues, configuredColumns, configuredDone, showDone, cardPrefs, state, actions)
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

  local showDoneLane = showDone == true and #doneCols > 0
  local showDoneRail = (not showDoneLane) and #doneCols > 0
  local laneCount = #activeCols + (showDoneLane and 1 or 0)
  local reservedWidth = showDoneRail and (DONE_DROP_RAIL_WIDTH + COLUMN_GAP) or 0
  local textWidth = cardTextWidth(laneCount, reservedWidth)
  local colNodes = {}

  for idx, col in ipairs(activeCols) do
    colNodes[#colNodes + 1] = renderColumnZone(col, idx == 1, textWidth, cardPrefs, state, actions)
  end

  if showDoneLane then
    if #doneCols == 1 then
      colNodes[#colNodes + 1] = renderColumnZone(doneCols[1], #activeCols == 0, textWidth, cardPrefs, state, actions)
    else
      local stackedZones = {}
      for _, col in ipairs(doneCols) do
        stackedZones[#stackedZones + 1] = renderColumnZone(col, false, textWidth, cardPrefs, state, actions)
      end
      colNodes[#colNodes + 1] = ui.column({
        key = "col-done-stack",
        flexGrow = 1,
        gap = COLUMN_GAP,
      }, stackedZones)
    end
  elseif showDoneRail then
    local dropTargets = {}
    for _, col in ipairs(doneCols) do
      dropTargets[#dropTargets + 1] = renderCompactDoneDropZone(col)
    end
    colNodes[#colNodes + 1] = ui.column({
      key = "done-drop-rail",
      width = DONE_DROP_RAIL_WIDTH,
      gap = COLUMN_GAP,
    }, dropTargets)
  end

  return ui.row({ flexGrow = 1, gap = COLUMN_GAP }, colNodes)
end

return Board
