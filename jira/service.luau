--!nonstrict
local Jira = require("./lib/jira.luau")
local Prefs = require("./lib/prefs.luau")

local fetchingAll = false
local fetchingBoard = false
local lastFetchMs = 0

local prefs = Prefs.load()
local showDoneList = prefs.show_done_list == true
local showDoneBoard = prefs.show_done_board == true
local selectedSprint = (type(prefs.sprint_id) == "string" and string.match(prefs.sprint_id, "^%d+$")) and prefs.sprint_id or nil
local userPickedAll = false

noctalia.state.set("show_done_list", showDoneList)
noctalia.state.set("show_done_board", showDoneBoard)
if selectedSprint ~= nil then
  noctalia.state.set("selected_sprint", selectedSprint)
end

local function refreshIntervalMs()
  local seconds = tonumber(noctalia.getConfig("refresh_interval")) or 120
  return math.max(15, seconds) * 1000
end

local function updateLoading()
  noctalia.state.set("loading", fetchingAll or fetchingBoard)
end

local function resolveSelectedSprint(sprints)
  if userPickedAll and selectedSprint == "ALL" then
    return "ALL"
  end

  if type(selectedSprint) == "string" and string.match(selectedSprint, "^%d+$") then
    for _, s in ipairs(sprints) do
      if s.id == selectedSprint and s.state ~= "closed" then
        return selectedSprint
      end
    end
  end

  -- Default to the current active sprint when available.
  for _, s in ipairs(sprints) do
    if s.state == "active" then
      return s.id
    end
  end

  -- Keep a previously selected closed sprint if no active sprint exists.
  if type(selectedSprint) == "string" and string.match(selectedSprint, "^%d+$") then
    for _, s in ipairs(sprints) do
      if s.id == selectedSprint then
        return selectedSprint
      end
    end
  end

  return "ALL"
end

local function fetchBoardIssues()
  local sprintId = selectedSprint or "ALL"
  if sprintId == "ALL" and showDoneBoard == showDoneList then
    local allIssues = noctalia.state.get("issues")
    if type(allIssues) == "table" then
      noctalia.state.set("board_issues", allIssues)
    end
    return
  end

  if fetchingBoard then
    return
  end
  fetchingBoard = true
  updateLoading()

  local baseJql = noctalia.getConfig("jql")
  local maxResults = noctalia.getConfig("max_results")
  local jql = Jira.buildJql(baseJql, {
    showDone = showDoneBoard,
    sprintId = (sprintId ~= "ALL") and sprintId or nil,
  })

  local started = Jira.listIssues(jql, maxResults, function(issues, err)
    fetchingBoard = false
    updateLoading()
    if err ~= nil then
      noctalia.state.set("error", err)
      return
    end
    noctalia.state.set("error", "")
    noctalia.state.set("board_issues", issues)
    noctalia.state.set("updated_at", os.date("%H:%M:%S"))
  end)

  if not started then
    fetchingBoard = false
    updateLoading()
  end
end

local function fetchAllIssues()
  if fetchingAll then
    return
  end
  fetchingAll = true
  lastFetchMs = noctalia.nowMs()
  updateLoading()

  local baseJql = noctalia.getConfig("jql")
  local maxResults = noctalia.getConfig("max_results")
  local jql = Jira.buildJql(baseJql, { showDone = showDoneList })

  local started = Jira.listIssues(jql, maxResults, function(issues, err)
    fetchingAll = false
    updateLoading()
    if err ~= nil then
      noctalia.state.set("error", err)
      return
    end
    noctalia.state.set("error", "")
    noctalia.state.set("issues", issues)
    if (selectedSprint or "ALL") == "ALL" and showDoneBoard == showDoneList then
      noctalia.state.set("board_issues", issues)
    end
    noctalia.state.set("updated_at", os.date("%H:%M:%S"))
  end)

  if not started then
    fetchingAll = false
    updateLoading()
  end
end

local function fetchNow()
  lastFetchMs = noctalia.nowMs()
  fetchAllIssues()

  Jira.listSprints(function(sprints, _err)
    noctalia.state.set("sprints", sprints)
    local resolved = resolveSelectedSprint(sprints)
    if resolved ~= selectedSprint then
      selectedSprint = resolved
      noctalia.state.set("selected_sprint", resolved)
      if string.match(resolved, "^%d+$") then
        Prefs.patch({ sprint_id = resolved })
      end
    else
      noctalia.state.set("selected_sprint", resolved)
    end
    fetchBoardIssues()
  end)
end

noctalia.state.watch("refresh_nonce", function(val)
  if val ~= nil then
    fetchNow()
  end
end)

noctalia.state.watch("selected_sprint", function(val)
  if type(val) == "string" and val ~= "" and val ~= selectedSprint then
    selectedSprint = val
    userPickedAll = (val == "ALL")
    if string.match(val, "^%d+$") then
      Prefs.patch({ sprint_id = val })
    end
    fetchBoardIssues()
  end
end)

noctalia.state.watch("show_done_list", function(val)
  local nextVal = val == true
  if nextVal ~= showDoneList then
    showDoneList = nextVal
    Prefs.patch({ show_done_list = nextVal })
    fetchAllIssues()
  end
end)

noctalia.state.watch("show_done_board", function(val)
  local nextVal = val == true
  if nextVal ~= showDoneBoard then
    showDoneBoard = nextVal
    Prefs.patch({ show_done_board = nextVal })
    fetchBoardIssues()
  end
end)

noctalia.setUpdateInterval(5000)

function update()
  if lastFetchMs == 0 or (noctalia.nowMs() - lastFetchMs) >= refreshIntervalMs() then
    fetchNow()
  end
end

function onConfigChanged()
  fetchNow()
end

function onResume()
  fetchNow()
end

function onIpc(event, _payload)
  if event == "refresh" then
    fetchNow()
  end
end

fetchNow()
