--!nonstrict
local List = {}

local function statusColor(status)
  local s = string.lower(status or "")
  if string.find(s, "done", 1, true) or string.find(s, "closed", 1, true) or string.find(s, "resolved", 1, true) then
    return "tertiary"
  elseif string.find(s, "progress", 1, true) or string.find(s, "review", 1, true) then
    return "primary"
  end
  return "on_surface_variant"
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

function List.render(issues, boardContext, state, actions)
  if #issues == 0 then
    return ui.column({ flexGrow = 1, align = "center", justify = "center", gap = 8 }, {
      ui.glyph({ name = "inbox", size = 28, color = "on_surface_variant" }),
      ui.label({ text = noctalia.tr("status.empty"), color = "on_surface_variant" }),
    })
  end

  local onBoardKeys = (type(boardContext) == "table" and type(boardContext.keys) == "table") and boardContext.keys or {}
  local sprintLabel = (type(boardContext) == "table" and type(boardContext.sprintLabel) == "string") and boardContext.sprintLabel or ""

  local rows = {}
  for _, issue in ipairs(issues) do
    local isMoving = state.movingKey == issue.key
    local metaChildren = {}

    if sprintLabel ~= "" then
      local inBoard = onBoardKeys[issue.key] == true
      metaChildren[#metaChildren + 1] = ui.row({
        gap = 4,
        align = "center",
        paddingH = 8,
        paddingV = 3,
        radius = 6,
        fill = inBoard and "primary/0.18" or "surface_container/0.5",
      }, {
        ui.glyph({
          name = inBoard and "layout-kanban" or "archive",
          size = 11,
          color = inBoard and "primary" or "on_surface_variant",
        }),
        ui.label({
          text = inBoard and sprintLabel or "Off board",
          fontSize = 11,
          fontWeight = inBoard and "semibold" or "normal",
          color = inBoard and "primary" or "on_surface_variant",
          maxWidth = 140,
          maxLines = 1,
        }),
      })
    end

    if type(issue.releases) == "table" and #issue.releases > 0 then
      metaChildren[#metaChildren + 1] = ui.row({
        gap = 4,
        align = "center",
        paddingH = 7,
        paddingV = 2,
        radius = 999,
        fill = "tertiary/0.16",
      }, {
        ui.glyph({ name = "tag", size = 10, color = "tertiary" }),
        ui.label({
          text = issue.releases[1],
          fontSize = 11,
          fontWeight = "semibold",
          color = "tertiary",
          maxWidth = 120,
          maxLines = 1,
        }),
      })
    end
    if issue.issueType ~= "" then
      metaChildren[#metaChildren + 1] = ui.label({
        text = issue.issueType,
        fontSize = 11,
        color = "on_surface_variant",
      })
    end
    if issue.priority ~= "" then
      local fg, bg = priorityStyle(issue.priority)
      metaChildren[#metaChildren + 1] = ui.row({
        paddingH = 7,
        paddingV = 2,
        radius = 999,
        fill = bg,
      }, {
        ui.label({
          text = issue.priority,
          fontSize = 11,
          fontWeight = "semibold",
          color = fg,
        }),
      })
    end
    metaChildren[#metaChildren + 1] = ui.row({
      paddingH = 8,
      paddingV = 3,
      radius = 6,
      fill = "surface_container_high/0.8",
    }, {
      ui.label({
        text = issue.status,
        fontSize = 11,
        fontWeight = "semibold",
        color = statusColor(issue.status),
      }),
    })
    if issue.updated ~= "" then
      metaChildren[#metaChildren + 1] = ui.label({
        text = issue.updated,
        fontSize = 11,
        color = "on_surface_variant",
        width = 110,
        textAlign = "end",
      })
    end

    rows[#rows + 1] = ui.row({
      key = "list-" .. issue.key,
      gap = 12,
      paddingH = 12,
      paddingV = 10,
      radius = 10,
      fill = "surface_container/0.45",
      align = "center",
      opacity = isMoving and 0.5 or 1,
      onClick = function()
        actions.openIssue(issue.key)
      end,
    }, {
      ui.label({
        text = issue.key,
        fontSize = 12,
        fontWeight = "bold",
        color = "primary",
        width = 104,
      }),
      ui.label({
        text = issue.summary,
        fontSize = 13,
        color = "on_surface",
        maxWidth = 480,
        maxLines = 1,
        flexGrow = 1,
      }),
      ui.row({ gap = 10, align = "center" }, metaChildren),
    })
  end

  return ui.scroll({ flexGrow = 1, gap = 6 }, rows)
end

return List
