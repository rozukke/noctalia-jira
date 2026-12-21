--!nonstrict
local CreateDialog = {}

local function tr(key)
  return noctalia.tr(key)
end

function CreateDialog.render(state, actions)
  local busy = state.creatingTicket == true
  local teams = type(state.createTeams) == "table" and state.createTeams or {}
  local selectedTeamId = state.createTeamId or ""

  local teamLabels = {}
  local teamIds = {}
  local selectedTeamIdx = 0

  for _, t in ipairs(teams) do
    teamLabels[#teamLabels + 1] = t.name
    teamIds[#teamIds + 1] = t.id
    if t.id == selectedTeamId then
      selectedTeamIdx = #teamIds - 1
    end
  end

  teamLabels[#teamLabels + 1] = tr("create.team_none")
  teamIds[#teamIds + 1] = ""
  if selectedTeamId == "" then
    selectedTeamIdx = #teamIds - 1
  end

  local sprintLabel = (type(state.createSprintLabel) == "string" and state.createSprintLabel ~= "")
    and state.createSprintLabel
    or tr("create.backlog")

  local canSubmit = (not busy) and noctalia.string.trim(state.addDraft or "") ~= ""

  local teamHeaderChildren = {
    ui.label({
      text = tr("create.team"),
      fontSize = 12,
      fontWeight = "semibold",
      color = "on_surface_variant",
      flexGrow = 1,
    }),
  }
  if state.createTeamsLoading then
    teamHeaderChildren[#teamHeaderChildren + 1] = ui.label({
      text = tr("create.teams_loading"),
      fontSize = 11,
      color = "on_surface_variant",
    })
  end

  local card = ui.column({
    width = 560,
    gap = 14,
    padding = 20,
    radius = 14,
    fill = "surface_container/0.92",
    border = "outline_variant/0.5",
    borderWidth = 1,
  }, {
    ui.row({ gap = 8, align = "center" }, {
      ui.glyph({ name = "plus", size = 18, color = "primary" }),
      ui.label({
        text = tr("create.title"),
        fontSize = 16,
        fontWeight = "bold",
        color = "on_surface",
        flexGrow = 1,
      }),
      ui.button({
        glyph = "close",
        variant = "ghost",
        controlSize = "sm",
        enabled = not busy,
        tooltip = tr("action.cancel"),
        onClick = actions.cancelAddTicket,
      }),
    }),

    ui.row({
      gap = 8,
      align = "center",
      paddingH = 10,
      paddingV = 6,
      radius = 8,
      fill = "surface_container_high/0.6",
    }, {
      ui.glyph({ name = "layout-kanban", size = 14, color = "primary" }),
      ui.label({
        text = tr("create.sprint") .. ":",
        fontSize = 12,
        fontWeight = "semibold",
        color = "on_surface_variant",
      }),
      ui.label({
        text = sprintLabel,
        fontSize = 12,
        fontWeight = "semibold",
        color = "on_surface",
        flexGrow = 1,
      }),
    }),

    ui.column({ gap = 6 }, {
      ui.label({
        text = tr("create.summary"),
        fontSize = 12,
        fontWeight = "semibold",
        color = "on_surface_variant",
      }),
      ui.input({
        key = "create-summary-" .. tostring(state.addInputRev),
        value = state.addDraft or "",
        placeholder = tr("board.add_placeholder"),
        controlSize = "md",
        focus = true,
        enabled = not busy,
        onChange = actions.onAddDraftChange,
        onSubmit = function(text)
          actions.createTicket(text)
        end,
      }),
    }),

    ui.row({ gap = 12, align = "end" }, {
      ui.column({ gap = 6, width = 160 }, {
        ui.label({
          text = tr("create.issue_type"),
          fontSize = 12,
          fontWeight = "semibold",
          color = "on_surface_variant",
        }),
        ui.input({
          key = "create-type-" .. tostring(state.addInputRev),
          value = state.createIssueType or "Task",
          placeholder = "Task",
          controlSize = "sm",
          enabled = not busy,
          onChange = actions.onCreateTypeChange,
        }),
      }),
      ui.column({ gap = 6, flexGrow = 1 }, {
        ui.row({ gap = 6, align = "center" }, teamHeaderChildren),
        ui.select({
          key = "create-team-select",
          options = teamLabels,
          selectedIndex = selectedTeamIdx,
          controlSize = "sm",
          enabled = not busy,
          onChange = function(idx)
            local luaIndex = (tonumber(idx) or 0) + 1
            local pickedId = teamIds[luaIndex]
            if pickedId ~= nil then
              actions.onCreateTeamChange(pickedId)
            end
          end,
        }),
      }),
    }),

    ui.row({ gap = 8, justify = "end", align = "center" }, {
      ui.button({
        text = tr("action.cancel"),
        variant = "ghost",
        controlSize = "sm",
        enabled = not busy,
        onClick = actions.cancelAddTicket,
      }),
      ui.button({
        glyph = "plus",
        text = tr("action.create"),
        variant = "primary",
        controlSize = "sm",
        enabled = canSubmit,
        onClick = function()
          actions.createTicket(state.addDraft or "")
        end,
      }),
    }),
  })

  return ui.column({
    flexGrow = 1,
    align = "center",
    justify = "center",
  }, { card })
end

return CreateDialog
