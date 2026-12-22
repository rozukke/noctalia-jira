--!nonstrict
local Jira = require("./lib/jira.luau")
local Prefs = require("./lib/prefs.luau")
local ListView = require("./views/list.luau")
local BoardView = require("./views/board.luau")
local DetailView = require("./views/detail.luau")
local CreateDialog = require("./views/create_dialog.luau")

local savedPrefs = Prefs.load()

local state = {
  view = (type(savedPrefs.view) == "string" and (savedPrefs.view == "board" or savedPrefs.view == "list"))
    and savedPrefs.view
    or (noctalia.getConfig("default_view") or "board"),
  projectFilter = "ALL",
  query = "",
  openKey = nil,
  detailIssue = nil,
  detailLoading = false,
  detailSaving = false,
  sprintMoving = false,
  releaseSaving = false,
  teamSaving = false,
  releasesByProject = {},
  commentSaving = false,
  movingKey = nil,
  descMode = "edit",
  descDraft = "",
  descInputRev = 0,
  commentDraft = "",
  commentInputRev = 0,
  addingTicket = false,
  creatingTicket = false,
  addDraft = "",
  addInputRev = 0,
  createIssueType = noctalia.getConfig("default_issue_type") or "Task",
  createSprintId = nil,
  createSprintLabel = "",
  createTeams = {},
  createTeamId = "",
  discoveredTeams = type(savedPrefs.discovered_teams) == "table" and savedPrefs.discovered_teams or {},
  lastTeamId = type(savedPrefs.last_team_id) == "string" and savedPrefs.last_team_id or "",
}

local function resolveCardPrefs()
  local function boolCfg(key, defaultVal)
    local v = noctalia.getConfig(key)
    if type(v) == "boolean" then
      return v
    end
    return defaultVal
  end
  return {
    priority = boolCfg("card_show_priority", true),
    release = boolCfg("card_show_release", true),
    type = boolCfg("card_show_type", false),
    team = boolCfg("card_show_team", false),
    labels = boolCfg("card_show_labels", false),
    updated = boolCfg("card_show_updated", false),
  }
end

local isOpen = false

local function allIssues()
  local issues = noctalia.state.get("issues")
  if type(issues) == "table" then
    return issues
  end
  return {}
end

local function boardIssues()
  local issues = noctalia.state.get("board_issues")
  if type(issues) == "table" then
    return issues
  end
  return allIssues()
end

local function activeViewIssues()
  if state.view == "board" then
    return boardIssues()
  end
  return allIssues()
end

local function showDoneKey()
  if state.view == "board" then
    return "show_done_board"
  end
  return "show_done_list"
end

local function showDoneEnabled()
  return noctalia.state.get(showDoneKey()) == true
end

local function buildListBoardContext()
  local selectedId = noctalia.state.get("selected_sprint")
  if type(selectedId) ~= "string" or selectedId == "" or selectedId == "ALL" then
    return { keys = {}, sprintLabel = "" }
  end

  local sprintLabel = "Sprint " .. selectedId
  local sprints = noctalia.state.get("sprints")
  if type(sprints) == "table" then
    for _, s in ipairs(sprints) do
      if s.id == selectedId then
        sprintLabel = s.name
        break
      end
    end
  end

  local keys = {}
  for _, issue in ipairs(boardIssues()) do
    if issue.key then
      keys[issue.key] = true
    end
  end

  return { keys = keys, sprintLabel = sprintLabel }
end

local function findIssue(key)
  for _, issue in ipairs(activeViewIssues()) do
    if issue.key == key then
      return issue
    end
  end
  for _, issue in ipairs(allIssues()) do
    if issue.key == key then
      return issue
    end
  end
  return nil
end

