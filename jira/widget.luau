--!nonstrict
local function renderWidget()
  local issues = noctalia.state.get("issues")
  local err = noctalia.state.get("error")
  local loading = noctalia.state.get("loading") == true
  local updatedAt = noctalia.state.get("updated_at")

  barWidget.setGlyph("layout-kanban")

  if type(err) == "string" and err ~= "" then
    barWidget.setGlyphColor("error")
    if type(issues) == "table" then
      barWidget.setText(tostring(#issues))
    else
      barWidget.setText("!")
    end
    barWidget.setTooltip({
      { "Jira", "Sync error" },
      { "Error", string.sub(err, 1, 140) },
    })
    return
  end

  local count = type(issues) == "table" and #issues or 0
  barWidget.setGlyphColor(count > 0 and "primary" or "on_surface")
  barWidget.setText(loading and count == 0 and "…" or tostring(count))

  local rows = {
    { "Assigned tickets", tostring(count) },
  }

  if type(issues) == "table" and count > 0 then
    local byStatus = {}
    local order = {}
    for _, issue in ipairs(issues) do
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

renderWidget()
