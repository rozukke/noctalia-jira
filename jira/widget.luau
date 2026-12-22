--!nonstrict
local function isDoneIssue(issue, doneSet)
  if type(issue) ~= "table" then
    return true
  end
  if issue.isDone == true then
    return true
  end
  local status = string.lower(noctalia.string.trim(tostring(issue.status or "")))
  if doneSet[status] then
    return true
  end
  return false
end

local function buildDoneSet()
  local set = {}
  local configured = noctalia.getConfig("done_columns")
  if type(configured) == "table" then
    for _, name in ipairs(configured) do
      local trimmed = string.lower(noctalia.string.trim(tostring(name or "")))
      if trimmed ~= "" then
        set[trimmed] = true
      end
    end
  end
  return set
end

local function filterNotDone(list)
  if type(list) ~= "table" then
    return nil
  end
  local doneSet = buildDoneSet()
  local out = {}
  for _, issue in ipairs(list) do
    if not isDoneIssue(issue, doneSet) then
      out[#out + 1] = issue
    end
  end
  return out
end

local function renderWidget()
  local activeIssues = noctalia.state.get("active_sprint_issues")
  local allIssues = noctalia.state.get("issues")
  local hasActiveSprint = type(activeIssues) == "table"
  local source = hasActiveSprint and activeIssues or allIssues
  local openIssues = filterNotDone(source)

  local err = noctalia.state.get("error")
  local loading = noctalia.state.get("loading") == true
  local updatedAt = noctalia.state.get("updated_at")

  barWidget.setGlyph("layout-kanban")

  if type(err) == "string" and err ~= "" then
    barWidget.setGlyphColor("error")
    if openIssues ~= nil then
      barWidget.setText(tostring(#openIssues))
    else
      barWidget.setText("!")
    end
    barWidget.setTooltip({
      { "Jira", "Sync error" },
      { "Error", string.sub(err, 1, 140) },
    })
    return
  end

  local count = openIssues ~= nil and #openIssues or 0
  barWidget.setGlyphColor(count > 0 and "primary" or "on_surface")
  barWidget.setText(loading and openIssues == nil and "…" or tostring(count))

  local rows = {
    { hasActiveSprint and "Active sprint" or "Open tickets", tostring(count) },
  }

  if openIssues ~= nil and count > 0 then
    local byStatus = {}
    local order = {}
    for _, issue in ipairs(openIssues) do
      local st = issue.status or "Unknown"
      if byStatus[st] == nil then
        byStatus[st] = 0
        order[#order + 1] = st
      end
      byStatus[st] += 1
    end
    for _, st in ipairs(order) do
      rows[#rows + 1] = { st, tostring(byStatus[st]) }
    end
  end

  if type(updatedAt) == "string" and updatedAt ~= "" then
    rows[#rows + 1] = { "Updated", updatedAt }
  end

  barWidget.setTooltip(rows)
end

noctalia.state.watch("active_sprint_issues", renderWidget)
noctalia.state.watch("issues", renderWidget)
noctalia.state.watch("error", renderWidget)
noctalia.state.watch("loading", renderWidget)
noctalia.state.watch("updated_at", renderWidget)

function onClick()
  noctalia.togglePanel("rozukke/jira:main")
end

function onRightClick()
  noctalia.state.set("refresh_nonce", noctalia.nowMs())
end

function onConfigChanged()
  renderWidget()
end

renderWidget()