local function collectProjects(issues)
  local list = {}
  local seen = {}
  for _, issue in ipairs(issues) do
    local p = issue.project or "OTHER"
    if not seen[p] then
      seen[p] = true
      list[#list + 1] = p
    end
  end
  table.sort(list)
  return list
end

local function filterIssues(issues)
  local q = string.lower(noctalia.string.trim(state.query or ""))
  local includeDone = showDoneEnabled()
  local out = {}
  for _, issue in ipairs(issues) do
    local doneOk = includeDone or (issue.isDone ~= true)
    local projectOk = (state.projectFilter == "ALL") or (issue.project == state.projectFilter)
    local queryOk = true
    if q ~= "" then
      local hay = string.lower((issue.key or "") .. " " .. (issue.summary or "") .. " " .. (issue.status or ""))
      queryOk = string.find(hay, q, 1, true) ~= nil
    end
    if doneOk and projectOk and queryOk then
      out[#out + 1] = issue
    end
  end
  return out
end

local function triggerRefresh()
  noctalia.state.set("refresh_nonce", noctalia.nowMs())
end

local function notifyInfo(message)
  if type(message) == "string" and message ~= "" then
    noctalia.notify(noctalia.tr("app.title"), message)
  end
end

local function notifyErr(message)
  if type(message) == "string" and message ~= "" then
    noctalia.notifyError(noctalia.tr("app.title"), message)
  end
end

local function isDoneStatusName(statusName)
  local s = string.lower(tostring(statusName or ""))
  return s == "done" or s == "closed" or s == "resolved"
end

local function patchIssueStatusInList(list, key, newStatus)
  local updated = {}
  local previousStatus = nil
  local previousDone = nil
  for _, item in ipairs(list) do
    local copy = {}
    for k, v in pairs(item) do
      copy[k] = v
    end
    if copy.key == key then
      previousStatus = copy.status
      previousDone = copy.isDone
      copy.status = newStatus
      copy.isDone = isDoneStatusName(newStatus)
    end
    updated[#updated + 1] = copy
  end
  return updated, previousStatus, previousDone
end

local render

local function mergeTeams(primary, secondary)
  local byId = {}
  local order = {}
  local function addList(list)
    if type(list) ~= "table" then
      return
    end
    for _, t in ipairs(list) do
      if type(t) == "table" and type(t.id) == "string" and t.id ~= "" and type(t.name) == "string" and t.name ~= "" then
        if byId[t.id] == nil then
          byId[t.id] = { id = t.id, name = t.name, count = t.count or 0 }
          order[#order + 1] = byId[t.id]
        else
          byId[t.id].count += (t.count or 0)
        end
      end
    end
  end
  addList(primary)
  addList(secondary)
  table.sort(order, function(a, b)
    if a.count ~= b.count then
      return a.count > b.count
    end
    return string.lower(a.name) < string.lower(b.name)
  end)
  return order
end

local function recordDiscoveredTeam(teamId, teamName)
  if type(teamId) ~= "string" or teamId == "" or type(teamName) ~= "string" or teamName == "" then
    return false
  end
  if state.discoveredTeams[teamId] == teamName then
    return false
  end
  state.discoveredTeams[teamId] = teamName
  Prefs.patch({ discovered_teams = state.discoveredTeams })
  return true
end

local function allKnownTeams()
  local discovered = {}
  for id, name in pairs(state.discoveredTeams) do
    if type(id) == "string" and id ~= "" and type(name) == "string" and name ~= "" then
      discovered[#discovered + 1] = { id = id, name = name }
    end
  end
  return mergeTeams(Jira.getConfiguredTeams(), discovered)
end

local function refreshDetail(key)
  state.detailLoading = true
  render()
  Jira.viewIssue(key, function(fullIssue, err)
    if state.openKey ~= key then
      return
    end
    state.detailLoading = false
    if err ~= nil then
      notifyErr(err)
      render()
      return
    end
    state.detailIssue = fullIssue
    recordDiscoveredTeam(fullIssue.teamId, fullIssue.teamName)
    state.descDraft = fullIssue.description or ""
    state.descInputRev += 1
    render()
  end)
end

local function moveIssue(key, targetStatus)
  local target = noctalia.string.trim(tostring(targetStatus or ""))
  if target == "" or state.movingKey ~= nil then
    return
  end

  local existing = findIssue(key)
  if existing ~= nil and string.lower(existing.status or "") == string.lower(target) then
    return
  end

  local updatedAll, prevStatus, prevDone = patchIssueStatusInList(allIssues(), key, target)
  local updatedBoard, prevBoardStatus, prevBoardDone = patchIssueStatusInList(boardIssues(), key, target)
  local rollbackStatus = prevStatus or prevBoardStatus
  local rollbackDone = (prevStatus ~= nil) and prevDone or prevBoardDone

  state.movingKey = key
  noctalia.state.set("issues", updatedAll)
  noctalia.state.set("board_issues", updatedBoard)
  local activeSprintList = noctalia.state.get("active_sprint_issues")
  if type(activeSprintList) == "table" then
    local updatedActive = patchIssueStatusInList(activeSprintList, key, target)
    noctalia.state.set("active_sprint_issues", updatedActive)
  end
  if state.detailIssue ~= nil and state.detailIssue.key == key then
    state.detailIssue.status = target
    state.detailIssue.isDone = isDoneStatusName(target)
  end
  render()

  Jira.moveIssue(key, target, function(ok, err)
    state.movingKey = nil
    if not ok then
      if rollbackStatus ~= nil then
        local revertedAll = patchIssueStatusInList(allIssues(), key, rollbackStatus)
        local revertedBoard = patchIssueStatusInList(boardIssues(), key, rollbackStatus)
        for _, item in ipairs(revertedAll) do
          if item.key == key then
            item.isDone = rollbackDone
          end
        end
        for _, item in ipairs(revertedBoard) do
          if item.key == key then
            item.isDone = rollbackDone
          end
        end
        noctalia.state.set("issues", revertedAll)
        noctalia.state.set("board_issues", revertedBoard)
        if state.detailIssue ~= nil and state.detailIssue.key == key then
          state.detailIssue.status = rollbackStatus
          state.detailIssue.isDone = rollbackDone
        end
      end
      notifyErr(err or "Failed to transition issue.")
      render()
      return
    end

    notifyInfo(noctalia.tr("status.moved", { key = key, status = target }))
    triggerRefresh()
    if state.openKey == key then
      refreshDetail(key)
    else
      render()
    end
  end)
end

-- Named global callback required by ui.dropZone's onDrop
function onIssueDropped(issueKey, targetStatus)
  moveIssue(issueKey, targetStatus)
end

local function pickDefaultTeamId(teams, sprintLabel)
  -- First, prefer a team whose name appears in the selected sprint name (e.g. "ViDAR Gimbal | 2026 S25").
  if type(sprintLabel) == "string" and sprintLabel ~= "" then
    local lowerSprint = string.lower(sprintLabel)
    for _, t in ipairs(teams) do
      if type(t.name) == "string" and t.name ~= "" and string.find(lowerSprint, string.lower(t.name), 1, true) then
        return t.id
      end
    end
  end

  local teamCustomKey = noctalia.getConfig("team_custom_key")
  if type(teamCustomKey) ~= "string" or noctalia.string.trim(teamCustomKey) == "" then
    teamCustomKey = "team"
  end
  local configuredCustom = noctalia.getConfig("create_custom_fields")
  local configuredTeam = type(configuredCustom) == "table" and configuredCustom[teamCustomKey] or nil

  local candidates = { state.lastTeamId, configuredTeam }
  for _, cand in ipairs(candidates) do
    if type(cand) == "string" and cand ~= "" then
      for _, t in ipairs(teams) do
        if t.id == cand then
          return t.id
        end
      end
    end
  end
  if #teams > 0 then
    return teams[1].id
  end
  return ""
end

local function sprintNameById(sprintId)
  if type(sprintId) ~= "string" or not string.match(sprintId, "^%d+$") then
    return ""
  end
  local sprints = noctalia.state.get("sprints")
  if type(sprints) == "table" then
    for _, s in ipairs(sprints) do
      if s.id == sprintId then
        return s.name
      end
    end
  end
  return "Sprint " .. sprintId
end

local function ensureReleasesLoaded(project)
  local projKey = (type(project) == "string" and project ~= "") and project or "DEFAULT"
  if state.releasesByProject[projKey] ~= nil then
    return
  end
  Jira.listReleases(project, function(list, _err)
    state.releasesByProject[projKey] = list or {}
    if state.openKey ~= nil then
      render()
    end
  end)
end

local actions = {
  openIssue = function(key)
    local base = findIssue(key)
    state.openKey = key
    state.detailIssue = base
    state.sprintMoving = false
    state.releaseSaving = false
    state.teamSaving = false
    state.descMode = "edit"
    state.descDraft = base and base.description or ""
    state.descInputRev += 1
    state.commentDraft = ""
    state.commentInputRev += 1
    ensureReleasesLoaded(base and base.project or string.match(key, "^([A-Za-z0-9_]+)%-"))
    refreshDetail(key)
  end,

  closeDetail = function()
    state.openKey = nil
    state.detailIssue = nil
    state.detailLoading = false
    state.sprintMoving = false
    state.releaseSaving = false
    state.teamSaving = false
    render()
  end,

  closePanel = function()
    panel.close()
  end,

  moveIssue = moveIssue,

  setIssueTeam = function(key, teamId, teamName)
    if state.teamSaving or type(teamId) ~= "string" or teamId == "" then
      return
    end
    local prevTeamId = state.detailIssue and state.detailIssue.teamId or ""
    local prevTeamName = state.detailIssue and state.detailIssue.teamName or ""
    if state.detailIssue ~= nil and state.detailIssue.key == key then
      state.detailIssue.teamId = teamId
      state.detailIssue.teamName = teamName or teamId
    end
    state.teamSaving = true
    render()

    Jira.setIssueTeam(key, teamId, function(ok, err)
      state.teamSaving = false
      if not ok then
        if state.detailIssue ~= nil and state.detailIssue.key == key then
          state.detailIssue.teamId = prevTeamId
          state.detailIssue.teamName = prevTeamName
        end
        notifyErr(err or "Failed to update team.")
        render()
        return
      end
      notifyInfo(noctalia.tr("status.updated_team", { key = key, team = teamName or teamId }))
      triggerRefresh()
      render()
    end)
  end,

  setIssueRelease = function(key, currentReleases, newRelease)
    if state.releaseSaving then
      return
    end
    local prevReleases = state.detailIssue and state.detailIssue.releases or {}
    local target = noctalia.string.trim(tostring(newRelease or ""))
    if state.detailIssue ~= nil and state.detailIssue.key == key then
      state.detailIssue.releases = target ~= "" and { target } or {}
    end
    state.releaseSaving = true
    render()

    Jira.setIssueRelease(key, currentReleases, target, function(ok, err)
      state.releaseSaving = false
      if not ok then
        if state.detailIssue ~= nil and state.detailIssue.key == key then
          state.detailIssue.releases = prevReleases
        end
        notifyErr(err or "Failed to update release.")
        render()
        return
      end
      if target ~= "" then
        notifyInfo(noctalia.tr("status.updated_release", { key = key, release = target }))
      else
        notifyInfo(noctalia.tr("status.cleared_release", { key = key }))
      end
      triggerRefresh()
      if state.openKey == key then
        refreshDetail(key)
      else
        render()
      end
    end)
  end,

  moveIssueToSprint = function(key, sprintId, sprintLabel)
    if state.sprintMoving or type(sprintId) ~= "string" or not string.match(sprintId, "^%d+$") then
      return
    end
    local prevSprintId = state.detailIssue and state.detailIssue.sprintId or ""
    local prevSprintName = state.detailIssue and state.detailIssue.sprintName or ""
    if state.detailIssue ~= nil and state.detailIssue.key == key then
      state.detailIssue.sprintId = sprintId
      state.detailIssue.sprintName = sprintLabel or sprintId
    end
    state.sprintMoving = true
    render()

    Jira.addIssueToSprint(sprintId, key, function(ok, err)
      state.sprintMoving = false
      if not ok then
        if state.detailIssue ~= nil and state.detailIssue.key == key then
          state.detailIssue.sprintId = prevSprintId
          state.detailIssue.sprintName = prevSprintName
        end
        notifyErr(err or "Failed to move issue to sprint.")
        render()
        return
      end
      notifyInfo(noctalia.tr("status.moved_sprint", { key = key, sprint = sprintLabel or sprintId }))
      triggerRefresh()
      if state.openKey == key then
        refreshDetail(key)
      else
        render()
      end
    end)
  end,

  toggleDescMode = function()
    state.descMode = (state.descMode == "preview") and "edit" or "preview"
    render()
  end,

  onDescChange = function(text)
    state.descDraft = text
  end,

  saveDescription = function(key, text)
    if state.detailSaving then
      return
    end
    state.detailSaving = true
    render()

    Jira.editDescription(key, text or "", function(ok, err)
      state.detailSaving = false
      if not ok then
        notifyErr(err or "Failed to update description.")
        render()
        return
      end
      notifyInfo(noctalia.tr("status.saved_desc"))
      triggerRefresh()
      if state.openKey == key then
        refreshDetail(key)
      else
        render()
      end
    end)
  end,

  onCommentChange = function(text)
    state.commentDraft = text
    render()
  end,

  addComment = function(key, text)
    local trimmed = noctalia.string.trim(text or "")
    if trimmed == "" or state.commentSaving then
      return
    end
    state.commentSaving = true
    render()

    Jira.addComment(key, trimmed, function(ok, err)
      state.commentSaving = false
      if not ok then
        notifyErr(err or "Failed to add comment.")
        render()
        return
      end
      state.commentDraft = ""
      state.commentInputRev += 1
      notifyInfo(noctalia.tr("status.added_comment"))
      if state.openKey == key then
        refreshDetail(key)
      else
        render()
      end
    end)
  end,

  openInBrowser = function(key)
    if not Jira.openInBrowser(key) then
      notifyErr(noctalia.tr("status.missing_cli"))
    end
  end,

  copyKey = function(key)
    if type(key) ~= "string" or key == "" then
      return
    end
    noctalia.copyToClipboard(key, "text/plain")
    notifyInfo(noctalia.tr("status.copied_key", { key = key }))
  end,

  copyLink = function(key)
    Jira.getIssueUrl(key, function(url, err)
      if err ~= nil or url == nil then
        notifyErr(err or "Could not resolve issue URL.")
        return
      end
      noctalia.copyToClipboard(url, "text/plain")
      notifyInfo(noctalia.tr("status.copied_link", { key = key }))
    end)
  end,

  beginAddTicket = function()
    local selectedSprint = noctalia.state.get("selected_sprint")
    local numericSprint = (type(selectedSprint) == "string" and string.match(selectedSprint, "^%d+$")) and selectedSprint or nil
    local sprintLabel = numericSprint and sprintNameById(numericSprint) or ""
    local teams = allKnownTeams()

    state.addingTicket = true
    state.addDraft = ""
    state.addInputRev += 1
    state.createIssueType = noctalia.getConfig("default_issue_type") or "Task"
    state.createSprintId = numericSprint
    state.createSprintLabel = sprintLabel
    state.createTeams = teams
    state.createTeamId = pickDefaultTeamId(teams, sprintLabel)
    render()

    -- `jira issue list --raw` strips customfield_*, but `jira issue view --raw`
    -- returns the verbatim Jira API JSON including Team. Sample a board issue to
    -- auto-discover the sprint's team if not already known.
    local boardList = boardIssues()
    if #boardList > 0 and type(boardList[1].key) == "string" and boardList[1].key ~= "" then
      Jira.viewIssue(boardList[1].key, function(fullIssue, _err)
        if fullIssue == nil or type(fullIssue.teamId) ~= "string" or fullIssue.teamId == "" then
          return
        end
        recordDiscoveredTeam(fullIssue.teamId, fullIssue.teamName)
        if not state.addingTicket then
          return
        end
        local updated = allKnownTeams()
        state.createTeams = updated
        if state.createTeamId == "" then
          state.createTeamId = fullIssue.teamId
        end
        render()
      end)
    end
  end,

  cancelAddTicket = function()
    state.addingTicket = false
    state.addDraft = ""
    state.addInputRev += 1
    render()
  end,

  onAddDraftChange = function(text)
    state.addDraft = text
    render()
  end,

  onCreateTypeChange = function(text)
    state.createIssueType = text
  end,

  onCreateTeamChange = function(teamId)
    state.createTeamId = teamId
    render()
  end,

  createTicket = function(summaryText)
    local summary = noctalia.string.trim(summaryText or "")
    if summary == "" or state.creatingTicket then
      return
    end
    state.creatingTicket = true
    render()

    local issueType = noctalia.string.trim(state.createIssueType or "")
    if issueType == "" then
      issueType = noctalia.getConfig("default_issue_type") or "Task"
    end

    local customFields = {}
    local configuredCustom = noctalia.getConfig("create_custom_fields")
    if type(configuredCustom) == "table" then
      for k, v in pairs(configuredCustom) do
        customFields[k] = v
      end
    end

    local teamCustomKey = noctalia.getConfig("team_custom_key")
    if type(teamCustomKey) ~= "string" or noctalia.string.trim(teamCustomKey) == "" then
      teamCustomKey = "team"
    else
      teamCustomKey = noctalia.string.trim(teamCustomKey)
    end

    if type(state.createTeamId) == "string" and state.createTeamId ~= "" then
      customFields[teamCustomKey] = state.createTeamId
      state.lastTeamId = state.createTeamId
      Prefs.patch({ last_team_id = state.createTeamId })
    end

    local targetSprint = state.createSprintId

    Jira.getMe(function(meLogin, _meErr)
      Jira.createIssue(summary, issueType, meLogin, customFields, function(newKey, err)
        if err ~= nil or newKey == nil then
          state.creatingTicket = false
          notifyErr(err or "Failed to create ticket.")
          render()
          return
        end

        if type(targetSprint) == "string" and string.match(targetSprint, "^%d+$") then
          Jira.addIssueToSprint(targetSprint, newKey, function(addedOk, addErr)
            state.creatingTicket = false
            state.addingTicket = false
            state.addDraft = ""
            state.addInputRev += 1
            if not addedOk then
              notifyErr(noctalia.tr("status.created", { key = newKey }) .. " (sprint add failed: " .. tostring(addErr) .. ")")
            else
              notifyInfo(noctalia.tr("status.created_in_sprint", { key = newKey }))
            end
            triggerRefresh()
            render()
          end)
        else
          state.creatingTicket = false
          state.addingTicket = false
          state.addDraft = ""
          state.addInputRev += 1
          notifyInfo(noctalia.tr("status.created", { key = newKey }))
          triggerRefresh()
          render()
        end
      end)
    end)
  end,
}

local function syncErrorBanner(syncErr)
  if type(syncErr) ~= "string" or syncErr == "" then
    return nil
  end

  return ui.row({
    gap = 8,
    align = "center",
    paddingH = 12,
    paddingV = 6,
    radius = 8,
    fill = "error/0.18",
  }, {
    ui.glyph({
      name = "alert-circle",
      size = 15,
      color = "error",
    }),
    ui.label({
      text = syncErr,
      fontSize = 12,
      color = "error",
      maxWidth = 1150,
      maxLines = 2,
      flexGrow = 1,
    }),
  })
end

local function buildBoardPicker()
  if state.view ~= "board" or noctalia.getConfig("show_board_switcher") ~= true then
    return nil
  end
  local boards = noctalia.state.get("boards")
  if type(boards) ~= "table" or #boards <= 1 then
    return nil
  end

  local selectedId = noctalia.state.get("selected_board_id")
  if type(selectedId) ~= "string" or selectedId == "" then
    selectedId = "DEFAULT"
  end

  local labels = { noctalia.tr("filter.default_board") }
  local ids = { "DEFAULT" }
  local selectedIndex = 0

  for _, b in ipairs(boards) do
    local label = b.name
    if type(b.boardType) == "string" and b.boardType ~= "" then
      label = b.name .. " (" .. b.boardType .. ")"
    end
    labels[#labels + 1] = label
    ids[#ids + 1] = b.id
    if b.id == selectedId then
      selectedIndex = #ids - 1
    end
  end

  return ui.select({
    key = "board-select",
    options = labels,
    selectedIndex = selectedIndex,
    controlSize = "sm",
    width = 210,
    onChange = function(idx)
      local luaIndex = (tonumber(idx) or 0) + 1
      local picked = ids[luaIndex]
      if picked ~= nil and picked ~= selectedId then
        noctalia.state.set("selected_board_id", picked)
      end
    end,
  })
end

local function buildSprintPicker()
  if state.view ~= "board" then
    return nil
  end
  local sprints = noctalia.state.get("sprints")
  if type(sprints) ~= "table" or #sprints == 0 then
    return nil
  end

  local selectedId = noctalia.state.get("selected_sprint") or "ALL"
  local labels = {}
  local ids = {}
  local selectedIndex = 0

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
    if s.id == selectedId then
      selectedIndex = #ids - 1
    end
  end

  labels[#labels + 1] = noctalia.tr("filter.all_sprints")
  ids[#ids + 1] = "ALL"
  if selectedId == "ALL" then
    selectedIndex = #ids - 1
  end

  return ui.select({
    key = "sprint-select",
    options = labels,
    selectedIndex = selectedIndex,
    controlSize = "sm",
    width = 250,
    onChange = function(idx)
      local luaIndex = (tonumber(idx) or 0) + 1
      local picked = ids[luaIndex]
      if picked ~= nil and picked ~= selectedId then
        noctalia.state.set("selected_sprint", picked)
      end
    end,
  })
end

render = function()
  if not isOpen then
    return
  end

  local issues = activeViewIssues()
  local syncErr = noctalia.state.get("error")
  local loading = noctalia.state.get("loading") == true
  local updatedAt = noctalia.state.get("updated_at") or ""
  local showDone = showDoneEnabled()
  local configuredColumns = noctalia.getConfig("board_columns") or { "To Do", "In Progress", "In Review", "Done" }
  local configuredDone = noctalia.getConfig("done_columns") or { "Done", "Closed", "Resolved", "Cancelled" }
  local banner = syncErrorBanner(syncErr)

  if state.openKey ~= nil then
    local detailIssue = state.detailIssue or findIssue(state.openKey) or {
      key = state.openKey,
      summary = "",
      status = "",
      priority = "",
      issueType = "",
      assignee = "",
      releases = {},
      teamName = "",
      sprintId = "",
      sprintName = "",
      updated = "",
      description = "",
      comments = {},
    }

    local sprints = noctalia.state.get("sprints")
    local projKey = (type(detailIssue.project) == "string" and detailIssue.project ~= "") and detailIssue.project or "DEFAULT"
    local releases = state.releasesByProject[projKey] or {}
    local teams = allKnownTeams()
    local children = {}
    if banner ~= nil then
      children[#children + 1] = banner
    end
    children[#children + 1] = DetailView.render(detailIssue, sprints, releases, teams, state, actions)
    panel.render(ui.column({ padding = 16, gap = 12, flexGrow = 1 }, children))
    return
  end

  if state.addingTicket then
    local children = {}
    if banner ~= nil then
      children[#children + 1] = banner
    end
    children[#children + 1] = CreateDialog.render(state, actions)
    panel.render(ui.column({ padding = 16, gap = 12, flexGrow = 1 }, children))
    return
  end

  local projects = collectProjects(issues)
  if state.projectFilter ~= "ALL" then
    local stillPresent = false
    for _, p in ipairs(projects) do
      if p == state.projectFilter then
        stillPresent = true
        break
      end
    end
    if not stillPresent then
      state.projectFilter = "ALL"
    end
  end

  local filtered = filterIssues(issues)

  local filterPills = {}
  if #projects > 1 then
    filterPills[#filterPills + 1] = ui.button({
      key = "proj-ALL",
      text = noctalia.tr("filter.all") .. " (" .. tostring(#filtered) .. ")",
      controlSize = "sm",
      variant = state.projectFilter == "ALL" and "primary" or "ghost",
      onClick = function()
        state.projectFilter = "ALL"
        render()
      end,
    })
    for _, proj in ipairs(projects) do
      filterPills[#filterPills + 1] = ui.button({
        key = "proj-" .. proj,
        text = proj,
        controlSize = "sm",
        variant = state.projectFilter == proj and "primary" or "ghost",
        onClick = function()
          state.projectFilter = proj
          render()
        end,
      })
    end
  end

  local header = ui.row({ gap = 10, align = "center" }, {
    ui.glyph({ name = "layout-kanban", size = 18, color = "primary" }),
    ui.label({
      text = noctalia.tr("app.title"),
      fontSize = 15,
      fontWeight = "bold",
      color = "on_surface",
    }),
    ui.row({ gap = 4, align = "center", padding = 2, radius = 8, fill = "surface_container/0.6" }, {
      ui.button({
        glyph = "list",
        text = noctalia.tr("view.list"),
        controlSize = "sm",
        variant = state.view == "list" and "primary" or "ghost",
        onClick = function()
          state.view = "list"
          Prefs.patch({ view = "list" })
          render()
        end,
      }),
      ui.button({
        glyph = "layout-kanban",
        text = noctalia.tr("view.board"),
        controlSize = "sm",
        variant = state.view == "board" and "primary" or "ghost",
        onClick = function()
          state.view = "board"
          Prefs.patch({ view = "board" })
          render()
        end,
      }),
    }),
    ui.spacer({ flexGrow = 1 }),
    ui.input({
      key = "search-input",
      value = state.query,
      placeholder = noctalia.tr("filter.search_placeholder"),
      controlSize = "sm",
      width = 280,
      onChange = function(text)
        state.query = text
        render()
      end,
    }),
    ui.button({
      glyph = "refresh",
      variant = "ghost",
      controlSize = "sm",
      tooltip = noctalia.tr("action.refresh"),
      enabled = not loading,
      onClick = triggerRefresh,
    }),
    ui.button({
      glyph = "settings",
      variant = "ghost",
      controlSize = "sm",
      tooltip = noctalia.tr("action.settings"),
      onClick = function()
        noctalia.openSettings()
      end,
    }),
    ui.button({
      glyph = "close",
      variant = "ghost",
      controlSize = "sm",
      tooltip = noctalia.tr("action.close"),
      onClick = function()
        panel.close()
      end,
    }),
  })

  local subBarChildren = {}
  if #filterPills > 0 then
    subBarChildren[#subBarChildren + 1] = ui.row({ gap = 4, align = "center" }, filterPills)
  end

  subBarChildren[#subBarChildren + 1] = ui.label({
    text = loading and noctalia.tr("status.loading") or (updatedAt ~= "" and ("Updated " .. updatedAt) or ""),
    fontSize = 11,
    color = "on_surface_variant",
  })
  subBarChildren[#subBarChildren + 1] = ui.spacer({ flexGrow = 1 })

  local boardPicker = buildBoardPicker()
  if boardPicker ~= nil then
    subBarChildren[#subBarChildren + 1] = boardPicker
  end

  local sprintPicker = buildSprintPicker()
  if sprintPicker ~= nil then
    subBarChildren[#subBarChildren + 1] = sprintPicker
  end

  subBarChildren[#subBarChildren + 1] = ui.button({
    glyph = showDone and "circle-check" or "circle",
    text = noctalia.tr("filter.show_done"),
    controlSize = "sm",
    variant = showDone and "secondary" or "ghost",
    onClick = function()
      noctalia.state.set(showDoneKey(), not showDone)
    end,
  })

  local subBar = ui.row({ gap = 8, align = "center" }, subBarChildren)
  local cardPrefs = resolveCardPrefs()

  local body
  if state.view == "board" then
    body = BoardView.render(filtered, configuredColumns, configuredDone, showDone, cardPrefs, state, actions)
  else
    body = ListView.render(filtered, buildListBoardContext(), state, actions)
  end

  local rootChildren = { header, subBar }
  if banner ~= nil then
    rootChildren[#rootChildren + 1] = banner
  end
  rootChildren[#rootChildren + 1] = body

  panel.render(ui.column({ padding = 16, gap = 12, flexGrow = 1 }, rootChildren))
end

noctalia.state.watch("issues", render)
noctalia.state.watch("board_issues", render)
noctalia.state.watch("boards", render)
noctalia.state.watch("selected_board_id", render)
noctalia.state.watch("sprints", render)
noctalia.state.watch("selected_sprint", render)
noctalia.state.watch("show_done_list", render)
noctalia.state.watch("show_done_board", render)
noctalia.state.watch("error", render)
noctalia.state.watch("loading", render)
noctalia.state.watch("updated_at", render)

function onOpen(_context)
  isOpen = true
  render()
end

function onClose()
  isOpen = false
end

function onConfigChanged()
  render()
end
