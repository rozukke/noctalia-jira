--!nonstrict
local Detail = {}

local function tr(key)
  return noctalia.tr(key)
end

function Detail.render(issue, sprints, releases, teams, state, actions)
  local busy = state.detailSaving == true or state.sprintMoving == true or state.releaseSaving == true or state.teamSaving == true

  local headerRow = ui.row({ gap = 8, align = "center" }, {
    ui.button({
      glyph = "arrow-left",
      text = tr("action.back"),
      variant = "ghost",
      controlSize = "sm",
      onClick = actions.closeDetail,
    }),
    ui.label({
      text = issue.key,
      fontSize = 14,
      fontWeight = "bold",
      color = "primary",
    }),
    ui.label({
      text = issue.summary,
      fontSize = 15,
      fontWeight = "semibold",
      color = "on_surface",
      maxWidth = 640,
      maxLines = 1,
      flexGrow = 1,
    }),
    ui.button({
      glyph = "copy",
      text = tr("action.copy_key"),
      variant = "outline",
      controlSize = "sm",
      onClick = function()
        actions.copyKey(issue.key)
      end,
    }),
    ui.button({
      glyph = "link",
      text = tr("action.copy_link"),
      variant = "outline",
      controlSize = "sm",
      onClick = function()
        actions.copyLink(issue.key)
      end,
    }),
    ui.button({
      glyph = "external-link",
      text = tr("action.open_web"),
      variant = "primary",
      controlSize = "sm",
      onClick = function()
        actions.openInBrowser(issue.key)
      end,
    }),
    ui.button({
      glyph = "close",
      variant = "ghost",
      controlSize = "sm",
      tooltip = tr("action.close"),
      onClick = actions.closePanel,
    }),
  })

  local metaParts = {
    ui.label({ text = issue.status, fontSize = 12, fontWeight = "semibold", color = "primary" }),
  }
  if issue.issueType ~= "" then
    metaParts[#metaParts + 1] = ui.label({ text = "• " .. issue.issueType, fontSize = 12, color = "on_surface_variant" })
  end
  if issue.priority ~= "" then
    metaParts[#metaParts + 1] = ui.label({ text = "• " .. issue.priority, fontSize = 12, color = "on_surface_variant" })
  end
  if issue.assignee ~= "" then
    metaParts[#metaParts + 1] = ui.label({ text = "• " .. issue.assignee, fontSize = 12, color = "on_surface_variant" })
  end
  if issue.updated ~= "" then
    metaParts[#metaParts + 1] = ui.label({ text = "• " .. issue.updated, fontSize = 12, color = "on_surface_variant" })
  end
  if state.detailLoading then
    metaParts[#metaParts + 1] = ui.spacer({ flexGrow = 1 })
    metaParts[#metaParts + 1] = ui.label({ text = tr("detail.loading"), fontSize = 12, color = "on_surface_variant" })
  end

  local infoBarChildren = {}

  local currentRelease = (type(issue.releases) == "table" and #issue.releases > 0) and issue.releases[1] or ""
  local releaseLabels = { tr("detail.no_release") }
  local releaseValues = { "" }
  local selectedRelIdx = 0
  local seenRel = {}

  if type(releases) == "table" then
    for _, rel in ipairs(releases) do
      if type(rel) == "table" and type(rel.name) == "string" and rel.name ~= "" and not seenRel[rel.name] then
        seenRel[rel.name] = true
        local label = rel.released and (rel.name .. " (Released)") or rel.name
        releaseLabels[#releaseLabels + 1] = label
        releaseValues[#releaseValues + 1] = rel.name
        if rel.name == currentRelease then
          selectedRelIdx = #releaseValues - 1
        end
      end
    end
  end

  if currentRelease ~= "" and not seenRel[currentRelease] then
    releaseLabels[#releaseLabels + 1] = currentRelease
    releaseValues[#releaseValues + 1] = currentRelease
    selectedRelIdx = #releaseValues - 1
  end

  infoBarChildren[#infoBarChildren + 1] = ui.glyph({ name = "tag", size = 14, color = "tertiary" })
  infoBarChildren[#infoBarChildren + 1] = ui.label({
    text = tr("detail.release") .. ":",
    fontSize = 12,
    fontWeight = "semibold",
    color = "on_surface_variant",
  })
  infoBarChildren[#infoBarChildren + 1] = ui.select({
    key = "detail-release-select-" .. issue.key,
    options = releaseLabels,
    selectedIndex = selectedRelIdx,
    controlSize = "sm",
    width = 220,
    enabled = not busy,
    onChange = function(idx)
      local luaIndex = (tonumber(idx) or 0) + 1
      local picked = releaseValues[luaIndex]
      if picked ~= nil and picked ~= currentRelease then
        actions.setIssueRelease(issue.key, issue.releases, picked)
      end
    end,
  })

  local teamLabels = {}
  local teamIds = {}
  local seenTeam = {}
  local currentTeamId = type(issue.teamId) == "string" and issue.teamId or ""
  local selectedTeamIdx = -1

  if type(teams) == "table" then
    for _, t in ipairs(teams) do
      if type(t) == "table" and type(t.id) == "string" and t.id ~= "" and not seenTeam[t.id] then
        seenTeam[t.id] = true
        teamLabels[#teamLabels + 1] = t.name
        teamIds[#teamIds + 1] = t.id
        if t.id == currentTeamId then
          selectedTeamIdx = #teamIds - 1
        end
      end
    end
  end

  if currentTeamId ~= "" and not seenTeam[currentTeamId] and type(issue.teamName) == "string" and issue.teamName ~= "" then
    teamLabels[#teamLabels + 1] = issue.teamName
    teamIds[#teamIds + 1] = currentTeamId
    selectedTeamIdx = #teamIds - 1
  end

  if #teamIds > 0 then
    infoBarChildren[#infoBarChildren + 1] = ui.glyph({ name = "users", size = 14, color = "primary" })
    infoBarChildren[#infoBarChildren + 1] = ui.label({
      text = tr("detail.team") .. ":",
      fontSize = 12,
      fontWeight = "semibold",
      color = "on_surface_variant",
    })
    infoBarChildren[#infoBarChildren + 1] = ui.select({
      key = "detail-team-select-" .. issue.key,
      options = teamLabels,
      selectedIndex = selectedTeamIdx,
      placeholder = tr("detail.no_team"),
      controlSize = "sm",
      width = 200,
      enabled = not busy,
      onChange = function(idx)
        local luaIndex = (tonumber(idx) or 0) + 1
        local pickedId = teamIds[luaIndex]
        local pickedName = teamLabels[luaIndex]
        if pickedId ~= nil and pickedId ~= currentTeamId then
          actions.setIssueTeam(issue.key, pickedId, pickedName)
        end
      end,
    })
  end

  infoBarChildren[#infoBarChildren + 1] = ui.spacer({ flexGrow = 1 })

  if type(sprints) == "table" and #sprints > 0 then
    local labels = {}
    local ids = {}
    local rawNames = {}
    local currentSprintId = type(issue.sprintId) == "string" and issue.sprintId or ""
    local selectedIdx = -1

    for _, s in ipairs(sprints) do
      local label = s.name
      if s.state == "active" then
        label = "★ " .. s.name .. " (Active)"
      elseif s.state == "future" then
        label = s.name .. " (Future)"
      elseif s.state == "closed" then
        label = s.name .. " (Closed)"
      end
      labels[#labels + 1] = label
      ids[#ids + 1] = s.id
      rawNames[#rawNames + 1] = s.name
      if s.id == currentSprintId then
        selectedIdx = #ids - 1
      end
    end

    infoBarChildren[#infoBarChildren + 1] = ui.glyph({ name = "layout-kanban", size = 14, color = "primary" })
    infoBarChildren[#infoBarChildren + 1] = ui.label({
      text = tr("detail.sprint") .. ":",
      fontSize = 12,
      fontWeight = "semibold",
      color = "on_surface_variant",
    })
    infoBarChildren[#infoBarChildren + 1] = ui.select({
      key = "detail-sprint-select-" .. issue.key,
      options = labels,
      selectedIndex = selectedIdx,
      placeholder = tr("detail.no_sprint"),
      controlSize = "sm",
      width = 280,
      enabled = not busy,
      onChange = function(idx)
        local luaIndex = (tonumber(idx) or 0) + 1
        local pickedId = ids[luaIndex]
        local pickedName = rawNames[luaIndex]
        if pickedId ~= nil and pickedId ~= currentSprintId then
          actions.moveIssueToSprint(issue.key, pickedId, pickedName)
        end
      end,
    })
  end

  local infoBar = ui.row({
    gap = 10,
    align = "center",
    padding = 8,
    radius = 10,
    fill = "surface_container/0.4",
  }, infoBarChildren)

  local descBody
  if state.descMode == "preview" then
    local mdText = state.descDraft
    if mdText == nil or noctalia.string.trim(mdText) == "" then
      mdText = tr("detail.no_description")
    end
    descBody = ui.scroll({
      flexGrow = 1,
      padding = 10,
      radius = 8,
      fill = "surface_container_high/0.45",
    }, {
      ui.markdown({ text = mdText }),
    })
  else
    descBody = ui.input({
      key = "desc-" .. issue.key .. "-" .. tostring(state.descInputRev),
      value = state.descDraft or "",
      placeholder = tr("detail.description_placeholder"),
      multiline = true,
      flexGrow = 1,
      enabled = not state.detailSaving,
      onChange = actions.onDescChange,
      onSubmit = function(text)
        actions.saveDescription(issue.key, text)
      end,
    })
  end

  local leftColumn = ui.column({
    flexGrow = 3,
    gap = 8,
    padding = 10,
    radius = 12,
    fill = "surface_container/0.4",
  }, {
    ui.row({ gap = 8, align = "center" }, {
      ui.label({ text = tr("detail.description"), fontSize = 13, fontWeight = "semibold", flexGrow = 1 }),
      ui.button({
        text = state.descMode == "preview" and tr("action.edit") or tr("action.preview"),
        glyph = state.descMode == "preview" and "pencil" or "eye",
        variant = "ghost",
        controlSize = "sm",
        onClick = actions.toggleDescMode,
      }),
      ui.button({
        glyph = "device-floppy",
        text = tr("action.save_description"),
        variant = "primary",
        controlSize = "sm",
        enabled = (not state.detailSaving) and (not state.detailLoading),
        onClick = function()
          actions.saveDescription(issue.key, state.descDraft or "")
        end,
      }),
    }),
    descBody,
  })

  local commentNodes = {}
  local comments = type(issue.comments) == "table" and issue.comments or {}
  if #comments == 0 then
    commentNodes[1] = ui.label({
      text = tr("detail.no_comments"),
      fontSize = 12,
      color = "on_surface_variant",
    })
  else
    for _, c in ipairs(comments) do
      commentNodes[#commentNodes + 1] = ui.column({
        key = "comment-" .. tostring(c.id),
        gap = 4,
        padding = 8,
        radius = 8,
        fill = "surface_container_high/0.55",
      }, {
        ui.row({ gap = 6, align = "center" }, {
          ui.label({ text = c.author, fontSize = 11, fontWeight = "semibold", color = "primary", flexGrow = 1 }),
          ui.label({ text = c.created, fontSize = 11, color = "on_surface_variant" }),
        }),
        ui.label({
          text = c.body,
          fontSize = 12,
          color = "on_surface",
          maxWidth = 400,
        }),
      })
    end
  end

  local rightColumn = ui.column({
    flexGrow = 2,
    gap = 8,
    padding = 10,
    radius = 12,
    fill = "surface_container/0.4",
  }, {
    ui.row({ gap = 6, align = "center" }, {
      ui.label({ text = tr("detail.comments"), fontSize = 13, fontWeight = "semibold", flexGrow = 1 }),
      ui.label({ text = tostring(#comments), fontSize = 12, color = "on_surface_variant" }),
    }),
    ui.scroll({ flexGrow = 1, gap = 6 }, commentNodes),
    ui.input({
      key = "comment-input-" .. issue.key .. "-" .. tostring(state.commentInputRev),
      value = state.commentDraft or "",
      placeholder = tr("detail.comment_placeholder"),
      multiline = true,
      height = 76,
      enabled = not state.commentSaving,
      onChange = actions.onCommentChange,
      onSubmit = function(text)
        actions.addComment(issue.key, text)
      end,
    }),
    ui.row({ justify = "end" }, {
      ui.button({
        glyph = "send",
        text = tr("action.add_comment"),
        variant = "primary",
        controlSize = "sm",
        enabled = (not state.commentSaving) and noctalia.string.trim(state.commentDraft or "") ~= "",
        onClick = function()
          actions.addComment(issue.key, state.commentDraft or "")
        end,
      }),
    }),
  })

  local rootChildren = {
    headerRow,
    ui.row({ gap = 8, align = "center", paddingH = 4 }, metaParts),
    infoBar,
    ui.row({ flexGrow = 1, gap = 10 }, {
      leftColumn,
      rightColumn,
    }),
  }

  return ui.column({ flexGrow = 1, gap = 10 }, rootChildren)
end

return Detail
