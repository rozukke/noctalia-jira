--!nonstrict
local Jira = require("./lib/jira.luau")
local Prefs = require("./lib/prefs.luau")
local ListView = require("./views/list.luau")
local BoardView = require("./views/board.luau")
local DetailView = require("./views/detail.luau")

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
  commentSaving = false,
  movingKey = nil,
  descMode = "edit",
  descDraft = "",
  descInputRev = 0,
  commentDraft = "",
  commentInputRev = 0,
  customMoveDraft = "",
  moveInputRev = 0,
  addingTicket = false,
  creatingTicket = false,
  addDraft = "",
  addInputRev = 0,
}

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

    state.customMoveDraft = ""
    state.moveInputRev += 1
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

local actions = {
  openIssue = function(key)
    local base = findIssue(key)
    state.openKey = key
    state.detailIssue = base
    state.descMode = "edit"
    state.descDraft = base and base.description or ""
    state.descInputRev += 1
    state.commentDraft = ""
    state.commentInputRev += 1
    state.customMoveDraft = ""
    state.moveInputRev += 1
    refreshDetail(key)
  end,

  closeDetail = function()
    state.openKey = nil
    state.detailIssue = nil
    state.detailLoading = false
    render()
  end,

  closePanel = function()
    panel.close()
  end,

  moveIssue = moveIssue,

  onCustomMoveChange = function(text)
    state.customMoveDraft = text
    render()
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
    state.addingTicket = true
    state.addDraft = ""
    state.addInputRev += 1
    render()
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

  createTicket = function(summaryText)
    local summary = noctalia.string.trim(summaryText or "")
    if summary == "" or state.creatingTicket then
      return
    end
    state.creatingTicket = true
    render()

    local issueType = noctalia.getConfig("default_issue_type") or "Task"
    local customFields = noctalia.getConfig("create_custom_fields")
    local selectedSprint = noctalia.state.get("selected_sprint")

    Jira.getMe(function(meLogin, _meErr)
      Jira.createIssue(summary, issueType, meLogin, customFields, function(newKey, err)
        if err ~= nil or newKey == nil then
          state.creatingTicket = false
          notifyErr(err or "Failed to create ticket.")
          render()
          return
        end

        if type(selectedSprint) == "string" and string.match(selectedSprint, "^%d+$") then
          Jira.addIssueToSprint(selectedSprint, newKey, function(addedOk, addErr)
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
      updated = "",
      description = "",
      comments = {},
    }

    local children = {}
    if banner ~= nil then
      children[#children + 1] = banner
    end
    children[#children + 1] = DetailView.render(detailIssue, configuredColumns, state, actions)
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

  local filterPills = {
    ui.button({
      key = "proj-ALL",
      text = noctalia.tr("filter.all") .. " (" .. tostring(#filtered) .. ")",
      controlSize = "sm",
      variant = state.projectFilter == "ALL" and "primary" or "ghost",
      onClick = function()
        state.projectFilter = "ALL"
        render()
      end,
    }),
  }
  if #projects > 1 then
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
      glyph = "close",
      variant = "ghost",
      controlSize = "sm",
      tooltip = noctalia.tr("action.close"),
      onClick = function()
        panel.close()
      end,
    }),
  })

  local subBarChildren = {
    ui.row({ gap = 4, align = "center", flexGrow = 1 }, filterPills),
    ui.label({
      text = loading and noctalia.tr("status.loading") or (updatedAt ~= "" and ("Updated " .. updatedAt) or ""),
      fontSize = 11,
      color = "on_surface_variant",
    }),
  }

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

  local body
  if state.view == "board" then
    body = BoardView.render(filtered, configuredColumns, configuredDone, state, actions)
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
