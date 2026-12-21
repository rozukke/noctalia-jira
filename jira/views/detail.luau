--!nonstrict
local Detail = {}

local function tr(key)
  return noctalia.tr(key)
end

local function uniqueStatuses(configuredColumns, currentStatus)
  local list = {}
  local seen = {}
  if type(configuredColumns) == "table" then
    for _, name in ipairs(configuredColumns) do
      local trimmed = noctalia.string.trim(tostring(name or ""))
      if trimmed ~= "" then
        local lower = string.lower(trimmed)
        if not seen[lower] then
          seen[lower] = true
          list[#list + 1] = trimmed
        end
      end
    end
  end
  if type(currentStatus) == "string" and currentStatus ~= "" then
    local lower = string.lower(currentStatus)
    if not seen[lower] then
      list[#list + 1] = currentStatus
    end
  end
  return list
end

function Detail.render(issue, configuredColumns, state, actions)
  local busy = state.detailSaving == true or state.movingKey == issue.key
  local statuses = uniqueStatuses(configuredColumns, issue.status)

  local moveButtons = {}
  for _, st in ipairs(statuses) do
    local isCurrent = string.lower(st) == string.lower(issue.status or "")
    moveButtons[#moveButtons + 1] = ui.button({
      key = "move-btn-" .. st,
      text = st,
      controlSize = "sm",
      variant = isCurrent and "primary" or "secondary",
      enabled = (not isCurrent) and (not busy),
      onClick = function()
        actions.moveIssue(issue.key, st)
      end,
    })
  end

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

  local moveRow = ui.row({
    gap = 6,
    align = "center",
    padding = 8,
    radius = 10,
    fill = "surface_container/0.4",
  }, {
    ui.label({ text = tr("detail.move_to"), fontSize = 12, fontWeight = "semibold", color = "on_surface_variant" }),
    ui.row({ gap = 6, align = "center", flexGrow = 1 }, moveButtons),
    ui.input({
      key = "custom-move-" .. issue.key .. "-" .. tostring(state.moveInputRev),
      value = state.customMoveDraft or "",
      placeholder = tr("detail.custom_status_placeholder"),
      controlSize = "sm",
      width = 180,
      enabled = not busy,
      onChange = actions.onCustomMoveChange,
      onSubmit = function(text)
        actions.moveIssue(issue.key, text)
      end,
    }),
    ui.button({
      text = tr("action.move"),
      variant = "outline",
      controlSize = "sm",
      enabled = (not busy) and noctalia.string.trim(state.customMoveDraft or "") ~= "",
      onClick = function()
        actions.moveIssue(issue.key, state.customMoveDraft or "")
      end,
    }),
  })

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

  return ui.column({ flexGrow = 1, gap = 10 }, {
    headerRow,
    ui.row({ gap = 8, align = "center", paddingH = 4 }, metaParts),
    moveRow,
    ui.row({ flexGrow = 1, gap = 10 }, {
      leftColumn,
      rightColumn,
    }),
  })
end

return Detail
