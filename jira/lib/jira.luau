--!nonstrict
local Jira = {}

local function stripAnsi(str)
  if type(str) ~= "string" then
    return ""
  end
  local cleaned = string.gsub(str, "\27%[[%d;]*[A-Za-z]", "")
  return noctalia.string.trim(cleaned)
end

function Jira.cleanError(result)
  if result == nil then
    return "Failed to start jira command."
  end
  if result.timedOut then
    return "jira command timed out."
  end
  local errText = stripAnsi(result.stderr)
  if errText == "" then
    errText = stripAnsi(result.stdout)
  end
  if errText == "" then
    return string.format("jira exited with code %d", tonumber(result.exitCode) or -1)
  end
  return errText
end

-- Extracts readable text/markdown from either a plain string (Jira v2)
-- or an Atlassian Document Format (ADF) table (Jira Cloud v3).
local function extractAdf(node, listDepth)
  if node == nil then
    return ""
  end
  if type(node) == "string" then
    return node
  end
  if type(node) ~= "table" then
    return tostring(node)
  end

  local nodeType = node.type
  local depth = listDepth or 0

  if nodeType == "text" then
    local text = tostring(node.text or "")
    if type(node.marks) == "table" then
      for _, mark in ipairs(node.marks) do
        if type(mark) == "table" then
          if mark.type == "code" then
            text = "`" .. text .. "`"
          elseif mark.type == "strong" then
            text = "**" .. text .. "**"
          elseif mark.type == "em" then
            text = "*" .. text .. "*"
          elseif mark.type == "link" and type(mark.attrs) == "table" and mark.attrs.href then
            text = "[" .. text .. "](" .. tostring(mark.attrs.href) .. ")"
          end
        end
      end
    end
    return text
  elseif nodeType == "hardBreak" then
    return "\n"
  elseif nodeType == "mention" then
    if type(node.attrs) == "table" and node.attrs.text then
      return tostring(node.attrs.text)
    end
    return "@user"
  elseif nodeType == "inlineCard" then
    if type(node.attrs) == "table" and node.attrs.url then
      return tostring(node.attrs.url)
    end
    return ""
  elseif nodeType == "emoji" then
    if type(node.attrs) == "table" and node.attrs.shortName then
      return tostring(node.attrs.shortName)
    end
    return ""
  elseif nodeType == "rule" then
    return "---"
  end

  local children = node.content
  if type(children) ~= "table" then
    return ""
  end

  if nodeType == "paragraph" then
    local parts = {}
    for _, child in ipairs(children) do
      parts[#parts + 1] = extractAdf(child, depth)
    end
    return table.concat(parts, "")
  elseif nodeType == "heading" then
    local level = 2
    if type(node.attrs) == "table" and type(node.attrs.level) == "number" then
      level = math.clamp(math.floor(node.attrs.level), 1, 6)
    end
    local parts = {}
    for _, child in ipairs(children) do
      parts[#parts + 1] = extractAdf(child, depth)
    end
    return string.rep("#", level) .. " " .. table.concat(parts, "")
  elseif nodeType == "codeBlock" then
    local lang = ""
    if type(node.attrs) == "table" and node.attrs.language then
      lang = tostring(node.attrs.language)
    end
    local parts = {}
    for _, child in ipairs(children) do
      parts[#parts + 1] = extractAdf(child, depth)
    end
    return "```" .. lang .. "\n" .. table.concat(parts, "") .. "\n```"
  elseif nodeType == "blockquote" then
    local lines = {}
    for _, child in ipairs(children) do
      local text = extractAdf(child, depth)
      for line in string.gmatch(text .. "\n", "(.-)\n") do
        lines[#lines + 1] = "> " .. line
      end
    end
    return table.concat(lines, "\n")
  elseif nodeType == "bulletList" or nodeType == "orderedList" then
    local items = {}
    local indent = string.rep("  ", depth)
    for idx, child in ipairs(children) do
      local bullet = nodeType == "orderedList" and (tostring(idx) .. ". ") or "- "
      local itemText = extractAdf(child, depth + 1)
      items[#items + 1] = indent .. bullet .. noctalia.string.trim(itemText)
    end
    return table.concat(items, "\n")
  elseif nodeType == "listItem" then
    local parts = {}
    for _, child in ipairs(children) do
      local text = extractAdf(child, depth)
      if text ~= "" then
        parts[#parts + 1] = text
      end
    end
    return table.concat(parts, "\n")
  elseif nodeType == "table" or nodeType == "tableRow" or nodeType == "tableCell" or nodeType == "tableHeader" then
    local parts = {}
    local sep = (nodeType == "tableRow") and " | " or "\n"
    for _, child in ipairs(children) do
      local text = extractAdf(child, depth)
      if text ~= "" then
        parts[#parts + 1] = text
      end
    end
    return table.concat(parts, sep)
  else
    local blocks = {}
    for _, child in ipairs(children) do
      local text = extractAdf(child, depth)
      if text ~= "" then
        blocks[#blocks + 1] = text
      end
    end
    return table.concat(blocks, "\n\n")
  end
end

function Jira.extractText(raw)
  return noctalia.string.trim(extractAdf(raw, 0))
end

function Jira.shortDate(iso)
  if type(iso) ~= "string" or iso == "" then
    return ""
  end
  local datePart, timePart = string.match(iso, "^(%d%d%d%d%-%d%d%-%d%d)[T ](%d%d:%d%d)")
  if datePart and timePart then
    return datePart .. " " .. timePart
  end
  return string.sub(iso, 1, 16)
end

local function projectFromKey(key)
  local proj = string.match(key or "", "^([A-Za-z0-9_]+)%-")
  return proj or "OTHER"
end

local function extractReleases(fields)
  local releases = {}
  local seen = {}
  if type(fields.fixVersions) == "table" then
    for _, v in ipairs(fields.fixVersions) do
      if type(v) == "table" and type(v.name) == "string" then
        local name = noctalia.string.trim(v.name)
        if name ~= "" and not seen[name] then
          seen[name] = true
          releases[#releases + 1] = name
        end
      end
    end
  end
  return releases
end

local function extractLabels(fields)
  local labels = {}
  if type(fields.labels) == "table" then
    for _, l in ipairs(fields.labels) do
      local trimmed = noctalia.string.trim(tostring(l or ""))
      if trimmed ~= "" then
        labels[#labels + 1] = trimmed
      end
    end
  end
  return labels
end

local function extractTeamFromTable(val)
  if type(val) ~= "table" then
    return nil, nil
  end
  local id = val.id
  local name = val.name or val.title
  if type(id) == "string" and id ~= "" and type(name) == "string" and name ~= "" then
    return noctalia.string.trim(id), noctalia.string.trim(name)
  end
  return nil, nil
end

local function extractTeam(fields)
  for k, v in pairs(fields) do
    if type(k) == "string" and string.sub(k, 1, 12) == "customfield_" and type(v) == "table" and v.isShared ~= nil then
      local id, name = extractTeamFromTable(v)
      if id ~= nil then
        return id, name
      end
    end
  end

  return "", ""
end

local function extractSprintFromList(list)
  local best = nil
  local rank = { active = 1, future = 2, closed = 3 }
  local bestRank = 99
  for _, entry in ipairs(list) do
    if type(entry) == "table" and entry.id ~= nil and type(entry.name) == "string" and type(entry.state) == "string" then
      local st = string.lower(entry.state)
      local r = rank[st] or 9
      local idNum = tonumber(entry.id) or 0
      local bestIdNum = best and (tonumber(best.id) or 0) or -1
      if r < bestRank or (r == bestRank and idNum > bestIdNum) then
        best = entry
        bestRank = r
      end
    end
  end
  if best ~= nil then
    return tostring(best.id), noctalia.string.trim(best.name)
  end
  return nil, nil
end

local function extractSprint(fields)
  if type(fields.sprint) == "table" and fields.sprint.id ~= nil and type(fields.sprint.name) == "string" then
    return tostring(fields.sprint.id), noctalia.string.trim(fields.sprint.name)
  end
  if type(fields.customfield_10020) == "table" then
    local id, name = extractSprintFromList(fields.customfield_10020)
    if id ~= nil then
      return id, name
    end
  end
  for k, v in pairs(fields) do
    if type(k) == "string" and string.sub(k, 1, 12) == "customfield_" and type(v) == "table" and #v > 0 then
      local first = v[1]
      if type(first) == "table" and first.boardId ~= nil and first.id ~= nil and type(first.name) == "string" then
        local id, name = extractSprintFromList(v)
        if id ~= nil then
          return id, name
        end
      end
    end
  end
  return "", ""
end

function Jira.extractTeamsFromIssues(issues)
  local counts = {}
  local names = {}
  if type(issues) == "table" then
    for _, issue in ipairs(issues) do
      if type(issue) == "table" and type(issue.teamId) == "string" and issue.teamId ~= "" and type(issue.teamName) == "string" and issue.teamName ~= "" then
        counts[issue.teamId] = (counts[issue.teamId] or 0) + 1
        names[issue.teamId] = issue.teamName
      end
    end
  end
  local list = {}
  for id, name in pairs(names) do
    list[#list + 1] = { id = id, name = name, count = counts[id] or 0 }
  end
  table.sort(list, function(a, b)
    if a.count ~= b.count then
      return a.count > b.count
    end
    return string.lower(a.name) < string.lower(b.name)
  end)
  return list
end

function Jira.normalizeIssue(raw)
  if type(raw) ~= "table" then
    return nil
  end
  local key = tostring(raw.key or "")
  if key == "" then
    return nil
  end
  local fields = type(raw.fields) == "table" and raw.fields or {}
  local status = ""
  local statusCategory = ""
  if type(fields.status) == "table" then
    status = tostring(fields.status.name or "")
    if type(fields.status.statusCategory) == "table" then
      statusCategory = string.lower(tostring(fields.status.statusCategory.key or ""))
    end
  end
  if status == "" then
    status = "Unknown"
  end
  local isDone = (statusCategory == "done")
  if statusCategory == "" then
    local sl = string.lower(status)
    isDone = (sl == "done" or sl == "closed" or sl == "resolved")
  end
  local priority = type(fields.priority) == "table" and tostring(fields.priority.name or "") or ""
  local issueType = ""
  if type(fields.issueType) == "table" and fields.issueType.name then
    issueType = tostring(fields.issueType.name)
  elseif type(fields.issuetype) == "table" and fields.issuetype.name then
    issueType = tostring(fields.issuetype.name)
  end
  local assignee = type(fields.assignee) == "table" and tostring(fields.assignee.displayName or "") or ""
  local comments = {}
  if type(fields.comment) == "table" and type(fields.comment.comments) == "table" then
    for _, c in ipairs(fields.comment.comments) do
      if type(c) == "table" then
        local author = ""
        if type(c.author) == "table" then
          author = tostring(c.author.displayName or c.author.name or "")
        end
        comments[#comments + 1] = {
          id = tostring(c.id or tostring(#comments + 1)),
          author = author ~= "" and author or "Unknown",
          created = Jira.shortDate(c.created),
          body = Jira.extractText(c.body),
        }
      end
    end
  end

  local teamId, teamName = extractTeam(fields)
  local sprintId, sprintName = extractSprint(fields)

  return {
    key = key,
    project = projectFromKey(key),
    summary = tostring(fields.summary or ""),
    status = status,
    statusCategory = statusCategory,
    isDone = isDone,
    priority = priority,
    issueType = issueType,
    assignee = assignee,
    releases = extractReleases(fields),
    labels = extractLabels(fields),
    teamId = teamId,
    teamName = teamName,
    sprintId = sprintId,
    sprintName = sprintName,
    updated = Jira.shortDate(fields.updated),
    description = Jira.extractText(fields.description),
    comments = comments,
  }
end

function Jira.buildJql(baseJql, opts)
  local options = opts or {}
  local raw = noctalia.string.trim(tostring(baseJql or ""))
  local orderClause = ""
  local filterPart = raw

  local orderStart = string.find(string.lower(raw), "%s+order%s+by%s+")
  if orderStart ~= nil then
    filterPart = noctalia.string.trim(string.sub(raw, 1, orderStart - 1))
    orderClause = " " .. noctalia.string.trim(string.sub(raw, orderStart))
  end

  local clauses = {}
  if filterPart ~= "" then
    clauses[#clauses + 1] = "(" .. filterPart .. ")"
  end

  if options.showDone ~= true then
    local lowerFilter = string.lower(filterPart)
    if not string.find(lowerFilter, "statuscategory", 1, true) then
      clauses[#clauses + 1] = "statusCategory != Done"
    end
  end

  local sprintId = options.sprintId
  if type(sprintId) == "string" and string.match(sprintId, "^%d+$") then
    clauses[#clauses + 1] = "sprint = " .. sprintId
  end

  return table.concat(clauses, " AND ") .. orderClause
end

local function compareNatural(a, b)
  local sa = string.lower(tostring(a or ""))
  local sb = string.lower(tostring(b or ""))
  local ia, ib = 1, 1
  local la, lb = #sa, #sb

  while ia <= la and ib <= lb do
    local da1, da2 = string.find(sa, "^%d+", ia)
    local db1, db2 = string.find(sb, "^%d+", ib)
    if da1 ~= nil and db1 ~= nil then
      local na = tonumber(string.sub(sa, da1, da2)) or 0
      local nb = tonumber(string.sub(sb, db1, db2)) or 0
      if na ~= nb then
        return na < nb
      end
      ia = da2 + 1
      ib = db2 + 1
    else
      local ca = string.sub(sa, ia, ia)
      local cb = string.sub(sb, ib, ib)
      if ca ~= cb then
        return ca < cb
      end
      ia += 1
      ib += 1
    end
  end

  return la < lb
end

local function splitTabs(line)
  local parts = {}
  local start = 1
  while true do
    local pos = string.find(line, "\t", start, true)
    if pos == nil then
      parts[#parts + 1] = string.sub(line, start)
      break
    end
    parts[#parts + 1] = string.sub(line, start, pos - 1)
    start = pos + 1
  end
  return parts
end

local function splitTabRuns(line)
  local parts = {}
  local pos = 1
  local len = #line
  while pos <= len do
    local t1, t2 = string.find(line, "\t+", pos)
    if t1 == nil then
      parts[#parts + 1] = string.sub(line, pos)
      break
    end
    parts[#parts + 1] = string.sub(line, pos, t1 - 1)
    pos = t2 + 1
  end
  return parts
end

function Jira.binary()
  local bin = noctalia.getConfig("jira_bin")
  if type(bin) == "string" and noctalia.string.trim(bin) ~= "" then
    return noctalia.string.trim(bin)
  end
  return "jira"
end

function Jira.isAvailable()
  local bin = Jira.binary()
  if string.find(bin, "/", 1, true) then
    return noctalia.fileExists(bin)
  end
  return noctalia.commandExists(bin)
end

function Jira.baseConfigPath()
  local configured = noctalia.getConfig("jira_config")
  if type(configured) == "string" and noctalia.string.trim(configured) ~= "" then
    return noctalia.expandPath(noctalia.string.trim(configured))
  end
  local envCfg = noctalia.getenv("JIRA_CONFIG_FILE")
  if type(envCfg) == "string" and noctalia.string.trim(envCfg) ~= "" then
    return noctalia.expandPath(noctalia.string.trim(envCfg))
  end
  return noctalia.expandPath("~/.config/.jira/.config.yml")
end

local function activeBoardId()
  local fromState = noctalia.state.get("selected_board_id")
  if type(fromState) == "string" then
    local trimmed = noctalia.string.trim(fromState)
    if string.match(trimmed, "^%d+$") then
      return trimmed
    elseif trimmed == "DEFAULT" then
      return ""
    end
  end
  local fromCfg = noctalia.getConfig("board_id")
  if type(fromCfg) == "string" then
    local trimmed = noctalia.string.trim(fromCfg)
    if string.match(trimmed, "^%d+$") then
      return trimmed
    end
  end
  return ""
end

local function findBoardMeta(boardId)
  local boards = noctalia.state.get("boards")
  if type(boards) == "table" then
    for _, b in ipairs(boards) do
      if type(b) == "table" and b.id == boardId then
        return b
      end
    end
  end
  return nil
end

local function rewriteBoardYaml(yaml, boardId, meta)
  local out = {}
  local inBoard = false
  local replacedId = false
  local replacedName = false
  local replacedType = false
  local boardIndent = "    "

  for line in string.gmatch(yaml .. "\n", "(.-)\n") do
    if string.match(line, "^board:%s*$") then
      inBoard = true
      out[#out + 1] = line
    elseif inBoard then
      if string.match(line, "^%S") then
        if not replacedId then
          out[#out + 1] = boardIndent .. "id: " .. boardId
          replacedId = true
        end
        inBoard = false
        out[#out + 1] = line
      else
        local indent = string.match(line, "^(%s+)")
        if indent then
          boardIndent = indent
        end
        if string.match(line, "^%s+id:%s*") then
          out[#out + 1] = boardIndent .. "id: " .. boardId
          replacedId = true
        elseif meta ~= nil and type(meta.name) == "string" and meta.name ~= "" and string.match(line, "^%s+name:%s*") then
          local safeName = string.gsub(meta.name, "'", "''")
          out[#out + 1] = boardIndent .. "name: '" .. safeName .. "'"
          replacedName = true
        elseif meta ~= nil and type(meta.boardType) == "string" and meta.boardType ~= "" and string.match(line, "^%s+type:%s*") then
          out[#out + 1] = boardIndent .. "type: " .. meta.boardType
          replacedType = true
        else
          out[#out + 1] = line
        end
      end
    else
      out[#out + 1] = line
    end
  end

  if inBoard and not replacedId then
    out[#out + 1] = boardIndent .. "id: " .. boardId
    replacedId = true
  end

  if not replacedId then
    out[#out + 1] = "board:"
    out[#out + 1] = "    id: " .. boardId
    if meta ~= nil and type(meta.name) == "string" and meta.name ~= "" and not replacedName then
      local safeName = string.gsub(meta.name, "'", "''")
      out[#out + 1] = "    name: '" .. safeName .. "'"
    end
    if meta ~= nil and type(meta.boardType) == "string" and meta.boardType ~= "" and not replacedType then
      out[#out + 1] = "    type: " .. meta.boardType
    end
  end

  return table.concat(out, "\n")
end

local lastCachedKey = nil
local lastCachedPath = nil

function Jira.effectiveConfigPath(useBaseOnly)
  local basePath = Jira.baseConfigPath()
  local explicitBase = noctalia.getConfig("jira_config")
  local hasExplicitBase = type(explicitBase) == "string" and noctalia.string.trim(explicitBase) ~= ""

  if useBaseOnly then
    return hasExplicitBase and basePath or nil
  end

  local boardId = activeBoardId()
  if boardId == "" then
    return hasExplicitBase and basePath or nil
  end

  local dataDir = noctalia.pluginDataDir()
  if type(dataDir) ~= "string" or dataDir == "" then
    return hasExplicitBase and basePath or nil
  end

  local meta = findBoardMeta(boardId)
  local cacheKey = basePath .. "|" .. boardId .. "|" .. (meta and meta.name or "") .. "|" .. (meta and meta.boardType or "")
  local cachedPath = dataDir .. "/jira-board-" .. boardId .. ".yml"
  if lastCachedKey == cacheKey and lastCachedPath == cachedPath and noctalia.fileExists(cachedPath) then
    return cachedPath
  end

  local raw = noctalia.readFile(basePath)
  if type(raw) ~= "string" or raw == "" then
    return hasExplicitBase and basePath or nil
  end

  local updated = rewriteBoardYaml(raw, boardId, meta)
  if noctalia.writeFile(cachedPath, updated) then
    lastCachedKey = cacheKey
    lastCachedPath = cachedPath
    return cachedPath
  end

  return hasExplicitBase and basePath or nil
end

function Jira.argv(args, useBaseOnly)
  local out = { Jira.binary() }
  local cfgPath = Jira.effectiveConfigPath(useBaseOnly)
  if type(cfgPath) == "string" and cfgPath ~= "" then
    out[#out + 1] = "-c"
    out[#out + 1] = cfgPath
  end
  for _, a in ipairs(args) do
    out[#out + 1] = a
  end
  return out
end

function Jira.listBoards(callback)
  if not Jira.isAvailable() then
    callback({}, nil)
    return false
  end

  local argv = Jira.argv({ "board", "list" }, true)
  return noctalia.runAsync(argv, function(result)
    if result.exitCode ~= 0 then
      callback({}, Jira.cleanError(result))
      return
    end

    local boards = {}
    local seen = {}
    local out = result.stdout or ""
    for line in string.gmatch(out, "[^\r\n]+") do
      local cleaned = stripAnsi(line)
      if cleaned ~= "" then
        local cols = splitTabRuns(cleaned)
        local id = noctalia.string.trim(cols[1] or "")
        local name = noctalia.string.trim(cols[2] or "")
        local bType = string.lower(noctalia.string.trim(cols[3] or ""))
        if string.match(id, "^%d+$") and name ~= "" and not seen[id] then
          seen[id] = true
          boards[#boards + 1] = {
            id = id,
            name = name,
            boardType = bType,
          }
        end
      end
    end

    table.sort(boards, function(a, b)
      return compareNatural(a.name, b.name)
    end)

    callback(boards, nil)
  end)
end

function Jira.listSprints(callback)
  if not Jira.isAvailable() then
    callback({}, nil)
    return false
  end

  local argv = Jira.argv({
    "sprint",
    "list",
    "--table",
    "--plain",
    "--no-headers",
    "--no-truncate",
    "--columns",
    "id,name,state,start",
    "--state",
    "active,future,closed",
  })

  return noctalia.runAsync(argv, function(result)
    if result.exitCode ~= 0 then
      -- Boards without Scrum sprints return an error; degrade gracefully.
      callback({}, nil)
      return
    end

    local sprints = {}
    local seen = {}
    local out = result.stdout or ""
    for line in string.gmatch(out, "[^\r\n]+") do
      local cleaned = stripAnsi(line)
      if cleaned ~= "" then
        local cols = splitTabs(cleaned)
        local id = noctalia.string.trim(cols[1] or "")
        local name = noctalia.string.trim(cols[2] or "")
        local state = string.lower(noctalia.string.trim(cols[3] or ""))
        local startDate = noctalia.string.trim(cols[4] or "")
        if startDate == "N/A" or startDate == "-" then
          startDate = ""
        end
        if string.match(id, "^%d+$") and name ~= "" and state ~= "" and not seen[id] then
          seen[id] = true
          sprints[#sprints + 1] = {
            id = id,
            name = name,
            state = state,
            startDate = startDate,
          }
        end
      end
    end

    local rank = { active = 1, future = 2, closed = 3 }
    table.sort(sprints, function(a, b)
      local ra = rank[a.state] or 9
      local rb = rank[b.state] or 9
      if ra ~= rb then
        return ra < rb
      end

      -- Active & Future: chronological ascending (nearest upcoming sprint first).
      -- Closed: reverse chronological (most recently closed sprint first).
      local descending = (a.state == "closed")

      local da = a.startDate or ""
      local db = b.startDate or ""
      if da ~= "" and db ~= "" and da ~= db then
        if descending then
          return da > db
        end
        return da < db
      elseif (da ~= "") ~= (db ~= "") then
        -- Sprints with scheduled start dates come before unscheduled ones.
        return da ~= ""
      end

      if a.name ~= b.name then
        if descending then
          return compareNatural(b.name, a.name)
        end
        return compareNatural(a.name, b.name)
      end

      local ia = tonumber(a.id) or 0
      local ib = tonumber(b.id) or 0
      if descending then
        return ia > ib
      end
      return ia < ib
    end)

    -- Keep dropdown compact: all active + up to 8 nearest future + up to 8 most recent closed.
    local trimmed = {}
    local futureCount = 0
    local closedCount = 0
    for _, s in ipairs(sprints) do
      if s.state == "future" then
        futureCount += 1
        if futureCount <= 8 then
          trimmed[#trimmed + 1] = s
        end
      elseif s.state == "closed" then
        closedCount += 1
        if closedCount <= 8 then
          trimmed[#trimmed + 1] = s
        end
      else
        trimmed[#trimmed + 1] = s
      end
    end

    callback(trimmed, nil)
  end)
end

function Jira.listIssues(jql, maxResults, callback)
  if not Jira.isAvailable() then
    callback(nil, noctalia.tr("status.missing_cli"))
    return false
  end

  local limit = math.clamp(math.floor(tonumber(maxResults) or 50), 1, 100)
  local query = noctalia.string.trim(tostring(jql or ""))
  local args = {
    "issue",
    "list",
    "--raw",
    "--paginate",
    "0:" .. tostring(limit),
  }
  if query ~= "" then
    args[#args + 1] = "-q"
    args[#args + 1] = query
  end
  local argv = Jira.argv(args)

  return noctalia.runAsync(argv, function(result)
    if result.exitCode ~= 0 then
      local combined = stripAnsi(result.stderr) .. "\n" .. stripAnsi(result.stdout)
      if string.find(combined, "No result found", 1, true) then
        callback({}, nil)
        return
      end
      callback(nil, Jira.cleanError(result))
      return
    end

    local body = noctalia.string.trim(result.stdout or "")
    if body == "" then
      callback({}, nil)
      return
    end

    local decoded, err = noctalia.json.decode(body)
    if decoded == nil then
      callback(nil, "Failed to parse jira JSON: " .. tostring(err))
      return
    end
    if type(decoded) ~= "table" then
      callback({}, nil)
      return
    end

    local issues = {}
    for _, raw in ipairs(decoded) do
      local item = Jira.normalizeIssue(raw)
      if item ~= nil then
        issues[#issues + 1] = item
      end
    end
    callback(issues, nil)
  end)
end

function Jira.viewIssue(key, callback)
  if not Jira.isAvailable() then
    callback(nil, noctalia.tr("status.missing_cli"))
    return false
  end

  local argv = Jira.argv({
    "issue",
    "view",
    key,
    "--raw",
    "--comments",
    "15",
  })

  return noctalia.runAsync(argv, function(result)
    if result.exitCode ~= 0 then
      callback(nil, Jira.cleanError(result))
      return
    end
    local decoded, err = noctalia.json.decode(noctalia.string.trim(result.stdout or ""))
    if decoded == nil then
      callback(nil, "Failed to parse ticket JSON: " .. tostring(err))
      return
    end
    local item = Jira.normalizeIssue(decoded)
    if item == nil then
      callback(nil, "Unexpected ticket payload from jira CLI.")
      return
    end
    callback(item, nil)
  end)
end

function Jira.moveIssue(key, targetStatus, callback)
  if not Jira.isAvailable() then
    callback(false, noctalia.tr("status.missing_cli"))
    return false
  end

  local argv = Jira.argv({
    "issue",
    "move",
    key,
    targetStatus,
  })

  return noctalia.runAsync(argv, function(result)
    if result.exitCode ~= 0 then
      callback(false, Jira.cleanError(result))
      return
    end
    callback(true, nil)
  end)
end

function Jira.editDescription(key, body, callback)
  if not Jira.isAvailable() then
    callback(false, noctalia.tr("status.missing_cli"))
    return false
  end

  local argv = Jira.argv({
    "issue",
    "edit",
    key,
    "--body",
    body,
    "--no-input",
  })

  return noctalia.runAsync(argv, function(result)
    if result.exitCode ~= 0 then
      callback(false, Jira.cleanError(result))
      return
    end
    callback(true, nil)
  end)
end

function Jira.addComment(key, body, callback)
  if not Jira.isAvailable() then
    callback(false, noctalia.tr("status.missing_cli"))
    return false
  end

  local argv = Jira.argv({
    "issue",
    "comment",
    "add",
    key,
    body,
    "--no-input",
  })

  return noctalia.runAsync(argv, function(result)
    if result.exitCode ~= 0 then
      callback(false, Jira.cleanError(result))
      return
    end
    callback(true, nil)
  end)
end

function Jira.openInBrowser(key)
  if not Jira.isAvailable() then
    return false
  end
  return noctalia.runAsync(Jira.argv({ "open", key }))
end

function Jira.getIssueUrl(key, callback)
  if not Jira.isAvailable() then
    callback(nil, noctalia.tr("status.missing_cli"))
    return false
  end
  return noctalia.runAsync(Jira.argv({ "open", key, "--no-browser" }), function(result)
    if result.exitCode ~= 0 then
      callback(nil, Jira.cleanError(result))
      return
    end
    local url = stripAnsi(result.stdout)
    local firstLine = string.match(url, "^([^\r\n]+)")
    if not firstLine or firstLine == "" then
      callback(nil, "jira open did not return a URL.")
      return
    end
    callback(firstLine, nil)
  end)
end

local cachedMe = nil

function Jira.getMe(callback)
  if cachedMe ~= nil then
    callback(cachedMe, nil)
    return true
  end
  if not Jira.isAvailable() then
    callback(nil, noctalia.tr("status.missing_cli"))
    return false
  end
  return noctalia.runAsync(Jira.argv({ "me" }), function(result)
    if result.exitCode ~= 0 then
      callback(nil, Jira.cleanError(result))
      return
    end
    local login = noctalia.string.trim(stripAnsi(result.stdout or ""))
    if login ~= "" then
      cachedMe = login
    end
    callback(login, nil)
  end)
end

function Jira.createIssue(summary, issueType, assignee, customFields, callback)
  if not Jira.isAvailable() then
    callback(nil, noctalia.tr("status.missing_cli"))
    return false
  end

  local t = noctalia.string.trim(tostring(issueType or ""))
  if t == "" then
    t = "Task"
  end

  local args = {
    "issue",
    "create",
    "--type",
    t,
    "--summary",
    summary,
    "--no-input",
    "--raw",
  }
  if type(assignee) == "string" and noctalia.string.trim(assignee) ~= "" then
    args[#args + 1] = "--assignee"
    args[#args + 1] = noctalia.string.trim(assignee)
  end
  if type(customFields) == "table" then
    for fieldKey, fieldVal in pairs(customFields) do
      local k = noctalia.string.trim(tostring(fieldKey or ""))
      local v = noctalia.string.trim(tostring(fieldVal or ""))
      if k ~= "" and v ~= "" then
        args[#args + 1] = "--custom"
        args[#args + 1] = k .. "=" .. v
      end
    end
  end
  local argv = Jira.argv(args)

  return noctalia.runAsync(argv, function(result)
    if result.exitCode ~= 0 then
      callback(nil, Jira.cleanError(result))
      return
    end
    local body = noctalia.string.trim(result.stdout or "")
    local decoded = noctalia.json.decode(body)
    if type(decoded) == "table" and type(decoded.key) == "string" and decoded.key ~= "" then
      callback(decoded.key, nil)
      return
    end
    local fallbackKey = string.match(body, "([A-Z][A-Z0-9_]+%-%d+)")
    if fallbackKey then
      callback(fallbackKey, nil)
      return
    end
    callback(nil, "Issue created, but could not read its key from jira output.")
  end)
end

function Jira.addIssueToSprint(sprintId, issueKey, callback)
  if not Jira.isAvailable() then
    callback(false, noctalia.tr("status.missing_cli"))
    return false
  end

  local argv = Jira.argv({
    "sprint",
    "add",
    tostring(sprintId),
    tostring(issueKey),
  })

  return noctalia.runAsync(argv, function(result)
    if result.exitCode ~= 0 then
      callback(false, Jira.cleanError(result))
      return
    end
    callback(true, nil)
  end)
end

function Jira.getConfiguredTeams()
  local raw = noctalia.getConfig("teams")
  local list = {}
  if type(raw) == "table" then
    for name, id in pairs(raw) do
      local n = noctalia.string.trim(tostring(name or ""))
      local v = noctalia.string.trim(tostring(id or ""))
      if n ~= "" and v ~= "" then
        list[#list + 1] = { id = v, name = n }
      end
    end
  end
  table.sort(list, function(a, b)
    return string.lower(a.name) < string.lower(b.name)
  end)
  return list
end

function Jira.setIssueTeam(key, teamId, callback)
  if not Jira.isAvailable() then
    callback(false, noctalia.tr("status.missing_cli"))
    return false
  end

  local id = noctalia.string.trim(tostring(teamId or ""))
  if id == "" then
    callback(false, "No team selected.")
    return false
  end

  local customKey = noctalia.getConfig("team_custom_key")
  if type(customKey) ~= "string" or noctalia.string.trim(customKey) == "" then
    customKey = "team"
  else
    customKey = noctalia.string.trim(customKey)
  end

  local argv = Jira.argv({
    "issue",
    "edit",
    key,
    "--custom",
    customKey .. "=" .. id,
    "--no-input",
  })

  return noctalia.runAsync(argv, function(result)
    if result.exitCode ~= 0 then
      callback(false, Jira.cleanError(result))
      return
    end
    callback(true, nil)
  end)
end

function Jira.listReleases(project, callback)
  if not Jira.isAvailable() then
    callback({}, nil)
    return false
  end

  local args = {
    "release",
    "list",
  }
  if type(project) == "string" and project ~= "" and project ~= "OTHER" then
    args[#args + 1] = "-p"
    args[#args + 1] = project
  end
  local argv = Jira.argv(args)

  return noctalia.runAsync(argv, function(result)
    if result.exitCode ~= 0 then
      callback({}, Jira.cleanError(result))
      return
    end

    local releases = {}
    local seen = {}
    local out = result.stdout or ""
    for line in string.gmatch(out, "[^\r\n]+") do
      local cleaned = stripAnsi(line)
      if cleaned ~= "" then
        local cols = splitTabRuns(cleaned)
        local id = noctalia.string.trim(cols[1] or "")
        local name = noctalia.string.trim(cols[2] or "")
        local releasedStr = string.lower(noctalia.string.trim(cols[3] or ""))
        if string.match(id, "^%d+$") and name ~= "" and not seen[name] then
          seen[name] = true
          releases[#releases + 1] = {
            id = id,
            name = name,
            released = (releasedStr == "true"),
          }
        end
      end
    end

    table.sort(releases, function(a, b)
      if a.released ~= b.released then
        return not a.released
      end
      if a.released then
        return compareNatural(b.name, a.name)
      end
      return compareNatural(a.name, b.name)
    end)

    callback(releases, nil)
  end)
end

function Jira.setIssueRelease(key, currentReleases, newRelease, callback)
  if not Jira.isAvailable() then
    callback(false, noctalia.tr("status.missing_cli"))
    return false
  end

  local target = noctalia.string.trim(tostring(newRelease or ""))
  local args = {
    "issue",
    "edit",
    key,
    "--no-input",
  }

  local alreadyHasTarget = false
  local changed = false
  if type(currentReleases) == "table" then
    for _, old in ipairs(currentReleases) do
      local oldTrimmed = noctalia.string.trim(tostring(old or ""))
      if oldTrimmed ~= "" then
        if oldTrimmed == target then
          alreadyHasTarget = true
        else
          args[#args + 1] = "--fix-version"
          args[#args + 1] = "-" .. oldTrimmed
          changed = true
        end
      end
    end
  end

  if target ~= "" and not alreadyHasTarget then
    args[#args + 1] = "--fix-version"
    args[#args + 1] = target
    changed = true
  end

  if not changed then
    callback(true, nil)
    return true
  end

  local argv = Jira.argv(args)

  return noctalia.runAsync(argv, function(result)
    if result.exitCode ~= 0 then
      callback(false, Jira.cleanError(result))
      return
    end
    callback(true, nil)
  end)
end

return Jira
