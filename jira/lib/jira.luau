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

function Jira.listSprints(callback)
  if not Jira.isAvailable() then
    callback({}, nil)
    return false
  end

  local argv = {
    Jira.binary(),
    "sprint",
    "list",
    "--table",
    "--plain",
    "--no-headers",
    "--columns",
    "id,name,state",
    "--state",
    "active,future,closed",
  }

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
        local id, name, state = string.match(cleaned, "^(%d+)\t([^\t]+)\t([^\t]+)$")
        if id and name and state and not seen[id] then
          seen[id] = true
          sprints[#sprints + 1] = {
            id = id,
            name = noctalia.string.trim(name),
            state = string.lower(noctalia.string.trim(state)),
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
      return (tonumber(a.id) or 0) > (tonumber(b.id) or 0)
    end)

    -- Keep dropdown compact: all active/future + up to 8 most recent closed
    local trimmed = {}
    local closedCount = 0
    for _, s in ipairs(sprints) do
      if s.state == "closed" then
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

function Jira.listIssues(jql, maxResults, callback)
  if not Jira.isAvailable() then
    callback(nil, noctalia.tr("status.missing_cli"))
    return false
  end

  local limit = math.clamp(math.floor(tonumber(maxResults) or 50), 1, 100)
  local query = noctalia.string.trim(tostring(jql or ""))
  local argv = {
    Jira.binary(),
    "issue",
    "list",
    "--raw",
    "--paginate",
    "0:" .. tostring(limit),
  }
  if query ~= "" then
    argv[#argv + 1] = "-q"
    argv[#argv + 1] = query
  end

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

  local argv = {
    Jira.binary(),
    "issue",
    "view",
    key,
    "--raw",
    "--comments",
    "15",
  }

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

  local argv = {
    Jira.binary(),
    "issue",
    "move",
    key,
    targetStatus,
  }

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

  local argv = {
    Jira.binary(),
    "issue",
    "edit",
    key,
    "--body",
    body,
    "--no-input",
  }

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

  local argv = {
    Jira.binary(),
    "issue",
    "comment",
    "add",
    key,
    body,
    "--no-input",
  }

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
  return noctalia.runAsync({ Jira.binary(), "open", key })
end

function Jira.getIssueUrl(key, callback)
  if not Jira.isAvailable() then
    callback(nil, noctalia.tr("status.missing_cli"))
    return false
  end
  return noctalia.runAsync({ Jira.binary(), "open", key, "--no-browser" }, function(result)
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
  return noctalia.runAsync({ Jira.binary(), "me" }, function(result)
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

  local argv = {
    Jira.binary(),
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
    argv[#argv + 1] = "--assignee"
    argv[#argv + 1] = noctalia.string.trim(assignee)
  end
  if type(customFields) == "table" then
    for fieldKey, fieldVal in pairs(customFields) do
      local k = noctalia.string.trim(tostring(fieldKey or ""))
      local v = noctalia.string.trim(tostring(fieldVal or ""))
      if k ~= "" and v ~= "" then
        argv[#argv + 1] = "--custom"
        argv[#argv + 1] = k .. "=" .. v
      end
    end
  end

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

  local argv = {
    Jira.binary(),
    "sprint",
    "add",
    tostring(sprintId),
    tostring(issueKey),
  }

  return noctalia.runAsync(argv, function(result)
    if result.exitCode ~= 0 then
      callback(false, Jira.cleanError(result))
      return
    end
    callback(true, nil)
  end)
end

return Jira
